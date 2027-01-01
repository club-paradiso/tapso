/** SYNTHETIC ONLY: invented timetable, geometry, vehicle ids and receipts. */
import { syntheticStream, T0, type SyntheticBus } from "./syntheticCounterfactualBases.ts";
import { generatePassiveCases, sortedSnapshots } from "../src/passiveShadow.ts";
import { COUNTERFACTUALS, counterfactualContext, evaluateCounterfactual } from "../src/passiveCounterfactual.ts";
import assert from "node:assert/strict";

export function recoveryCase(id: string, stop: number, buses: SyntheticBus[], dwellA = false) {
  const stream = syntheticStream({streamId: "synthetic-recovery-"+id+"-s"+stop, routeId: "SYN-RECOVERY",
    buses, stopCount: 20, durationMs: 650_000, pollMs: 10_000});
  if (dwellA) {
    // Keep the first bus at S-1 for 80 s, then use its earlier moving content.
    // Receipts remain the original timestamps. This is a synthetic movement model,
    // not an inferred physical timeline; the actual counterfactual is applied below.
    const original = stream.snapshots.map(s => ({...s, vehicles:s.vehicles.map(v=>({...v}))}));
    for (const [i,s] of stream.snapshots.entries()) {
      if (i<14) continue;
      const source = original[Math.max(13,i-8)]?.vehicles.find(v=>v.vehicleId==="SYN-A");
      s.vehicles = s.vehicles.filter(v=>v.vehicleId!=="SYN-A");
      if (source) s.vehicles.push({...source,receivedAt:s.capturedAt});
    }
  }
  const generated = generatePassiveCases([stream], {scenarios: ["WAIT_AT_STOP"]});
  const passiveCase = generated.cases.find(c=>c.meta.boardingSequence===stop && Date.parse(c.meta.sessionStartAt)===T0);
  assert.ok(passiveCase, id);
  const context = counterfactualContext(passiveCase, generated.vault.reveal(passiveCase.meta.caseId), sortedSnapshots(stream));
  const cf = COUNTERFACTUALS.find(c=>c.id===id)!;
  const application = cf.apply(passiveCase,context);
  assert.ok(application,id);
  const identity = COUNTERFACTUALS.find(c=>c.id==="session_start_waiting")!;
  const base = evaluateCounterfactual(passiveCase,context,identity,identity.apply(passiveCase,context)!);
  return {stream,passiveCase,context,cf,application,base};
}
export const bus = (id: string,startSequence:number,msPerStop:number) => ({id,startSequence,msPerStop});
export const recoveryCases = () => [
  recoveryCase("reappearance_60s",12,[bus("SYN-A",6,30_000),bus("SYN-B",1,12_000)]),
  recoveryCase("reappearance_100s",12,[bus("SYN-A",1,12_000),bus("SYN-B",7,60_000)],true),
  recoveryCase("delayed_movement_20s",10,[bus("SYN-A",2,15_000),bus("SYN-B",5,30_000)]),
  recoveryCase("delayed_movement_40s",12,[bus("SYN-A",2,15_000),bus("SYN-B",5,30_000)]),
  recoveryCase("delayed_movement_40s",11,[bus("SYN-A",2,30_000),bus("SYN-B",7,60_000)]),
];

/** No prior sighting in the matcher-visible prefix: this is not a genuine
 * observed disappearance. Both transforms can hide a vehicle from session
 * start. These intentionally remain unresolved negative controls. */
export const blindEdgeCases = () => [
  recoveryCase("reappearance_60s",10,[bus("SYN-A",2,15_000),bus("SYN-B",5,30_000)]),
  recoveryCase("delayed_movement_40s",9,[bus("SYN-A",2,15_000),bus("SYN-B",5,40_000)]),
];
