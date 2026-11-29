import { lstat, readFile, readdir, realpath } from "node:fs/promises";
import path from "node:path";
import { loadVerifiedCollection, rawTree } from "../passive-shadow/rawCollection.ts";

const ID_PATTERN = /^pv3-\d{8}T\d{6}Z-[0-9a-f]{8}$/;
const STOP_REASONS = new Set([
  "DURATION_REACHED", "NO_ROUTE_WITH_VEHICLES", "NO_ROUTE_AVAILABLE", "PREFLIGHT_PROVIDER_FAILURE",
  "CONSECUTIVE_PROVIDER_FAILURES", "PROVIDER_FAILURE_SPIKE", "STOP_REQUESTED", "CALL_BUDGET_EXHAUSTED",
]);

async function jsonFile(file: string, label: string): Promise<Record<string, unknown>> {
  try {
    if (!(await lstat(file)).isFile()) throw new Error("not a regular file");
    const value: unknown = JSON.parse(await readFile(file, "utf8"));
    if (value === null || typeof value !== "object" || Array.isArray(value)) throw new Error("not an object");
    return value as Record<string, unknown>;
  } catch {
    throw new Error(`missing or malformed ${label}`);
  }
}

export async function readWindowResult(raw: string, resultFile: string) {
  const { collectionId } = await jsonFile(resultFile, "collection result file");
  if (typeof collectionId !== "string" || !ID_PATTERN.test(collectionId)) throw new Error("invalid collection id");
  const root = await realpath(raw);
  const directory = path.join(root, collectionId);
  if (await realpath(directory) !== directory || !(await lstat(directory)).isDirectory()) {
    throw new Error("collection crossed the evidence workspace boundary");
  }
  const manifest = await jsonFile(path.join(directory, "manifest.json"), "collection manifest");
  if (manifest.collectionId !== collectionId || !["tago-direct", "tapso-public-api", "synthetic"].includes(String(manifest.providerPath))
    || typeof manifest.stopReason !== "string" || !STOP_REASONS.has(manifest.stopReason)
    || typeof manifest.providerCalls !== "number" || !Number.isSafeInteger(manifest.providerCalls) || manifest.providerCalls < 0
    || typeof manifest.failedCalls !== "number" || !Number.isSafeInteger(manifest.failedCalls)
    || manifest.failedCalls < 0 || manifest.failedCalls > manifest.providerCalls || !Array.isArray(manifest.streams)) {
    throw new Error("invalid collection manifest");
  }

  const streamRoot = path.join(directory, "streams");
  if (!(await lstat(streamRoot)).isDirectory()) throw new Error("invalid streams directory");
  for (const entry of await readdir(streamRoot, { withFileTypes: true })) {
    if (!entry.isFile() || !entry.name.endsWith(".json")) throw new Error("invalid collection stream entry");
  }
  const { streams } = await loadVerifiedCollection(directory);
  if (streams.some((stream) => stream.collectionId !== collectionId)) throw new Error("stream collection id differs from the manifest");
  const usable = streams.some((stream) => stream.snapshots.some((snapshot) => !snapshot.error && snapshot.vehicles.length > 0));
  const reason = manifest.stopReason;
  const status = reason === "PREFLIGHT_PROVIDER_FAILURE" || reason === "CONSECUTIVE_PROVIDER_FAILURES" || reason === "PROVIDER_FAILURE_SPIKE"
    ? "PROVIDER_UNAVAILABLE"
    : reason === "NO_ROUTE_WITH_VEHICLES" || (reason === "DURATION_REACHED" && !usable)
      ? "NO_RUNNING_SAMPLE"
      : reason === "DURATION_REACHED" ? "USABLE" : "PARTIAL";
  return {
    directory, collectionId, status, stopReason: reason, providerPath: manifest.providerPath,
    providerCalls: manifest.providerCalls, failedCalls: manifest.failedCalls, streams: streams.length,
    rawTreeSha256: (await rawTree(directory)).sha256,
  };
}
