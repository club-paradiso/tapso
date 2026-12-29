/** SYNTHETIC ONLY. Comparison of the unmodified evaluator + stock matcher
 * vs an offline experimental veto. All 56 transforms; explicitly filtered
 * invented bases. Never feed this output to the release gate. */
import assert from "node:assert/strict";
import { COUNTERFACTUALS, runCounterfactuals, counterfactualGateBasis, counterfactualGateEvidence } from "../../services/api/src/passiveCounterfactual.ts";
import { baseA, baseR, baseSlow, inBaseA, inBaseR } from "../../services/api/test/syntheticCounterfactualBases.ts";
import { recoveryCases, blindEdgeCases } from "../../services/api/test/recoverySyntheticCases.ts";
import { recoveryCandidate, RECOVERY_CANDIDATE_POLICY } from "./recovery-candidate.ts";

const fixtures = [...recoveryCases(), ...blindEdgeCases()];
const targeted = new Map(fixtures.map(({stream,passiveCase})=>[stream.streamId,passiveCase.meta.caseId]));
const streams = [baseA(),baseR(),baseSlow(),...fixtures.map(f=>f.stream)];
assert.equal(new Set(streams.map(s=>s.streamId)).size,streams.length);
const options = {keepEvaluations:true, caseFilter(meta: {streamId:string,boardingSequence:number,caseId:string}) {
  if (meta.streamId==="cf-synthetic-base-a") return inBaseA(meta);
  if (meta.streamId==="cf-synthetic-base-r") return inBaseR(meta);
  if (meta.streamId==="cf-synthetic-base-slow") return meta.boardingSequence===12;
  return targeted.get(meta.streamId)===meta.caseId;
}};
const baseline = runCounterfactuals(streams,options);
const candidate = runCounterfactuals(streams,{...options,matcher:recoveryCandidate,matcherPolicy:RECOVERY_CANDIDATE_POLICY});
assert.equal(counterfactualGateEvidence(counterfactualGateBasis(candidate.report)),undefined);
assert.equal(COUNTERFACTUALS.length,56);
const old=baseline.evaluations!, next=candidate.evaluations!;
const key=(e:typeof old[number])=>JSON.stringify([e.caseId,e.counterfactualId]);
const byKey=new Map(next.map(e=>[key(e),e]));
assert.equal(byKey.size,next.length);
assert.equal(old.length,next.length);
const transitions: Record<string,number>={};
const families: Record<string,{applicable:number,qualified:number,correctBefore:number,correctAfter:number,wrongBefore:number,wrongAfter:number,abstainBefore:number,abstainAfter:number,correctToWrong:number,nonFreshBefore:number,nonFreshAfter:number,violationsBefore:number,violationsAfter:number}>={};
for (const a of old) {
  const b=byKey.get(key(a));assert.ok(b);
  assert.deepEqual(b.groundTruth,a.groundTruth);
  assert.equal(b.groundTruthShiftMismatch,a.groundTruthShiftMismatch);
  const change=(a.outcome??"indeterminate")+" -> "+(b.outcome??"indeterminate");
  transitions[change]=(transitions[change]??0)+1;
  const f=families[a.family]??={applicable:0,qualified:0,correctBefore:0,correctAfter:0,wrongBefore:0,wrongAfter:0,abstainBefore:0,abstainAfter:0,correctToWrong:0,nonFreshBefore:0,nonFreshAfter:0,violationsBefore:0,violationsAfter:0};
  f.applicable++;
  f.qualified+=Number(a.groundTruth.status==="QUALIFIED");
  f.correctBefore+=Number(a.outcome==="correct");f.correctAfter+=Number(b.outcome==="correct");
  f.wrongBefore+=Number(a.outcome==="wrong");f.wrongAfter+=Number(b.outcome==="wrong");
  f.abstainBefore+=Number(a.outcome==="abstain");f.abstainAfter+=Number(b.outcome==="abstain");
  f.correctToWrong+=Number(a.outcome==="correct"&&b.outcome==="wrong");
  f.nonFreshBefore+=a.result?.selectionsWhileNotFresh??0;f.nonFreshAfter+=b.result?.selectionsWhileNotFresh??0;
  f.violationsBefore+=Number(a.directedInvariantViolated||!!a.matcherInvariantError);
  f.violationsAfter+=Number(b.directedInvariantViolated||!!b.matcherInvariantError);
}
function stats(run:typeof baseline) {
  const t=run.report.totals;
  const times=run.evaluations!.filter(e=>e.outcome==="correct"&&e.commitAt).map(e=>(Date.parse(e.commitAt!)-Date.parse(e.sessionStartAt))/1000).sort((a,b)=>a-b);
  return {...t, correctCoverage: t.correct/t.gtQualified, commitCoverage:(t.correct+t.wrong)/t.gtQualified,
    abstentionRate:t.abstain/t.gtQualified,otherQualified:t.gtQualified-t.correct-t.wrong-t.abstain,
    medianSecondsToCorrectCommit:times[Math.ceil(times.length/2)-1]??null};
}
console.log(JSON.stringify({sourceClass:"SYNTHETIC_OR_PERTURBED",countsAsLiveEvidence:false,independentRides:0,
  baseCases:baseline.report.baseCases, familiesExercised:baseline.report.familiesExercised,
  declaredTransformations:COUNTERFACTUALS.length,restrictions:candidate.report.restrictions,
  baseline:stats(baseline),candidate:stats(candidate),
  transitions,families},null,2));
