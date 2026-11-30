// SYNTHETIC. Run with redis-server and redis-cli on PATH. An isolated Unix socket, no TCP listener.
import assert from "node:assert/strict";
import { execFile, spawn } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import { once } from "node:events";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { promisify } from "node:util";
import { JourneySessionCoordinator } from "../../services/api/src/journeySession.ts";
import { UpstashJourneySessionStore } from "../../services/api/src/upstashSessionStore.ts";

const dir = await mkdtemp(join(tmpdir(), "tapso-redis-"));
const socket = join(dir, "redis.sock");
const redis = spawn("redis-server", ["--port", "0", "--unixsocket", socket, "--unixsocketperm", "700",
  "--dir", dir, "--save", "", "--appendonly", "no"], {stdio: "ignore"});
const ended = once(redis, "exit");
const run = promisify(execFile);
const command = async (args: string[]) => JSON.parse((await run("redis-cli", ["-s", socket, "--json", ...args])).stdout);
try {
  for (let attempt = 0; ; attempt++) {
    try { assert.equal(await command(["PING"]), "PONG"); break; }
    catch (error) { if (attempt >= 30) throw error; await sleep(50); }
  }
  const provider = {async stops() {return [1, 2, 3].map(sequence => ({stopId: "S" + sequence, name: "Synthetic", sequence}));},
    async vehicles() {return [];}};
  const store = () => new UpstashJourneySessionStore({restUrl: "https://synthetic.invalid", restToken: "synthetic",
    fetchImpl: async (_, init) => Response.json({result: await command(JSON.parse(String(init?.body)))})});
  const workers = Array.from({length: 10}, () => new JourneySessionCoordinator(provider, {store: store()}));
  const input = {routeId: "SYN-ROUTE", cityCode: "39", boardingStopSequence: 1, destinationStopSequence: 3};
  const deadline = Date.now() + 60_000;
  const id = "r2_synthetic";
  const results = await Promise.all(workers.map(worker => worker.createIdempotently(input, id, deadline)));
  assert.equal(results.filter(r => !r.replay).length, 1);
  assert.equal(new Set(results.map(r => r.session.id)).size, 1);
  await assert.rejects(workers[1]!.createIdempotently({...input, destinationStopSequence: 2}, id, deadline), {code: "SESSION_ID_COLLISION"});
  await workers[0]!.end(id);
  await assert.rejects(workers[2]!.createIdempotently(input, id, deadline), {code: "SESSION_EXPIRED"});
  const ttl = await command(["PTTL", store().keyFor(id) + ":receipt"]);
  assert.ok(ttl > 0 && ttl <= 600_000);
  await assert.rejects(workers[0]!.createIdempotently(input, "r2_synthetic-late", Date.now() - 1), {code: "SESSION_EXPIRED"});
  console.log("PASS Redis atomic create: 10 coordinators, 1 ride, payload conflict, revocation, receipt TTL and expired publication");
} finally {
  redis.kill();
  await ended;
  await rm(dir, {recursive: true, force: true});
}
