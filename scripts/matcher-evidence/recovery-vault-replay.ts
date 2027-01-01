/** OFFLINE read-only research. Never emit raw rows, ids, times, routes,
 * pseudonyms, case ids, locations or detailed exceptions. Only counts. */
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import { createHash } from "node:crypto";
import { generatePassiveCases } from "../../services/api/src/passiveShadow.ts";
import { COUNTERFACTUALS, counterfactualContext, evaluateCounterfactual, type CounterfactualEvaluation, type CounterfactualEvaluateOptions } from "../../services/api/src/passiveCounterfactual.ts";
import { installNetworkGuard, loadVerifiedCollection, rawTree } from "../passive-shadow/rawCollection.ts";
import { matcherSourceDigest } from "./sourceDigest.ts";
import { recoveryCandidate,recoveryMissingCandidate,recoveryLagCandidate,RECOVERY_CANDIDATE_POLICY,RECOVERY_MISSING_POLICY,RECOVERY_LAG_POLICY } from "./recovery-candidate.ts";

const guard=installNetworkGuard("recovery-vault-replay");
const root=path.resolve(import.meta.dirname,"../..");
const sourceDigest=matcherSourceDigest(root).sha256;
const plan=JSON.parse(readFileSync(process.argv[2]!,"utf8")) as {pin:string;shard:number;units:Array<{ordinal:number;part:number;parts:number;directory:string}>};
const scope=process.argv[3];
assert.ok(scope==="focused"||scope==="full");
const selected=COUNTERFACTUALS.filter(v=>scope==="full" || ["reappearance","delayed_movement","session_start_waiting","session_start_on_board"].includes(v.family));
assert.equal(selected.length,scope==="full"?56:6);
const policies:Record<string,CounterfactualEvaluateOptions>={
  stock:{},
  missing:{matcher:recoveryMissingCandidate,matcherPolicy:RECOVERY_MISSING_POLICY},
  ...(scope==="focused"?{lag:{matcher:recoveryLagCandidate,matcherPolicy:RECOVERY_LAG_POLICY},combined:{matcher:recoveryCandidate,matcherPolicy:RECOVERY_CANDIDATE_POLICY}}:{})
};
type Counts=Record<string,number>;
const families:Record<string,Record<string,Counts>>={},variants:typeof families={};
const transitions:Record<string,Record<string,Counts>>={};
const diagnostics:Record<string,Counts>={};
const counts={bases:0,withSnapshots:0,zeroCaseWithSnapshots:0};
const caseDigest=createHash("sha256"); // private deterministic case-level digest; output only aggregate hash
function inc(map:Counts,key:string,n=1){map[key]=(map[key]??0)+n;}
function accumulate(map:typeof families,key:string,policy:string,e:CounterfactualEvaluation){
  const row=(map[key]??={})[policy]??={};
  inc(row,"applicable");inc(row,"qualified",Number(e.groundTruth.status==="QUALIFIED"));
  inc(row,"correct",Number(e.outcome==="correct"));inc(row,"wrong",Number(e.outcome==="wrong"));
  inc(row,"abstain",Number(e.outcome==="abstain"));inc(row,"indeterminate",Number(e.groundTruth.status!=="QUALIFIED"));
  inc(row,"otherQualified",Number(e.groundTruth.status==="QUALIFIED"&&!["correct","wrong","abstain"].includes(e.outcome??"")));
  inc(row,"invariants",Number(e.directedInvariantViolated||!!e.matcherInvariantError));
  inc(row,"nonFresh",e.result?.selectionsWhileNotFresh??0);
  inc(row,"expectationFailures",Number(e.expectationFailures.length>0));
  inc(row,"truthShiftMismatch",Number(e.groundTruthShiftMismatch));
}
for(const unit of plan.units){
  const rawBefore=await rawTree(unit.directory);
  const {streams}=await loadVerifiedCollection(unit.directory);
  assert.ok(streams.every(s=>s.sourceClass==="LIVE_PASSIVE"));
  const hasSnapshots=streams.some(s=>s.snapshots.length>0);
  const generated=generatePassiveCases(streams);
  if(unit.part===0){counts.withSnapshots+=Number(hasSnapshots);counts.zeroCaseWithSnapshots+=Number(hasSnapshots&&!generated.cases.length);}
  const snapshots=new Map(streams.map(s=>[s.streamId,[...s.snapshots].sort((a,b)=>Date.parse(a.capturedAt)-Date.parse(b.capturedAt))]));
  for(const [index,base] of generated.cases.entries()){
    if(index%unit.parts!==unit.part)continue;
    counts.bases++;
    const ctx=counterfactualContext(base,generated.vault.reveal(base.meta.caseId),snapshots.get(base.meta.streamId)??[]);
    for(const variant of selected){
      if(!variant.scenarios.includes(base.meta.scenario))continue;
      const application=variant.apply(base,ctx);if(!application)continue;
      let stock:CounterfactualEvaluation|undefined;
      for(const [name,opts] of Object.entries(policies)){
        const e=evaluateCounterfactual(base,ctx,variant,application,opts);
        if(name==="stock")stock=e;
        else{
          assert.ok(stock);
          assert.deepEqual(e.groundTruth,stock.groundTruth);assert.equal(e.groundTruthShiftMismatch,stock.groundTruthShiftMismatch);
          const row=(transitions[variant.family]??={})[name]??={};
          inc(row,(stock.outcome??"indeterminate")+" -> "+(e.outcome??"indeterminate"));
        }
        accumulate(families,variant.family,name,e);accumulate(variants,variant.id,name,e);
        caseDigest.update(JSON.stringify([unit.ordinal,index,variant.id,name,e.outcome,e.committedVehicleId,e.commitAt,e.groundTruth,e.expectationFailures,e.directedInvariantViolated,e.result?.selectionsWhileNotFresh??0])+"\n");
      }
      // Classification only of the stock wrong results in the two new families.
      if(stock?.outcome==="wrong" && stock.groundTruth.status==="QUALIFIED" && ["reappearance","delayed_movement"].includes(variant.family)){
        const row=diagnostics[variant.id]??={};
        inc(row,"wrong");
        const commit=Date.parse(stock.commitAt!);
        const truthId=stock.groundTruth.truth.vehicleId;
        const before=application.input.snapshots.filter(s=>Date.parse(s.capturedAt)<=commit);
        const truthSeen=before.some(s=>s.vehicles.some(v=>v.vehicleId===truthId));
        inc(row,truthSeen?"truthSeenAtOrBeforeCommit":"truthUnseenAtCommit");
        inc(row,truthId===ctx.truth.vehicleId?"truthIdentityUnchanged":"truthIdentityChanged");
        if(variant.family==="reappearance"){
          const start=ctx.boardingAt-(variant.id.endsWith("60s")?120000:200000);
          const end=ctx.boardingAt-(variant.id.endsWith("60s")?60000:100000);
          inc(row,commit<start?"commitBeforeHole":commit<end?"commitDuringHole":"commitAfterHole");
          inc(row,application.input.snapshots.some(s=>Date.parse(s.capturedAt)<start&&s.vehicles.some(v=>v.vehicleId===truthId))?"truthSeenBeforeHole":"truthNotSeenBeforeHole");
        }
      }
    }
  }
  assert.equal((await rawTree(unit.directory)).sha256,rawBefore.sha256);
}
assert.equal(guard.attempts,0);
assert.equal(matcherSourceDigest(root).sha256,sourceDigest);
console.log(JSON.stringify({scope,pin:plan.pin,shard:plan.shard,sourceDigest,networkAttempts:guard.attempts,
  // Commit hash of private case-level results proves repeats match without releasing data.
  caseDigest:caseDigest.digest("hex"),units:plan.units.map(({ordinal,part,parts})=>({ordinal,part,parts})),counts,families,variants,transitions,diagnostics},null,2));
