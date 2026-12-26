/**
 * The web ride lifecycle against a scripted API: idempotent creation and its
 * replays, credential handling, out-of-order reads, visibility-gated polling,
 * confirmation that is never blindly retried, and ending.
 * Every identifier and vehicle here is SYNTHETIC.
 */
import assert from "node:assert/strict";
import { createHmac, createHash } from "node:crypto";
import test from "node:test";
import { classify, TransitApiClient, TransitFailure, type JourneySessionView, type SessionCreateInput } from "../src/rider/core/api.ts";
import { RideController } from "../src/rider/core/rideController.ts";
import { ACTIVE_RIDE_STORAGE_KEY, loadActiveRide, loadJourneys, planMatchesCatalog, type JourneyPlan } from "../src/rider/core/rideStore.ts";
import { attemptFor, CLIENT_REPLAY_MARGIN_MS, isReplayable, loadPendingAttempt, newAttempt, SERVER_ATTEMPT_WINDOW_MS } from "../src/rider/core/sessionAuth.ts";
import { memoryStore } from "../src/rider/core/storage.ts";

const PLAN: JourneyPlan = {
  routeId: "JEB405136521",
  routeNo: "365",
  cityCode: "39",
  origin: "SYN-origin",
  terminus: "SYN-terminus",
  boarding: { sequence: 7, name: "SYN-7" },
  destination: { sequence: 10, name: "SYN-10" },
};

/** What the server derives from the attempt: the ride bearer and the session id (`apiRouter.ts`). */
function serverDerive(secret: string, key: string): { token: string; id: string } {
  const token = createHmac("sha256", Buffer.from(secret, "hex")).update(`tapso-create-v1:${key}`).digest("hex");
  return { token, id: `r2_${createHash("sha256").update(token).digest("base64url")}` };
}

function sessionView(id: string, extra: Partial<JourneySessionView> = {}): JourneySessionView {
  return {
    id,
    routeId: PLAN.routeId,
    cityCode: "39",
    boardingStop: { stopId: "S7", name: "SYN-7", sequence: 7 },
    destinationStop: { stopId: "S10", name: "SYN-10", sequence: 10 },
    state: "confirmation_required",
    createdAt: "2026-11-30T12:00:00.000Z",
    updatedAt: "2026-11-30T12:00:00.000Z",
    expiresAt: "2026-11-30T16:00:00.000Z",
    ...extra,
  };
}

type Call = { op: string; secret?: string; key?: string; input?: SessionCreateInput; id?: string; token?: string; vehicleId?: string };

function fakeApi(script: { create?: Array<"ok" | "replay" | TransitFailure>; read?: Array<Partial<JourneySessionView> | TransitFailure>; confirm?: Array<"ok" | TransitFailure>; end?: Array<"ok" | TransitFailure> }) {
  const calls: Call[] = [];
  let lastId = "";
  const api = {
    async createSession(input: SessionCreateInput, auth: { secret: string; key: string }) {
      calls.push({ op: "create", secret: auth.secret, key: auth.key, input });
      const next = script.create?.shift() ?? "ok";
      if (next instanceof TransitFailure) throw next;
      const { token, id } = serverDerive(auth.secret, auth.key);
      lastId = id;
      return { session: { ...sessionView(id), sessionToken: token }, replay: next === "replay" };
    },
    async readSession(id: string, token: string) {
      calls.push({ op: "read", id, token });
      const next = script.read?.shift() ?? {};
      if (next instanceof TransitFailure) throw next;
      return sessionView(id, next);
    },
    async confirmVehicle(id: string, token: string, vehicleId: string) {
      calls.push({ op: "confirm", id, token, vehicleId });
      const next = script.confirm?.shift() ?? "ok";
      if (next instanceof TransitFailure) throw next;
      return sessionView(id, { state: "tracking", selectedVehicleId: vehicleId, selectionMode: "explicit" });
    },
    async endSession(id: string, token: string) {
      calls.push({ op: "end", id, token });
      const next = script.end?.shift() ?? "ok";
      if (next instanceof TransitFailure) throw next;
    },
  };
  return { api, calls, lastId: () => lastId };
}

function controller(api: ReturnType<typeof fakeApi>["api"], store = memoryStore(), options: { visible?: () => boolean; now?: () => number } = {}) {
  const timers: Array<{ fn: () => void; ms: number }> = [];
  const c = new RideController({
    api,
    store,
    now: options.now ?? (() => Date.parse("2026-11-30T12:00:00.000Z")),
    setTimer: (fn, ms) => {
      const handle = { fn, ms };
      timers.push(handle);
      return handle;
    },
    clearTimer: (handle) => {
      const index = timers.indexOf(handle as { fn: () => void; ms: number });
      if (index >= 0) timers.splice(index, 1);
    },
    sleep: async () => {},
    isVisible: options.visible ?? (() => true),
    isOnline: () => true,
  });
  return { c, store, timers };
}

test("idempotency keys and secrets match the server's accepted format", () => {
  const attempt = newAttempt({ routeId: "R", cityCode: "39", boardingStopSequence: 1, destinationStopSequence: 2 }, 1_764_504_000_000);
  assert.match(attempt.secret, /^[a-f0-9]{64}$/);
  assert.match(attempt.key, /^([0-9]{13})\.[A-Za-z0-9_-]{16,64}$/);
  assert.ok(isReplayable(attempt, attempt.createdAt + SERVER_ATTEMPT_WINDOW_MS - CLIENT_REPLAY_MARGIN_MS - 1));
  assert.ok(!isReplayable(attempt, attempt.createdAt + SERVER_ATTEMPT_WINDOW_MS - CLIENT_REPLAY_MARGIN_MS));
});

test("the attempt is stored before it is sent and reused for the same ride only", () => {
  const store = memoryStore();
  const input = { routeId: "R", cityCode: "39", boardingStopSequence: 1, destinationStopSequence: 2 };
  const first = attemptFor(store, input, 1_000_000_000_000);
  assert.deepEqual(loadPendingAttempt(store), first);
  assert.equal(attemptFor(store, input, 1_000_000_060_000).key, first.key, "a reload within the window replays");
  assert.notEqual(attemptFor(store, { ...input, destinationStopSequence: 3 }, 1_000_000_060_000).key, first.key, "another ride is another attempt");
  store.set("tapso.rider.pendingCreate.v1", "{not json");
  assert.equal(loadPendingAttempt(store), null);
  assert.equal(store.get("tapso.rider.pendingCreate.v1"), null, "a corrupt attempt is removed");
});

test("creation stores the ride bearer, not the secret, and remembers the journey", async () => {
  const fake = fakeApi({});
  const { c, store } = controller(fake.api);
  const ride = await c.start(PLAN);
  assert.ok(ride);
  const create = fake.calls[0]!;
  assert.equal(ride.sessionId, serverDerive(create.secret!, create.key!).id);
  const stored = store.get(ACTIVE_RIDE_STORAGE_KEY)!;
  assert.ok(!stored.includes(create.secret!), "the creation secret is not kept");
  assert.ok(!stored.includes("sessionToken"), "the view is stored without the token field");
  assert.equal(loadPendingAttempt(store), null, "the attempt is cleared once the ride exists");
  assert.equal(loadJourneys(store).recent.length, 1);
  assert.equal(c.snapshot.phase, "active");
});

test("an ambiguous creation is replayed with the same secret and key", async () => {
  const fake = fakeApi({ create: [new TransitFailure("timedOut"), new TransitFailure("server", 502, "PROVIDER_UNAVAILABLE"), "replay"] });
  const { c } = controller(fake.api);
  const ride = await c.start(PLAN);
  assert.ok(ride);
  const creates = fake.calls.filter((call) => call.op === "create");
  assert.equal(creates.length, 3);
  assert.equal(new Set(creates.map((call) => call.key)).size, 1, "one key across replays");
  assert.equal(new Set(creates.map((call) => call.secret)).size, 1, "one secret across replays");
});

test("double taps share one creation", async () => {
  const fake = fakeApi({});
  const { c } = controller(fake.api);
  const [a, b] = await Promise.all([c.start(PLAN), c.start(PLAN)]);
  assert.equal(a, b);
  assert.equal(fake.calls.filter((call) => call.op === "create").length, 1);
  assert.equal(await c.start({ ...PLAN, destination: { sequence: 11, name: "SYN-11" } }), a, "an open ride is never replaced");
});

test("a definitive refusal is not retried and starts the next try fresh", async () => {
  const fake = fakeApi({ create: [new TransitFailure("rejected", 400, "INVALID_INPUT")] });
  const { c, store } = controller(fake.api);
  assert.equal(await c.start(PLAN), null);
  assert.equal(fake.calls.length, 1);
  assert.equal(c.snapshot.fatal?.failure, "rejected");
  assert.equal(loadPendingAttempt(store), null);
});

test("an ambiguous failure past the replays keeps the attempt for the next tap", async () => {
  const fake = fakeApi({ create: [1, 2, 3, 4].map(() => new TransitFailure("offline")) });
  const { c, store } = controller(fake.api);
  assert.equal(await c.start(PLAN), null);
  assert.equal(fake.calls.length, 4);
  assert.ok(loadPendingAttempt(store), "a later tap replays the same attempt");
});

test("reads drop out-of-order answers and 404/410/401 end the ride and its bearer", async () => {
  const fake = fakeApi({ read: [{ state: "awaiting_match" }, new TransitFailure("sessionExpired", 410, "SESSION_EXPIRED")] });
  const { c, store } = controller(fake.api);
  await c.start(PLAN);
  await c.refresh();
  assert.equal(c.snapshot.view?.state, "awaiting_match");
  await c.refresh();
  assert.equal(c.snapshot.phase, "ended");
  assert.equal(c.snapshot.fatal?.failure, "sessionExpired");
  assert.equal(store.get(ACTIVE_RIDE_STORAGE_KEY), null, "the bearer is deleted");
});

test("a transient read failure keeps the last view and is reported, not fatal", async () => {
  const fake = fakeApi({ read: [{ state: "tracking", selectedVehicleId: "V", progress: { currentStopSequence: 4, remainingStops: 6, phase: "active", source: "provider_stop_sequence" } }, new TransitFailure("providerTimeout", 504, "PROVIDER_TIMEOUT")] });
  const { c } = controller(fake.api);
  await c.start(PLAN);
  await c.refresh();
  await c.refresh();
  assert.equal(c.snapshot.phase, "active");
  assert.equal(c.snapshot.view?.progress?.remainingStops, 6);
  assert.equal(c.snapshot.lastError?.failure, "providerTimeout");
});

test("a hidden page schedules but does not poll", async () => {
  let visible = false;
  const fake = fakeApi({});
  const { c, timers } = controller(fake.api, memoryStore(), { visible: () => visible });
  await c.start(PLAN);
  const before = fake.calls.filter((call) => call.op === "read").length;
  timers.shift()!.fn();
  assert.equal(fake.calls.filter((call) => call.op === "read").length, before, "no read while hidden");
  visible = true;
  c.setVisible(true);
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(fake.calls.filter((call) => call.op === "read").length, before + 1, "coming back reads at once");
});

test("confirmation is never blindly retried: an ambiguous failure re-reads", async () => {
  const fake = fakeApi({ confirm: [new TransitFailure("timedOut")], read: [{ state: "tracking", selectedVehicleId: "V9", selectionMode: "explicit" }] });
  const { c } = controller(fake.api);
  await c.start(PLAN);
  await c.confirm("V9");
  assert.equal(fake.calls.filter((call) => call.op === "confirm").length, 1);
  assert.equal(c.snapshot.view?.selectedVehicleId, "V9", "the server's state wins");
});

test("ending deletes the bearer even when the server is unreachable", async () => {
  const fake = fakeApi({ end: [new TransitFailure("offline"), new TransitFailure("offline")] });
  const { c, store } = controller(fake.api);
  await c.start(PLAN);
  await c.end();
  assert.equal(c.snapshot.phase, "ended");
  assert.equal(store.get(ACTIVE_RIDE_STORAGE_KEY), null);
  assert.equal(fake.calls.filter((call) => call.op === "end").length, 2, "DELETE is retried once: it is idempotent");
});

test("a restored ride resumes with its last view; an expired one is dropped", async () => {
  const fake = fakeApi({});
  const store = memoryStore();
  const { c } = controller(fake.api, store);
  await c.start(PLAN);
  const restored = controller(fake.api, store).c;
  assert.equal(restored.snapshot.phase, "active");
  assert.equal(restored.snapshot.restored, true);
  assert.ok(restored.snapshot.view);
  assert.equal(loadActiveRide(store, Date.parse("2026-12-01T00:00:00.000Z")), null);
  assert.equal(store.get(ACTIVE_RIDE_STORAGE_KEY), null);
});

test("a corrupted stored ride is removed, never repaired", () => {
  const store = memoryStore({ [ACTIVE_RIDE_STORAGE_KEY]: JSON.stringify({ v: 1, sessionId: "r2_short", token: "x" }) });
  assert.equal(loadActiveRide(store, 0), null);
  assert.equal(store.get(ACTIVE_RIDE_STORAGE_KEY), null);
});

test("journeys: one bad record never costs the others; catalog drift is detected", () => {
  const good = { plan: PLAN, at: 2, saved: true };
  const store = memoryStore({ "tapso.rider.journeys.v1": JSON.stringify({ v: 1, entries: [good, { plan: { routeId: "x" }, at: 1, saved: false }, good] }) });
  const library = loadJourneys(store);
  assert.equal(library.saved.length, 1, "duplicates collapse to one");
  assert.equal(library.dropped, 1);
  const stops = [{ sequence: 7, name: "SYN-7" }, { sequence: 10, name: "SYN-10" }];
  assert.ok(planMatchesCatalog(PLAN, () => stops));
  assert.ok(!planMatchesCatalog(PLAN, () => [{ sequence: 7, name: "SYN-7" }, { sequence: 10, name: "SYN-renamed" }]));
  assert.ok(!planMatchesCatalog(PLAN, () => null));
});

test("failure classification matches the native client", () => {
  assert.equal(classify(504, "PROVIDER_TIMEOUT"), "providerTimeout");
  assert.equal(classify(503, "PROVIDER_RATE_LIMITED"), "providerUnavailable");
  assert.equal(classify(503, "SESSION_STORE_UNAVAILABLE"), "sessionsUnavailable");
  assert.equal(classify(404, "SESSION_NOT_FOUND"), "sessionNotFound");
  assert.equal(classify(410, null), "sessionExpired");
  assert.equal(classify(429, "RATE_LIMITED"), "rateLimited");
  assert.equal(classify(401, "UNAUTHORIZED"), "unauthorized");
  assert.equal(classify(409, "SESSION_ID_COLLISION"), "conflict");
  assert.equal(classify(400, "INVALID_INPUT"), "rejected");
  assert.equal(classify(500, "INTERNAL_ERROR"), "server");
});

test("the HTTP client never puts credentials in the URL and classifies transport failures", async () => {
  const seen: Array<{ url: string; init: RequestInit }> = [];
  const client = new TransitApiClient({
    baseUrl: "https://api.synthetic.test/",
    isOnline: () => true,
    fetchImpl: async (url, init) => {
      seen.push({ url: String(url), init: init ?? {} });
      return new Response(JSON.stringify(sessionView("r2_x")), { status: 200, headers: { "content-type": "application/json" } });
    },
  });
  await client.readSession("r2_abc", "f".repeat(64));
  assert.equal(seen[0]!.url, "https://api.synthetic.test/v1/sessions/r2_abc");
  assert.ok(!seen[0]!.url.includes("f".repeat(64)));
  assert.equal((seen[0]!.init.headers as Record<string, string>).authorization, `Bearer ${"f".repeat(64)}`);
  assert.equal(seen[0]!.init.credentials, "omit");

  const unreachable = new TransitApiClient({ baseUrl: "https://x.test", isOnline: () => true, fetchImpl: async () => { throw new TypeError("Failed to fetch"); } });
  await assert.rejects(unreachable.readSession("r2_a", "a".repeat(64)), (error: TransitFailure) => error.failure === "unreachable");
  const offline = new TransitApiClient({ baseUrl: "https://x.test", isOnline: () => false, fetchImpl: async () => { throw new TypeError("Failed to fetch"); } });
  await assert.rejects(offline.readSession("r2_a", "a".repeat(64)), (error: TransitFailure) => error.failure === "offline");
  const badJson = new TransitApiClient({ baseUrl: "https://x.test", fetchImpl: async () => new Response("<html>", { status: 200 }) });
  await assert.rejects(badJson.readSession("r2_a", "a".repeat(64)), (error: TransitFailure) => error.failure === "unexpectedResponse");
  const expired = new TransitApiClient({ baseUrl: "https://x.test", fetchImpl: async () => new Response(JSON.stringify({ error: "SESSION_EXPIRED" }), { status: 410 }) });
  await assert.rejects(expired.readSession("r2_a", "a".repeat(64)), (error: TransitFailure) => error.failure === "sessionExpired" && !error.isAmbiguous);
});

function pendingResponse<T>() {
  let resolve!: (value: T) => void;
  let reject!: (reason: unknown) => void;
  const promise = new Promise<T>((yes, no) => { resolve = yes; reject = no; });
  return { resolve, reject, promise };
}

const NEXT_STOP: Partial<JourneySessionView> = {
  state: "tracking", selectedVehicleId: "V9",
  progress: { currentStopSequence: 9, remainingStops: 1, phase: "next_stop", source: "provider_stop_sequence" },
};

test("a restored, hidden or failed read cannot repeat a live next-stop announcement", async () => {
  const fake = fakeApi({ read: [NEXT_STOP, new TransitFailure("providerTimeout", 504), NEXT_STOP] });
  const { c, store } = controller(fake.api);
  await c.start(PLAN);
  await c.refresh();
  assert.equal(c.guidance()?.milestone, "nextStop");
  const restored = controller(fake.api, store).c;
  assert.equal(restored.guidance()?.milestone, null);
  assert.equal(restored.guidance()?.count, "lastKnown");
  await c.refresh();
  assert.equal(c.guidance()?.milestone, null);
  assert.equal(c.guidance()?.moment, "delayed");
  await c.refresh();
  assert.equal(c.guidance()?.milestone, "nextStop");
  c.setVisible(false);
  assert.equal(c.guidance()?.milestone, null);
});

test("simultaneous visibility, reconnect and taps share one read and respect Retry-After", async () => {
  let now = Date.parse("2026-11-30T12:00:00.000Z");
  const fake = fakeApi({ read: [new TransitFailure("rateLimited", 429, "RATE_LIMITED", 60), NEXT_STOP] });
  const { c, timers } = controller(fake.api, memoryStore(), { now: () => now });
  await c.start(PLAN);
  c.setVisible(true);
  c.setOnline(true);
  await Promise.all(Array.from({ length: 10 }, () => c.refresh()));
  const reads = () => fake.calls.filter(call => call.op === "read").length;
  assert.equal(reads(), 1);
  assert.equal(timers.length, 1);
  assert.equal(timers[0]!.ms, 60_000);
  c.setVisible(false);
  now += 52_000;
  c.setVisible(true);
  await c.refresh();
  assert.equal(reads(), 1);
  assert.deepEqual(timers.map(t => t.ms), [8000]);
  now += 8_000;
  await c.refresh();
  assert.equal(reads(), 2);
  assert.equal(c.guidance()?.milestone, "nextStop");
});

test("late confirmation from another ride cannot overwrite or expire the new ride", async () => {
  for (const stale of ["ok", "gone"]) {
    const fake = fakeApi({});
    const { c, store } = controller(fake.api);
    const old = (await c.start(PLAN))!;
    const gate = pendingResponse<void>();
    fake.api.confirmVehicle = async (id) => {
      await gate.promise;
      if (stale === "gone") throw new TransitFailure("sessionExpired", 410);
      return sessionView(id, NEXT_STOP);
    };
    const pending = c.confirm("V9");
    store.remove(ACTIVE_RIDE_STORAGE_KEY);
    const other = controller(fakeApi({}).api, store).c;
    const replacement = (await other.start(PLAN))!;
    assert.notEqual(replacement.sessionId, old.sessionId);
    c.syncFromStore();
    gate.resolve();
    await pending;
    assert.equal(c.snapshot.view?.id, replacement.sessionId);
    assert.equal(c.snapshot.ride?.sessionId, replacement.sessionId);
    assert.equal(c.snapshot.confirming, false);
    assert.equal(c.guidance(), null);
    assert.equal(loadActiveRide(store, Date.parse("2026-11-30T12:00:00.000Z"))?.sessionId, replacement.sessionId);
  }
});

test("a late end of a previous session leaves the new tab's ride intact", async () => {
  const fake = fakeApi({});
  const { c, store } = controller(fake.api);
  await c.start(PLAN);
  const gate = pendingResponse<void>();
  fake.api.endSession = () => gate.promise;
  const pending = c.end();
  store.remove(ACTIVE_RIDE_STORAGE_KEY);
  const replacement = (await controller(fakeApi({}).api, store).c.start(PLAN))!;
  c.syncFromStore();
  gate.resolve();
  await pending;
  assert.equal(c.snapshot.ride?.sessionId, replacement.sessionId);
  assert.equal(loadActiveRide(store, Date.parse("2026-11-30T12:00:00.000Z"))?.sessionId, replacement.sessionId);
});

test("response headers alone cannot cancel the body timeout", async () => {
  const client = new TransitApiClient({
    baseUrl: "https://x.test", timeoutMs: 20,
    fetchImpl: async (_url, options) => new Response(new ReadableStream({
      start(controller) {
        const fallback = setTimeout(() => controller.close(), 250);
        options!.signal!.addEventListener("abort", () => {
          clearTimeout(fallback);
          controller.error(options!.signal!.reason);
        });
      },
    })),
  });
  await assert.rejects(client.readSession("r2_a", "a".repeat(64)), (error: TransitFailure) => error.failure === "timedOut");
});

test("an old confirmation cannot reuse a vehicle from another session response", async () => {
  const fake = fakeApi({});
  const { c } = controller(fake.api);
  const ride = (await c.start(PLAN))!;
  fake.api.confirmVehicle = async () => sessionView("r2_" + "b".repeat(43), NEXT_STOP);
  await c.confirm("V9");
  assert.equal(c.snapshot.view?.id, ride.sessionId);
  assert.equal(c.guidance(), null);
});

test("a read overlapping a successful confirmation cannot end the ride on a late failure", async () => {
  const fake = fakeApi({});
  const { c } = controller(fake.api);
  const ride = (await c.start(PLAN))!;
  const pending = pendingResponse<JourneySessionView>();
  fake.api.readSession = () => pending.promise;
  const read = c.refresh();
  await c.confirm("V9");
  pending.reject(new TransitFailure("sessionExpired", 410));
  await read;
  assert.equal(c.snapshot.ride?.sessionId, ride.sessionId);
  assert.equal(c.snapshot.view?.selectedVehicleId, "V9");
});

test("a replacement persisted before the storage event wins over an old read", async () => {
  const fake = fakeApi({});
  const { c, store } = controller(fake.api);
  await c.start(PLAN);
  const pending = pendingResponse<JourneySessionView>();
  const read = fake.api.readSession;
  fake.api.readSession = (...args) => {
    fake.api.readSession = read;
    return pending.promise;
  };
  const inflight = c.refresh();
  store.remove(ACTIVE_RIDE_STORAGE_KEY);
  const replacement = (await controller(fakeApi({}).api, store).c.start(PLAN))!;
  pending.resolve(sessionView(fake.lastId(), NEXT_STOP));
  await inflight;
  assert.equal(c.snapshot.ride?.sessionId, replacement.sessionId);
  assert.equal(c.guidance(), null);
});

test("a browser without storage can still confirm a bus and finish", async () => {
  const store = memoryStore();
  store.set = () => false;
  const { c } = controller(fakeApi({}).api, store);
  await c.start(PLAN);
  await c.confirm("V9");
  assert.equal(c.snapshot.view?.selectedVehicleId, "V9");
  await c.end();
  assert.equal(c.snapshot.phase, "ended");
});
