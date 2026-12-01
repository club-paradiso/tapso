/**
 * `idempotent-v1` ride creation (`services/api/src/apiRouter.ts`,
 * `docs/validation/JOURNEY_SESSION_LOGGING.md`).
 *
 * One logical setup gets one 32-byte creation secret and one
 * `Idempotency-Key` (`<unix ms>.<16–64 URL-safe chars>`). Both travel in
 * headers only. The pair is written to storage *before* the request leaves,
 * so a reload, a timeout or a lost response replays the same attempt and the
 * server answers with the same ride instead of creating a second one. The
 * server honours an attempt for five minutes after its timestamp; the client
 * stops replaying a little earlier so a slow request cannot cross the edge.
 *
 * The ride bearer the server returns is a different value
 * (HMAC(secret, "tapso-create-v1:" + key)); the creation secret is discarded
 * once the ride exists.
 */

import type { SessionCreateInput } from "./api.ts";
import type { KeyValueStore } from "./storage.ts";

export const SERVER_ATTEMPT_WINDOW_MS = 300_000;
/** Replay only while this much of the server's window is left. */
export const CLIENT_REPLAY_MARGIN_MS = 30_000;
const PENDING_KEY = "tapso.rider.pendingCreate.v1";

export interface CreationAttempt {
  v: 1;
  secret: string;
  key: string;
  /** The exact body sent: a replay must send the same payload, or the server answers 409. */
  input: SessionCreateInput;
  createdAt: number;
}

export type RandomBytes = (length: number) => Uint8Array;

const defaultRandom: RandomBytes = (length) => {
  const bytes = new Uint8Array(length);
  globalThis.crypto.getRandomValues(bytes);
  return bytes;
};

function hex(bytes: Uint8Array): string {
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0")).join("");
}

function base64url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function newAttempt(input: SessionCreateInput, now: number, random: RandomBytes = defaultRandom): CreationAttempt {
  return {
    v: 1,
    secret: hex(random(32)),
    // 18 bytes → 24 URL-safe characters, inside the server's 16–64.
    key: `${now}.${base64url(random(18))}`,
    input,
    createdAt: now,
  };
}

export function isReplayable(attempt: CreationAttempt, now: number): boolean {
  const age = now - attempt.createdAt;
  return age >= -60_000 && age < SERVER_ATTEMPT_WINDOW_MS - CLIENT_REPLAY_MARGIN_MS;
}

export function sameInput(left: SessionCreateInput, right: SessionCreateInput): boolean {
  return left.routeId === right.routeId
    && left.cityCode === right.cityCode
    && left.boardingStopSequence === right.boardingStopSequence
    && left.destinationStopSequence === right.destinationStopSequence
    && (left.riderState ?? "waiting_at_stop") === (right.riderState ?? "waiting_at_stop")
    && (left.language ?? "ko") === (right.language ?? "ko");
}

function isAttempt(value: unknown): value is CreationAttempt {
  if (!value || typeof value !== "object") return false;
  const attempt = value as Partial<CreationAttempt>;
  return attempt.v === 1
    && typeof attempt.secret === "string" && /^[a-f0-9]{64}$/.test(attempt.secret)
    && typeof attempt.key === "string" && /^[0-9]{13}\.[A-Za-z0-9_-]{16,64}$/.test(attempt.key)
    && typeof attempt.createdAt === "number"
    && !!attempt.input && typeof attempt.input === "object"
    && typeof attempt.input.routeId === "string"
    && typeof attempt.input.cityCode === "string"
    && Number.isInteger(attempt.input.boardingStopSequence)
    && Number.isInteger(attempt.input.destinationStopSequence);
}

/**
 * The attempt to send for `input`: the stored one while it is replayable and
 * for the same ride, otherwise a fresh one, persisted before it is returned.
 */
export function attemptFor(store: KeyValueStore, input: SessionCreateInput, now: number, random: RandomBytes = defaultRandom): CreationAttempt {
  const stored = loadPendingAttempt(store);
  if (stored && sameInput(stored.input, input) && isReplayable(stored, now)) return stored;
  const fresh = newAttempt(input, now, random);
  store.set(PENDING_KEY, JSON.stringify(fresh));
  return fresh;
}

export function loadPendingAttempt(store: KeyValueStore): CreationAttempt | null {
  const raw = store.get(PENDING_KEY);
  if (raw === null) return null;
  try {
    const parsed: unknown = JSON.parse(raw);
    if (isAttempt(parsed)) return parsed;
  } catch {
    // fall through: a corrupt record is removed, never trusted
  }
  store.remove(PENDING_KEY);
  return null;
}

export function clearPendingAttempt(store: KeyValueStore): void {
  store.remove(PENDING_KEY);
}
