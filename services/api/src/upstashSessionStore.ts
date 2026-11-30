import { CREATION_RECEIPT_MS, CreationWindowExpired } from "./sessionStore.ts";
/**
 * A journey-session store backed by Upstash Redis over its REST API.
 *
 * No client library. Upstash's REST endpoint is an HTTPS POST carrying a JSON
 * command array and a bearer token, so the whole client is `fetch` plus error
 * handling. `services/api` ships one runtime dependency on purpose; adding a
 * package to build a request body `fetch` already builds would spend
 * supply-chain surface on nothing.
 *
 * Verified against the live service on 2026-09-23, in two halves recorded in
 * `docs/archive/exec-plans/DURABLE_JOURNEY_SESSIONS.md`: this store alone against the
 * real Upstash database (15/15), and a preview deployment of the whole API
 * against the same database (12/12). The stub-`fetch` tests remain the
 * regression net; the live scripts in `scripts/upstash/` are how to re-check.
 * Verified is not deployed: production still runs the memory store.
 */

import { DEFAULT_SESSION_KEY_PREFIX, validateSessionKeyPrefix } from "./sessionKeyPrefix.ts";
import { upstashCommand } from "./upstashRest.ts";
import {
  SessionStoreError,
  type JourneySessionStore,
  type LiveActivityPushIndex,
  type SaveOutcome,
  type StoredJourneySession,
  type VersionedJourneySession,
} from "./sessionStore.ts";

/**
 * How long a row outlives the session's own expiry.
 *
 * The coordinator decides a session has expired and answers `410`. If Redis
 * evicted the row at exactly that instant the answer would be `404` instead,
 * and a rider returning a minute late could not tell a finished ride from a
 * mistyped id. The row therefore lingers past the boundary, doing nothing
 * except letting the coordinator give the accurate answer.
 */
export const DEFAULT_EXPIRY_GRACE_MS = 5 * 60 * 1_000;

/**
 * The push index's key, under the store's own prefix
 * (`LIVE_ACTIVITY_PUSH.md` milestone 5), so it never reads or writes outside
 * the deployment's namespace. No session id may take this name.
 */
export const PUSH_INDEX_KEY_SUFFIX = "push-index";

/**
 * Compare-and-set in one round trip.
 *
 * The stored value is `"<version>:<json>"`. A plain string prefix keeps the
 * version readable with `string.match`, so the script needs neither `cjson`
 * nor a second key that could drift out of step with the first.
 *
 * Returns `{code, current}`: `1` saved, `0` no such row, `-1` version
 * mismatch with the winning row alongside it, so the caller can answer with
 * real stored state instead of a second fetch.
 */
const CAS_SCRIPT = `
local current = redis.call('GET', KEYS[1])
if not current then return {0, ''} end
local version = tonumber(string.match(current, '^(%d+):'))
if version ~= tonumber(ARGV[1]) then return {-1, current} end
redis.call('SET', KEYS[1], ARGV[2], 'PX', tonumber(ARGV[3]))
if ARGV[4] == '1' then redis.call('SADD', KEYS[2], ARGV[5]) else redis.call('SREM', KEYS[2], ARGV[5]) end
return {1, ''}
`.trim();

/**
 * Drop a push index entry unless its row was written since it was read: gone,
 * or still at the version the caller saw. `KEYS[1]` the row, `KEYS[2]` the index.
 */
const UNINDEX_SCRIPT = `
local current = redis.call('GET', KEYS[1])
if current then
  local version = tonumber(string.match(current, '^(%d+):'))
  if version ~= tonumber(ARGV[1]) then return 0 end
end
redis.call('SREM', KEYS[2], ARGV[2])
return 1
`.trim();

export interface UpstashSessionStoreOptions {
  restUrl: string;
  restToken: string;
  now?: () => Date;
  expiryGraceMs?: number;
  /**
   * The namespace every key this store touches lives under. Defaults to
   * `DEFAULT_SESSION_KEY_PREFIX`, the format existing rows already use.
   * Injected by the wiring layer from `TRANSIT_SESSION_KEY_PREFIX`; the store
   * never reads the environment itself. See `sessionKeyPrefix.ts`.
   */
  keyPrefix?: string;
  /** Injected in tests. Defaults to the global `fetch`. */
  fetchImpl?: typeof fetch;
}

export class UpstashJourneySessionStore implements JourneySessionStore {
  readonly keyPrefix: string;
  private readonly restUrl: string;
  private readonly restToken: string;
  private readonly now: () => Date;
  private readonly expiryGraceMs: number;
  private readonly fetchImpl: typeof fetch;

  constructor(options: UpstashSessionStoreOptions) {
    this.restUrl = options.restUrl.replace(/\/+$/, "");
    this.restToken = options.restToken;
    this.now = options.now ?? (() => new Date());
    this.expiryGraceMs = options.expiryGraceMs ?? DEFAULT_EXPIRY_GRACE_MS;
    this.fetchImpl = options.fetchImpl ?? globalThis.fetch;
    // Validated here too, not only at boot: a store built by a script or a
    // test must not be able to reach outside a safe namespace either.
    this.keyPrefix = validateSessionKeyPrefix(options.keyPrefix ?? DEFAULT_SESSION_KEY_PREFIX);
  }

  /** The Redis key a session id maps to. Every command goes through this. */
  keyFor(id: string): string {
    if (id === PUSH_INDEX_KEY_SUFFIX) throw new SessionStoreError("a session id cannot be the push index's name");
    // The colon is outside the public route grammar. A rolled-back server
    // cannot resolve a protected row using the public ID as a legacy bearer.
    return id.startsWith("r2_") ? `${this.keyPrefix}protected:${id}` : `${this.keyPrefix}${id}`;
  }

  /** A Redis set of session ids; `SRANDMEMBER` bounds each tick's work however many rides are live. */
  readonly pushIndex: LiveActivityPushIndex = {
    removeIfUnchanged: async (id, version) => {
      await this.command(["EVAL", UNINDEX_SCRIPT, "2", this.keyFor(id), this.indexKey(), String(version ?? -1), id]);
    },
    sample: async (limit) => {
      if (limit <= 0) return [];
      const reply = await this.command(["SRANDMEMBER", this.indexKey(), String(Math.floor(limit))]);
      if (reply === null || reply === undefined) return [];
      if (!Array.isArray(reply) || !reply.every((member) => typeof member === "string")) {
        throw new SessionStoreError("the session store returned an unrecognised push index reply");
      }
      return reply as string[];
    },
  };

  private indexKey(): string {
    return `${this.keyPrefix}${PUSH_INDEX_KEY_SUFFIX}`;
  }


  async load(id: string): Promise<VersionedJourneySession | undefined> {
    // The index's name is never a session: a rider asking for it gets 404, not the store's error.
    if (id === PUSH_INDEX_KEY_SUFFIX) return undefined;
    const result = await this.command(["GET", this.keyFor(id)]);
    if (result === null || result === undefined) return undefined;
    return decode(expectString(result, "GET"));
  }

  async creationReceipt(id: string): Promise<string | undefined> {
    const value = await this.command(["GET", this.keyFor(id) + ":receipt"]);
    return value == null ? undefined : expectString(value, "GET");
  }

  async createWithReceipt(row: StoredJourneySession, fingerprint: string, deadline: number): Promise<boolean> {
    const key = this.keyFor(row.id);
    const reply = await this.command(["EVAL", CREATE_WITH_RECEIPT, "2", key, key + ":receipt",
      encode(row, 1), String(this.ttlMs(row)), fingerprint, String(CREATION_RECEIPT_MS), String(deadline)]);
    if (reply === -1) throw new CreationWindowExpired();
    if (reply !== 0 && reply !== 1) throw new SessionStoreError("invalid create receipt response");
    return reply === 1;
  }

  async create(session: StoredJourneySession): Promise<SaveOutcome> {
    // `NX` is what makes this a create rather than a blind write: a colliding
    // id loses instead of overwriting a ride already in progress.
    const result = await this.command([
      "SET",
      this.keyFor(session.id),
      encode(session, 1),
      "NX",
      "PX",
      String(this.ttlMs(session)),
    ]);
    if (result === null || result === undefined) {
      const stored = await this.load(session.id);
      return stored ? { outcome: "conflict", stored } : { outcome: "conflict" };
    }
    return { outcome: "saved", version: 1 };
  }

  async save(session: StoredJourneySession, expectedVersion: number): Promise<SaveOutcome> {
    const version = expectedVersion + 1;
    const reply = await this.command([
      "EVAL",
      CAS_SCRIPT,
      "2",
      this.keyFor(session.id),
      this.indexKey(),
      String(expectedVersion),
      encode(session, version),
      String(this.ttlMs(session)),
      // The push index follows the row in the same step: a stored token always has its entry.
      session.liveActivityPush ? "1" : "0",
      session.id,
    ]);

    if (!Array.isArray(reply) || reply.length < 2) {
      throw new SessionStoreError("the session store returned an unrecognised compare-and-set reply");
    }
    const code = Number(reply[0]);
    if (code === 1) return { outcome: "saved", version };
    if (code === 0) return { outcome: "conflict" };
    // Someone else wrote first. Hand their row back rather than ours.
    const current = typeof reply[1] === "string" && reply[1].length > 0 ? decode(reply[1]) : undefined;
    return current ? { outcome: "conflict", stored: current } : { outcome: "conflict" };
  }

  async delete(id: string): Promise<void> {
    await this.command(["DEL", this.keyFor(id)]);
    // After the row: an entry left by a failure here is pruned by the next tick.
    await this.command(["SREM", this.indexKey(), id]);
  }

  /**
   * Never returns a value the caller could mistake for "no such session".
   *
   * A store that is unreachable must not read as an absent row: that would
   * make a rider's live session disappear mid-journey and, worse, look like a
   * legitimate `404`. Every transport and protocol failure throws instead.
   */
  private async command(command: string[]): Promise<unknown> {
    return upstashCommand(
      { restUrl: this.restUrl, restToken: this.restToken, fetchImpl: this.fetchImpl },
      command,
      "the session store",
      (message) => new SessionStoreError(message),
    );
  }

  /**
   * Milliseconds Redis should keep the row.
   *
   * Clamped to at least a second: a session already past its expiry still has
   * to be storable, because the coordinator is the thing that reports it
   * expired and it can only do that if it can read the row.
   */
  private ttlMs(session: StoredJourneySession): number {
    const remaining = session.expiresAtMs - this.now().getTime() + this.expiryGraceMs;
    return Math.max(1_000, Math.round(remaining));
  }
}

function encode(session: StoredJourneySession, version: number): string {
  return `${version}:${JSON.stringify(session)}`;
}

function decode(raw: string): VersionedJourneySession {
  const separator = raw.indexOf(":");
  if (separator <= 0) {
    throw new SessionStoreError("the session store holds a row with no version prefix");
  }
  const version = Number(raw.slice(0, separator));
  if (!Number.isSafeInteger(version) || version <= 0) {
    throw new SessionStoreError("the session store holds a row with an unreadable version");
  }
  let session: StoredJourneySession;
  try {
    session = JSON.parse(raw.slice(separator + 1)) as StoredJourneySession;
  } catch {
    throw new SessionStoreError("the session store holds a row that is not valid JSON");
  }
  // A row that is not a journey session is refused rather than half-read.
  // Rows written by earlier builds of the same schema are read; a field they
  // lack is handled where it is used (a polled row with no passage memory is
  // withheld for good: `toRecord` in journeySession.ts).
  if (!session || typeof session !== "object" || typeof session.id !== "string") {
    throw new SessionStoreError("the session store holds a row that is not a journey session");
  }
  return { session, version };
}

function expectString(value: unknown, command: string): string {
  if (typeof value !== "string") {
    throw new SessionStoreError(`the session store answered ${command} with an unexpected type`);
  }
  return value;
}

// All arguments and both TTLs are supplied by the validated server contract.
const CREATE_WITH_RECEIPT = `
local now = redis.call('TIME')
if tonumber(now[1]) * 1000 + math.floor(tonumber(now[2]) / 1000) > tonumber(ARGV[5]) then return -1 end
if redis.call('EXISTS', KEYS[1], KEYS[2]) > 0 then return 0 end
redis.call('SET', KEYS[1], ARGV[1], 'PX', ARGV[2])
redis.call('SET', KEYS[2], ARGV[3], 'PX', ARGV[4])
return 1
`;
