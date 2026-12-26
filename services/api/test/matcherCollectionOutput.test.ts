import assert from "node:assert/strict";
import { createServer } from "node:http";
import { mkdtemp, mkdir, readFile, rm, symlink, writeFile } from "node:fs/promises";
import { spawn } from "node:child_process";
import { tmpdir } from "node:os";
import path from "node:path";
import test from "node:test";
import { readWindowResult } from "../../../scripts/matcher-evidence/collection-output.ts";

const id = "pv3-20261129T000000Z-1234abcd";

test("the result file, not stdout, identifies a validated no-sample window", async (t) => {
  const workspace = await mkdtemp(path.join(tmpdir(), "tapso-evidence-"));
  t.after(() => rm(workspace, { recursive: true, force: true }));
  const raw = path.join(workspace, "raw");
  const result = path.join(workspace, "result.json");
  const directory = path.join(raw, id);
  await mkdir(path.join(directory, "streams"), { recursive: true });
  await writeFile(path.join(workspace, "stdout.txt"), '{"event":"provider_request"}\n/not/the/result\n');
  await writeFile(result, JSON.stringify({ collectionId: id }));
  const manifest = { collectionId: id, providerPath: "tago-direct", stopReason: "NO_ROUTE_WITH_VEHICLES", providerCalls: 5, failedCalls: 0, streams: [] };
  await assert.rejects(readWindowResult(raw, result), /manifest/);
  await writeFile(path.join(directory, "manifest.json"), "{");
  await assert.rejects(readWindowResult(raw, result), /manifest/);
  await writeFile(path.join(directory, "manifest.json"), JSON.stringify(manifest));
  assert.equal((await readWindowResult(raw, result)).status, "NO_RUNNING_SAMPLE");
  await writeFile(path.join(directory, "manifest.json"), JSON.stringify({ ...manifest, stopReason: "STOP_REQUESTED" }));
  assert.equal((await readWindowResult(raw, result)).status, "PARTIAL");
  await writeFile(path.join(directory, "manifest.json"), JSON.stringify({ ...manifest, stopReason: "DURATION_REACHED" }));
  assert.equal((await readWindowResult(raw, result)).status, "NO_RUNNING_SAMPLE");
  await writeFile(result, JSON.stringify({ collectionId: "../outside" }));
  await assert.rejects(readWindowResult(raw, result), /collection id/);
  await writeFile(result, JSON.stringify({ collectionId: id }));
  await rm(directory, { recursive: true });
  await symlink(workspace, directory);
  await assert.rejects(readWindowResult(raw, result), /boundary/);
});

test("the collector emits a file for empty and failed preflight reads", async (t) => {
  const workspace = await mkdtemp(path.join(tmpdir(), "tapso-collect-"));
  t.after(() => rm(workspace, { recursive: true, force: true }));
  let providerStatus = 200;
  const server = createServer((_request, response) => {
    response.writeHead(providerStatus, { "content-type": "application/json" });
    response.end(JSON.stringify({ items: [] }));
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => new Promise<void>((resolve) => server.close(() => resolve())));
  const address = server.address();
  assert.ok(address && typeof address === "object");
  const base = `http://127.0.0.1:${address.port}`;
  for (const [status, expected, exit] of [[200, "NO_RUNNING_SAMPLE", 4], [503, "PROVIDER_UNAVAILABLE", 5], [429, "PROVIDER_UNAVAILABLE", 5]] as const) {
    providerStatus = status;
    const raw = path.join(workspace, "raw");
    const result = path.join(workspace, `result-${status}.json`);
    const child = spawn(process.execPath, [
      "--experimental-strip-types", new URL("../../../scripts/passive-shadow/collect.ts", import.meta.url).pathname,
      "--yes", "--provider=tapso-public-api", `--api-base=${base}`, "--routes=SYN-A",
      `--out=${raw}`, `--result-file=${result}`,
    ], { stdio: "ignore" });
    assert.equal(await new Promise((resolve) => child.once("close", resolve)), exit);
    assert.match(await readFile(result, "utf8"), /collectionId/);
    assert.equal((await readWindowResult(raw, result)).status, expected);
  }
});

test("a synthetic collection produces a sanitized offline summary", async (t) => {
  const workspace = await mkdtemp(path.join(tmpdir(), "tapso-collect-replay-"));
  t.after(() => rm(workspace, { recursive: true, force: true }));
  const raw = path.join(workspace, "raw");
  const output = path.join(workspace, "result.json");
  const summary = path.join(workspace, "summary.json");
  const rawVehicleId = "SYNTHETIC-private-vehicle-number";
  const routeId = "SYN-A";
  let tick = 0;
  const server = createServer((request, response) => {
    const stops = [1, 2, 3, 4].map((sequence) => ({ stopId: `S${sequence}`, name: `Synthetic stop ${sequence}`, sequence }));
    const stop = stops[Math.min(tick++, stops.length - 1)]!;
    const items = request.url?.startsWith("/v1/stops") ? stops : [{
      vehicleId: rawVehicleId, routeId, timestampSource: "unavailable",
      receivedAt: new Date().toISOString(), stopId: stop.stopId, stopSequence: stop.sequence,
    }];
    response.writeHead(200, { "content-type": "application/json" });
    response.end(JSON.stringify({ items }));
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => new Promise<void>((resolve) => server.close(() => resolve())));
  const address = server.address();
  assert.ok(address && typeof address === "object");
  // Accelerate only the test child's wall clock, keeping the real CLI and HTTP adapter.
  const clock = path.join(workspace, "clock.mjs");
  await writeFile(clock, `
    import { setTimeout as delay } from "node:timers";
    const RealDate = Date;
    let advance = 0;
    globalThis.setTimeout = (callback, ms, ...args) => {
      advance += ms;
      return delay(callback, 2, ...args);
    };
    globalThis.Date = class extends RealDate {
      constructor(...args) { super(...(args.length ? args : [RealDate.now() + advance])); }
      static now() { return RealDate.now() + advance; }
    };
  `);
  const run = (file: string, args: string[], additional: string[] = []) => new Promise<{ code: number | null; logs: string }>((resolve, reject) => {
    const script = new URL(`../../../scripts/passive-shadow/${file}`, import.meta.url);
    const child = spawn(process.execPath, ["--experimental-strip-types", ...additional, script.pathname, ...args]);
    let logs = "";
    child.stdout.on("data", (data) => { logs += data.toString(); });
    child.stderr.on("data", (data) => { logs += data.toString(); });
    child.once("error", reject);
    child.once("close", (code) => resolve({ code, logs }));
  });
  const gathered = await run("collect.ts", [
    "--yes", "--provider=tapso-public-api", `--api-base=http://127.0.0.1:${address.port}`, `--routes=${routeId}`,
    "--minutes=1", "--interval-ms=5000", `--out=${raw}`, `--result-file=${output}`,
  ], ["--import", clock]);
  assert.equal(gathered.code, 0, gathered.logs);
  const result = await readWindowResult(raw, output);
  assert.equal(result.status, "USABLE");
  assert.equal(result.providerPath, "synthetic");
  const evaluated = await run("evaluate.ts", [
    result.directory, `--summary=${summary}`, `--sensitive-out=${path.join(workspace, "sensitive")}`,
  ]);
  assert.equal(evaluated.code, 0, evaluated.logs);
  const published = await readFile(summary, "utf8");
  assert.ok(!published.includes(rawVehicleId));
  assert.equal(JSON.parse(published).provenance.rawTreeSha256, result.rawTreeSha256);
});

test("expired historical artifacts fail explicitly before replay", async (t) => {
  const workspace = await mkdtemp(path.join(tmpdir(), "tapso-artifact-"));
  t.after(() => rm(workspace, { recursive: true, force: true }));
  await writeFile(path.join(workspace, "curl"), "#!/bin/sh\nprintf '410'\n", { mode: 0o700 });
  const result = await artifactCommand("download-legacy", path.join(workspace, "legacy.zip"), {
    ...process.env, PATH: `${workspace}:${process.env.PATH}`, GH_TOKEN: "synthetic", GITHUB_REPOSITORY: "synthetic/mock", ARTIFACT_ID: "1",
  });
  assert.equal(result.code, 1);
  assert.match(result.stdout, /Legacy evidence expired/);
});

test("a partial sanitized output set cannot be published", async (t) => {
  const workspace = await mkdtemp(path.join(tmpdir(), "tapso-publish-"));
  t.after(() => rm(workspace, { recursive: true, force: true }));
  const files = ["current-policy-summary", "migration-summary", "migration-cases", "counterfactual-summary", "passive-shadow-validation-v3-wrong-commits"];
  for (const file of files.slice(0, -1)) await writeFile(path.join(workspace, `${file}.json`), "{}");
  const incomplete = await artifactCommand("verify-sanitized", workspace);
  assert.equal(incomplete.code, 1);
  assert.match(incomplete.stdout, /Partial matcher evidence/);
  await writeFile(path.join(workspace, `${files.at(-1)}.json`), "{}");
  assert.equal((await artifactCommand("verify-sanitized", workspace)).code, 0);
});

function artifactCommand(operation: string, arg: string, env = process.env) {
  return new Promise<{ code: number | null; stdout: string }>((resolve, reject) => {
    const script = new URL("../../../scripts/matcher-evidence/artifacts.sh", import.meta.url).pathname;
    const child = spawn("bash", [script, operation, arg], { env });
    let stdout = "";
    child.stdout.on("data", (chunk) => { stdout += chunk.toString(); });
    child.once("error", reject);
    child.once("close", (code) => resolve({ code, stdout }));
  });
}

test("empty collection pool fields send no phantom route ID or route number", async (t) => {
  const workspace = await mkdtemp(path.join(tmpdir(), "tapso-pools-"));
  t.after(() => rm(workspace, { recursive: true, force: true }));
  const queries: string[] = [];
  const server = createServer((request, response) => {
    const { pathname, searchParams } = new URL(request.url!, "http://127.0.0.1");
    const number = searchParams.get("routeNo");
    queries.push(pathname + "/" + (number ?? searchParams.get("routeId")));
    response.setHeader("content-type", "application/json");
    response.end(JSON.stringify({ items: number === "365" ? [{ routeId: "SYN-DISCOVERED" }] : [] }));
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => new Promise<void>((resolve) => server.close(() => resolve())));
  const address = server.address();
  assert.ok(address && typeof address === "object");
  async function run(args: string[]) {
    queries.length = 0;
    const child = spawn(process.execPath, [
      "--experimental-strip-types", new URL("../../../scripts/passive-shadow/collect.ts", import.meta.url).pathname,
      "--yes", "--provider=tapso-public-api", `--api-base=http://127.0.0.1:${address.port}`,
      `--out=${workspace}`, ...args,
    ], { stdio: "ignore" });
    return new Promise<number | null>((resolve, reject) => {
      child.once("error", reject);
      child.once("close", resolve);
    });
  }
  assert.equal(await run(["--routes=", "--route-numbers=365"]), 4);
  assert.deepEqual(queries, ["/v1/routes/365", "/v1/vehicles/SYN-DISCOVERED"]);
  assert.equal(await run(["--routes=SYN-A", "--route-numbers="]), 4);
  assert.deepEqual(queries, ["/v1/vehicles/SYN-A"]);
  assert.equal(await run(["--routes=", "--route-numbers="]), 2);
  assert.deepEqual(queries, []);
  assert.equal(await run(["--routes", "--route-numbers=365"]), 2);
  assert.deepEqual(queries, []);
  assert.equal(await run(["--yes=", "--routes=SYN-A"]), 2);
  assert.deepEqual(queries, []);
  assert.equal(await run([]), 4);
  assert.deepEqual(queries, ["/v1/vehicles/JEB405136521", "/v1/vehicles/JEB405136522"]);
});
