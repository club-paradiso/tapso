/** SYNTHETIC: run the unchanged production evaluator against invented fleets. */
import test from "node:test";
import assert from "node:assert/strict";
import { evaluateCounterfactual, COUNTERFACTUALS, counterfactualGateBasis, counterfactualGateEvidence, runCounterfactuals } from "../src/passiveCounterfactual.ts";
import { matchVehicleWithSourceFreshness, MATCHER_POLICY_VERSION, assertDirectedInvariant } from "../src/matching.ts";
import { replayMatching } from "../src/matchReplay.ts";
import { toBlindCapture } from "../src/passiveShadow.ts";
import { blindLabels } from "../src/passiveShadowEvaluate.ts";
import { recoveryCandidate, RECOVERY_CANDIDATE_POLICY, recoveryMissingCandidate, RECOVERY_MISSING_POLICY, recoveryLagCandidate, RECOVERY_LAG_POLICY } from "../../../scripts/matcher-evidence/recovery-candidate.ts";
import { recoveryCases, blindEdgeCases } from "./recoverySyntheticCases.ts";
import { baseSlow, baseA } from "./syntheticCounterfactualBases.ts";

const options = {matcher: recoveryCandidate, matcherPolicy: RECOVERY_CANDIDATE_POLICY};
for (const fixture of recoveryCases()) {
  const {passiveCase:c,context,cf,application:a,base} = fixture;
  test(`SYNTHETIC ${cf.id} S=${c.meta.boardingSequence}: stock first commit wrong, experimental veto abstains`,()=>{
    const old = evaluateCounterfactual(c,context,cf,a);
    const next = evaluateCounterfactual(c,context,cf,a,options);
    assert.notEqual(base.outcome,"wrong","unmodified control");
    assert.equal(old.outcome,"wrong");
    assert.ok(old.expectationFailures.includes("NOT_WRONG"));
    assert.equal(old.groundTruth.status,"QUALIFIED");
    assert.notEqual(old.committedVehicleId,old.groundTruth.truth.vehicleId);
    assert.deepEqual(next.groundTruth,old.groundTruth,"never change scoring truth");
    assert.equal(next.outcome,"abstain");
    assert.equal(next.committedVehicleId,undefined);
    assert.equal(next.directedInvariantViolated,false);
    assert.equal(next.result?.selectionsWhileNotFresh,0);
    assert.deepEqual(next.expectationFailures,[]);
    const isolated = cf.family==="reappearance"
      ? {matcher:recoveryMissingCandidate,matcherPolicy:RECOVERY_MISSING_POLICY}
      : {matcher:recoveryLagCandidate,matcherPolicy:RECOVERY_LAG_POLICY};
    const alone = evaluateCounterfactual(c,context,cf,a,isolated);
    assert.equal(alone.outcome,"abstain","isolated family guard");
    assert.deepEqual(alone.groundTruth,old.groundTruth);
    assert.equal(next.groundTruthShiftMismatch,false);
    if (cf.family==="reappearance") {
      const commit = Date.parse(old.commitAt!);
      const trueId = context.truth.vehicleId;
      const before = a.input.snapshots.filter(s=>Date.parse(s.capturedAt)<commit);
      assert.ok(before.some(s=>s.vehicles.some(v=>v.vehicleId===trueId)),"actually saw truth in session");
      assert.ok(!a.input.snapshots.find(s=>Date.parse(s.capturedAt)===commit)!.vehicles.some(v=>v.vehicleId===trueId),"missing at erroneous commit");
      assert.ok(a.input.snapshots.some(s=>Date.parse(s.capturedAt)>commit && s.vehicles.some(v=>v.vehicleId===trueId && v.stopSequence!<c.meta.boardingSequence)),"same id returns before boarding");
    } else {
      // Receipts are anchored in the original poll; content is not.
      for(const snap of a.input.snapshots) {
        for(const row of snap.vehicles.filter(v=>v.vehicleId===context.truth.vehicleId)) {
          assert.equal(row.receivedAt,snap.capturedAt);
        }
      }
      if (c.meta.boardingSequence===11) assert.notEqual(old.groundTruth.truth.vehicleId,context.truth.vehicleId,"delayed content can change re-derived first arrival");
    }
  });
}

for (const {passiveCase:c,context,cf,application:a} of blindEdgeCases()) {
  test(`SYNTHETIC residual: ${cf.id} with an unseen competitor is not solved`,()=>{
    const old = evaluateCounterfactual(c,context,cf,a);
    const next = evaluateCounterfactual(c,context,cf,a,options);
    assert.equal(old.outcome,"wrong");
    assert.equal(next.outcome,"wrong","document remaining indistinguishable prefix");
    assert.equal(next.directedInvariantViolated,false);
    assert.ok(a.input.snapshots.filter(s=>Date.parse(s.capturedAt)<=Date.parse(old.commitAt!))
      .every(s=>s.vehicles.every(v=>v.vehicleId!==context.truth.vehicleId)));
  });
}

test("the candidate only vetoes a stock decision, preserves ranking and existing F21/F22/F24 memory",()=>{
  let observedVeto=0;
  for (const {passiveCase:c,application:a} of recoveryCases()) {
    const labels = blindLabels(a.input);
    replayMatching(toBlindCapture(a.input),{
      labels, recordDecisions:true, matcherPolicy:RECOVERY_CANDIDATE_POLICY,
      matcher(request,freshness){
        const stock=matchVehicleWithSourceFreshness(request,freshness);
        const next=recoveryCandidate(request,freshness);
        assertDirectedInvariant(request,next);
        assert.deepEqual(next.ranked,stock.ranked);
        if(next.status==="matched") assert.equal(next.selectedVehicleId,stock.selectedVehicleId);
        if(stock.status!=="matched") assert.equal(next.status,stock.status);
        for(const reason of stock.abstentionReasons??[]) assert.ok(next.abstentionReasons?.includes(reason));
        if(stock.passage?.contestedApproach) {
          assert.deepEqual(next.passage?.contestedApproach,stock.passage.contestedApproach);
        }
        if(stock.passage?.withheld) assert.deepEqual(next.passage?.withheld,stock.passage.withheld);
        if(stock.status==="matched"&&next.status!=="matched") observedVeto++;
        return next;
      }
    });
  }
  assert.ok(observedVeto>0);
  // A separate near-pair trace exercises the inherited contest (not the veto's
  // own withholding). See existing matching.test.ts F21/F22/F24 regressions.
  const stream=baseA();
  const stops=stream.stops;
  const now=stream.snapshots[10]!.capturedAt;
  const rows=stream.snapshots[10]!.vehicles.slice(0,1);
  const lead={...rows[0]!,stopSequence:8};
  const follower={...lead,vehicleId:"SYN-FOLLOWER",stopSequence:7};
  const req={now,routeId:stream.routeId,boardingStopSequence:12,stops,candidates:[lead,follower]};
  const first=matchVehicleWithSourceFreshness(req,new Map());
  assert.ok(first.passage?.contestedApproach);
  const opened={...req,passage:first.passage,candidates:[{...lead,stopSequence:9},{...follower,stopSequence:3}]};
  const later=recoveryCandidate(opened,new Map());
  assert.deepEqual(later.passage?.contestedApproach,first.passage.contestedApproach);
  assert.ok(later.abstentionReasons?.includes("approach_contested_during_session"));
  const again=recoveryCandidate({...opened,passage:later.passage},new Map());
  assert.deepEqual(again.passage?.contestedApproach,first.passage.contestedApproach);
  assert.ok(again.abstentionReasons?.includes("approach_contested_during_session"));
});

test("stable single vehicle and on-board cases retain production outcomes; candidate cannot become gate evidence",()=>{
  const stream=baseSlow();
  const ids=["session_start_waiting","session_start_on_board"];
  const counterfactuals=COUNTERFACTUALS.filter(c=>ids.includes(c.id));
  const filter={counterfactuals,caseFilter:(meta:{boardingSequence:number})=>meta.boardingSequence===12};
  const old=runCounterfactuals([stream],filter);
  const next=runCounterfactuals([stream],{...filter,...options});
  assert.ok(old.report.totals.correct>0);
  assert.deepEqual(next.report.totals,old.report.totals);
  assert.equal(old.report.matcherPolicy,MATCHER_POLICY_VERSION);
  assert.equal(next.report.matcherPolicy,RECOVERY_CANDIDATE_POLICY);
  assert.equal(counterfactualGateEvidence(counterfactualGateBasis(next.report)),undefined);
});
