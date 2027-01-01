/** SYNTHETIC ONLY. Full unmodified fixture population plus separate guard
 * ablations on the same 87-case restricted transformation basis. */
import assert from "node:assert/strict";
import { COUNTERFACTUALS, runCounterfactuals } from "../../services/api/src/passiveCounterfactual.ts";
import { baseA, baseR, baseSlow, inBaseA, inBaseR } from "../../services/api/test/syntheticCounterfactualBases.ts";
import { recoveryCases, blindEdgeCases } from "../../services/api/test/recoverySyntheticCases.ts";
import { recoveryCandidate, RECOVERY_CANDIDATE_POLICY, recoveryMissingCandidate, RECOVERY_MISSING_POLICY, recoveryLagCandidate, RECOVERY_LAG_POLICY } from "./recovery-candidate.ts";
const fixtures = [...recoveryCases(),...blindEdgeCases()];
const targeted = new Map(fixtures.map(({stream,passiveCase})=>[stream.streamId,passiveCase.meta.caseId]));
const streams = [baseA(),baseR(),baseSlow(),...fixtures.map(f=>f.stream)];
const filter = (meta:{streamId:string,boardingSequence:number,caseId:string})=>
  meta.streamId==="cf-synthetic-base-a"?inBaseA(meta):meta.streamId==="cf-synthetic-base-r"?inBaseR(meta):
    meta.streamId==="cf-synthetic-base-slow"?meta.boardingSequence===12:targeted.get(meta.streamId)===meta.caseId;
const ids=["session_start_waiting","session_start_on_board"];
const modes=[["stock",{}],["missing",{matcher:recoveryMissingCandidate,matcherPolicy:RECOVERY_MISSING_POLICY}],
  ["lag",{matcher:recoveryLagCandidate,matcherPolicy:RECOVERY_LAG_POLICY}],
  ["combined",{matcher:recoveryCandidate,matcherPolicy:RECOVERY_CANDIDATE_POLICY}]] as const;
const result:Record<string,unknown>={sourceClass:"SYNTHETIC_OR_PERTURBED",countsAsLiveEvidence:false, independentRides:0};
for(const [scope,opts] of [["unmodified",{counterfactuals:COUNTERFACTUALS.filter(c=>ids.includes(c.id))}],["catalogue",{caseFilter:filter}]] as const){
  const byMode:Record<string,unknown>={};let qualified:number|undefined;
  for(const [name,mode] of modes){
    const r=runCounterfactuals(streams,{...opts,...mode}).report;
    const t=r.totals;
    qualified??=t.gtQualified;assert.equal(t.gtQualified,qualified);
    const family=(f:string)=>{const rows=r.counterfactuals.filter(c=>c.family===f);return {correct:rows.reduce((s,x)=>s+x.correct,0),wrong:rows.reduce((s,x)=>s+x.wrong,0),abstain:rows.reduce((s,x)=>s+x.abstain,0)}};
    byMode[name]={baseCases:r.baseCases.evaluated,applicable:t.applicable,qualified:t.gtQualified,correct:t.correct,wrong:t.wrong,abstain:t.abstain,
      correctCoverage:t.correct/t.gtQualified,violations:t.invariantViolations,failures:t.expectationFailures,
      reappearance:family("reappearance"),delayed_movement:family("delayed_movement"),late_appearance:family("late_appearance")};
  }
  result[scope]=byMode;
}
console.log(JSON.stringify(result,null,2));
