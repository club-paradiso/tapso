import { spawnSync } from "node:child_process";
import { appendFile, mkdir, mkdtemp, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { readWindowResult } from "./collection-output.ts";

const repo = fileURLToPath(new URL("../../", import.meta.url));
const request = JSON.parse(await readFile(path.join(repo, "ops/matcher-evidence/request.json"), "utf8")).collect;
const pool = Number(process.env.POOL ?? "NaN");
const raw = path.join(repo, "work/raw");
const report = path.join(repo, "work/window");
await mkdir(report, { recursive: true });
const attemptFiles = await mkdtemp(path.join(report, "attempt-"));
const attempts: Array<{ pool: number; exitCode?: number | null; signal?: string | null; status: string }> = [];

try {
  if (!Number.isInteger(pool) || pool < 0 || !request.pools[pool]) throw new Error("invalid collection pool");
  const provider = request.provider === "auto"
    ? process.env.TAGO_SERVICE_KEY ? "tago-direct" : "tapso-public-api"
    : request.provider;
  const direct = provider === "tago-direct";
  for (const index of new Set([pool, 0])) {
    const { routes, routeNumbers } = request.pools[index];
    const resultFile = path.join(attemptFiles, `result-${index}.json`);
    const child = spawnSync(process.execPath, [
      "--experimental-strip-types", path.join(repo, "scripts/passive-shadow/collect.ts"),
      "--yes", `--provider=${provider}`, `--city=${request.cityCode}`, `--routes=${routes}`, `--route-numbers=${routeNumbers}`,
      `--minutes=${direct ? request.directMinutes : request.publicMinutes}`,
      // Three routes at 5 s would exhaust 1,080 calls before a 30-minute
      // window ends once preflight and stop-list reads are counted.
      `--interval-ms=${direct ? 6_000 : 10_000}`,
      `--max-routes=${direct ? request.directMaxRoutes : request.publicMaxRoutes}`, `--out=${raw}`, `--result-file=${resultFile}`,
    ], { stdio: ["ignore", "inherit", "inherit"] });
    const attempt = { pool: index, exitCode: child.status, signal: child.signal, status: "COLLECTOR_FAILED" };
    attempts.push(attempt);
    if (child.error || child.signal || ![0, 4, 5].includes(child.status ?? -1)) {
      throw new Error("collector did not complete; check the process exit status and provider configuration");
    }
    attempt.status = "INVALID_OUTPUT";
    const result = await readWindowResult(raw, resultFile);
    if (result.providerPath !== provider
      || (child.status === 4 && result.status !== "NO_RUNNING_SAMPLE")
      || (child.status === 5 && result.status !== "PROVIDER_UNAVAILABLE")) {
      throw new Error("collector result does not match the exit status or requested real provider");
    }
    Object.assign(attempt, result, { directory: undefined });
    // A complete public window may take 60 minutes. Only an empty preflight
    // leaves enough time for a fallback inside the 100-minute workflow budget.
    if (child.status === 4 && index !== 0) continue;
    if (result.status === "NO_RUNNING_SAMPLE") {
      console.log("::notice title=No live evidence::No active sample in the bounded collection windows.");
    } else if (result.status !== "USABLE") {
      throw new Error(`collection ended with ${result.status}; inspect the sanitized window report`);
    }
    if (process.env.GITHUB_OUTPUT) {
      await appendFile(process.env.GITHUB_OUTPUT, `usable=${result.status === "USABLE"}\ncollection_dir=work/raw/${result.collectionId}\n`);
    }
    break;
  }
} catch (error) {
  console.error(`::error title=Matcher collection failed::${error instanceof Error ? error.message : "unexpected error"}`);
  process.exitCode = 1;
} finally {
  await writeFile(path.join(report, "summary.json"), JSON.stringify({
    commit: process.env.GITHUB_SHA,
    catalogVersion: JSON.parse(await readFile(path.join(repo, "services/api/data/jeju-transit-catalog.json"), "utf8")).catalogVersion,
    attempts,
  }, null, 2));
  if (process.env.GITHUB_STEP_SUMMARY) {
    await appendFile(process.env.GITHUB_STEP_SUMMARY, `Matcher window — ${attempts.map((a) => `pool ${a.pool}: ${a.status}`).join(", ") || "invalid configuration"}.\n`);
  }
}
