/**
 * `scripts/matcher-evidence/live-evidence.ts` end to end, over SYNTHETIC
 * collections only: invented routes and vehicles, labelled LIVE_PASSIVE by hand
 * (with the provider path that label requires) because the script refuses any
 * other stream. They are written to a temporary directory and removed; they
 * are not observations and never leave this test.
 *
 * The script evaluates one collection at a time and keeps only per-window
 * aggregates, so its memory is bounded by the largest window rather than by
 * how many are retained (the 2026-11-30 gate-evidence heap exhaustion held
 * every window's cases at once). This checks that what it writes is still
 * exactly what one run over every collection at once gives.
 */

import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtemp, mkdir, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import test from "node:test";

import { matcherSourceDigest } from "../../../scripts/matcher-evidence/sourceDigest.ts";
import { counterfactualGateEvidence, runCounterfactuals } from "../src/passiveCounterfactual.ts";
import { streamSha256, type PassiveObservationStream } from "../src/passiveShadow.ts";
import { runPassiveShadowPipeline } from "../src/passiveShadowPipeline.ts";
import { syntheticStream, type SyntheticBus } from "./syntheticCounterfactualBases.ts";

const REPOSITORY_ROOT = path.resolve(import.meta.dirname, "../../..");
const SCRIPT = path.join(REPOSITORY_ROOT, "scripts/matcher-evidence/live-evidence.ts");

function standIn(collectionId: string, routeId: string, stopCount: number, durationMs: number, buses: SyntheticBus[]): PassiveObservationStream {
  return {
    ...syntheticStream({ streamId: `${collectionId}-${routeId}`, routeId, stopCount, durationMs, pollMs: 10_000, providerPath: "tago-direct", sourceClass: "LIVE_PASSIVE", buses }),
    collectionId,
  };
}

async function writeCollection(root: string, collectionId: string, streams: PassiveObservationStream[]): Promise<string> {
  const directory = path.join(root, collectionId);
  await mkdir(path.join(directory, "streams"), { recursive: true });
  for (const stream of streams) await writeFile(path.join(directory, "streams", `${stream.streamId}.json`), JSON.stringify(stream));
  await writeFile(path.join(directory, "manifest.json"), JSON.stringify({
    collectionId,
    providerPath: "tago-direct",
    stopReason: "DURATION_REACHED",
    providerCalls: 1,
    failedCalls: 0,
    streams: streams.map((stream) => ({ streamId: stream.streamId, routeId: stream.routeId, sha256: streamSha256(stream) })),
  }));
  return directory;
}

test("live-evidence.ts writes, one window at a time, what one run over every window at once gives", async (t) => {
  const workspace = await mkdtemp(path.join(tmpdir(), "tapso-live-evidence-"));
  t.after(() => rm(workspace, { recursive: true, force: true }));
  const raw = path.join(workspace, "raw");
  const windows: Array<{ id: string; streams: PassiveObservationStream[] }> = [
    {
      id: "syn-window-1",
      streams: [
        standIn("syn-window-1", "SYN-LE-R1", 12, 600_000, [
          { id: "SYN-LE-9001", startSequence: 2, msPerStop: 40_000 },
          { id: "SYN-LE-9002", startSequence: 1, msPerStop: 40_000, appearsAtMs: 90_000 },
        ]),
        standIn("syn-window-1", "SYN-LE-R2", 10, 600_000, [{ id: "SYN-LE-9101", startSequence: 1, msPerStop: 35_000 }]),
      ],
    },
    { id: "syn-window-2", streams: [standIn("syn-window-2", "SYN-LE-R1", 10, 480_000, [{ id: "SYN-LE-9001", startSequence: 1, msPerStop: 35_000 }])] },
    // Polled too briefly for any case: evaluated, counted as a collection, no unit.
    { id: "syn-window-3", streams: [standIn("syn-window-3", "SYN-LE-R3", 10, 20_000, [{ id: "SYN-LE-9201", startSequence: 3, msPerStop: 35_000 }])] },
  ];
  const directories = [];
  for (const window of windows) directories.push(await writeCollection(raw, window.id, window.streams));
  // An interrupted window: stream files, no manifest. Left out and named.
  await mkdir(path.join(raw, "syn-window-4", "streams"), { recursive: true });
  await writeFile(path.join(raw, "syn-window-4", "streams", "partial.json"), "{}");
  directories.push(path.join(raw, "syn-window-4"));

  const outLive = path.join(workspace, "out", "live-replay-evidence.json");
  const outCounterfactual = path.join(workspace, "out", "counterfactual-live-evidence.json");
  const child = spawn(process.execPath, [
    "--experimental-strip-types", SCRIPT, ...directories, "--skip-incomplete", `--out-live=${outLive}`, `--out-counterfactual=${outCounterfactual}`,
  ], { cwd: REPOSITORY_ROOT });
  let stdout = "";
  let stderr = "";
  child.stdout.on("data", (data) => { stdout += data.toString(); });
  child.stderr.on("data", (data) => { stderr += data.toString(); });
  const code = await new Promise((resolve) => child.once("close", resolve));
  assert.equal(code, 0, stderr);

  // One window in flight at a time, twice (the in-process determinism pass), and named in the log.
  const progress = stderr.split("\n").filter((line) => line.startsWith("live-evidence: pass "));
  assert.deepEqual(progress.map((line) => /^live-evidence: pass (\d)\/2, window (\d)\/3 (\S+):/.exec(line)?.slice(1).join(" ")), [
    "1 1 syn-window-1", "1 2 syn-window-2", "1 3 syn-window-3", "2 1 syn-window-1", "2 2 syn-window-2", "2 3 syn-window-3",
  ]);

  // The counterfactual evidence is byte for byte that of one run over every window's streams at once.
  const allStreams = windows.flatMap((window) => window.streams);
  const whole = counterfactualGateEvidence(runCounterfactuals(allStreams).report);
  assert.ok(whole);
  const digest = matcherSourceDigest(REPOSITORY_ROOT).sha256;
  assert.equal(await readFile(outCounterfactual, "utf8"), `${JSON.stringify({ ...whole, matcherSourceSha256: digest }, null, 2)}\n`);

  const live = JSON.parse(await readFile(outLive, "utf8"));
  assert.equal(live.collections, 3);
  assert.equal(live.deterministicAcrossRuns, true);
  assert.equal(live.matcherSourceSha256, digest);
  assert.equal(live.cases, windows.reduce((sum, window) =>
    sum + runPassiveShadowPipeline(window.streams, { maxPerturbationCases: 0, createdAt: "1970-01-01T00:00:00.000Z" }).summary.live.cases, 0));
  assert.ok(live.trajectories > 0);
  assert.equal(live.collectionWindows, 2, "the window with no case adds no window");
  assert.deepEqual(live.detail.map((row: { collectionId: string }) => row.collectionId), ["syn-window-1", "syn-window-2", "syn-window-3"]);
  assert.deepEqual(live.skipped.map((row: { collection: string }) => row.collection), ["syn-window-4"]);
  for (const text of [stdout, await readFile(outLive, "utf8"), await readFile(outCounterfactual, "utf8")]) {
    assert.ok(!text.includes("SYN-LE-9"), "no vehicle id leaves the script");
  }
});
