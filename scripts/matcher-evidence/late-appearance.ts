/**
 * Issue #74. Aggregate late appearances over retained collections without
 * writing traces, identifiers or locations. This is diagnostic output only.
 * The complete live-evidence.ts catalogue is still required by CA-5.
 * node --experimental-strip-types scripts/matcher-evidence/late-appearance.ts <collection-dir>...
 */
import path from "node:path";
import { generatePassiveCases } from "../../services/api/src/passiveShadow.ts";
import { COUNTERFACTUALS, counterfactualContext, evaluateCounterfactual } from "../../services/api/src/passiveCounterfactual.ts";
import { installNetworkGuard, loadVerifiedCollection, rawTree } from "../passive-shadow/rawCollection.ts";
import { matcherSourceDigest } from "./sourceDigest.ts";

const guard = installNetworkGuard("late-appearance.ts");
const root = path.resolve(import.meta.dirname, "../..");
const digest = matcherSourceDigest(root).sha256;
const directories = process.argv.slice(2);
if (!directories.length) throw new Error("Supply the verified collection directories");
const byCollection = new Set<string>();
const trees = new Map<string, string>();
const rows = [1, 2, 3].map((k) => {
  const variant = COUNTERFACTUALS.find((v) => v.id === `late_appearance_s_minus_${k}`);
  if (!variant) throw new Error("Missing late-appearance variant");
  return { variant, outcomes: {} as Record<string, number>, correctMs: [] as number[],
    applicable: 0, failing: 0, invariantErrors: 0, nonFreshSelections: 0, staleRejections: 0 };
});
let bases = 0;
let withSnapshots = 0;
for (const directory of directories) {
  const before = await rawTree(directory);
  const { streams, manifest } = await loadVerifiedCollection(directory);
  if (byCollection.has(manifest.collectionId)) throw new Error("Duplicate collection");
  byCollection.add(manifest.collectionId);
  trees.set(directory, before.sha256);
  if (streams.some((s) => s.sourceClass !== "LIVE_PASSIVE")) throw new Error("Expected retained passive inputs");
  if (!streams.some((s) => s.snapshots.length)) continue;
  withSnapshots++;
  const generated = generatePassiveCases(streams);
  bases += generated.cases.length;
  const snapshots = new Map(streams.map((s) => [s.streamId,
    [...s.snapshots].sort((a, b) => Date.parse(a.capturedAt) - Date.parse(b.capturedAt))]));
  for (const base of generated.cases) {
    const truth = generated.vault.reveal(base.meta.caseId);
    const context = counterfactualContext(base, truth, snapshots.get(base.meta.streamId) ?? []);
    for (const row of rows) {
      const { variant, outcomes } = row;
      if (!variant.scenarios.includes(base.meta.scenario)) continue;
      const application = variant.apply(base, context);
      if (!application) continue;
      row.applicable++;
      const result = evaluateCounterfactual(base, context, variant, application);
      const bucket = result.outcome ?? "indeterminate";
      outcomes[bucket] = (outcomes[bucket] ?? 0) + 1;
      if (result.expectationFailures.length) row.failing++;
      if (result.directedInvariantViolated || result.matcherInvariantError) row.invariantErrors++;
      row.nonFreshSelections += result.result?.selectionsWhileNotFresh ?? 0;
      row.staleRejections += result.result?.staleRejections ?? 0;
      if (bucket === "correct" && result.commitAt) {
        row.correctMs.push(Date.parse(result.commitAt) - application.sessionStartAt);
      }
    }
  }
  console.error(`${byCollection.size}/${directories.length} archives, ${bases} generated cases`);
}
for (const [directory, expected] of trees) {
  if ((await rawTree(directory)).sha256 !== expected) throw new Error("Evidence changed while replaying");
}
if (guard.attempts || digest !== matcherSourceDigest(root).sha256) throw new Error("Replay integrity check failed");
console.log(JSON.stringify({
  evidenceClass: "SYNTHETIC_OR_PERTURBED", basis: "COUNTERFACTUAL_OF_LIVE_PASSIVE",
  matcherSourceSha256: digest, archives: byCollection.size, withSnapshots, bases,
  rows: rows.map(({ variant, correctMs, outcomes, ...counts }) => {
    correctMs.sort((a, b) => a - b);
    const qualified = counts.applicable - (outcomes.indeterminate ?? 0);
    const timed = correctMs.length;
    const commits = (outcomes.correct ?? 0) + (outcomes.wrong ?? 0);
    return { counterfactual: variant.id, ...counts, qualified, outcomes,
      coverage: qualified ? commits / qualified : null,
      abstentionRate: qualified ? (outcomes.abstain ?? 0) / qualified : null,
      correctCommitsTimed: timed,
      medianSecondsFromSessionStart: timed ? correctMs[Math.ceil(timed / 2) - 1]! / 1000 : null };
  }),
}, null, 2));
