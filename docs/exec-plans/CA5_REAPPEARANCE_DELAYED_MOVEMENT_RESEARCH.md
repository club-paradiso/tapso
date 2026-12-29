# CA-5 recovery research — reappearance and delayed movement
2026-12-29 KST · SYNTHETIC_OR_PERTURBED · **not release evidence**

## Goal and non-goals
Investigate the two reappearance and six delayed-movement failures reported by
PR #293 independently of the 174 late-appearance failures. Do not change the
shipping matcher, approach window, cadence policy, evaluation truth, F20–F24,
gate, readiness configuration, automatic selection, rider confirmation, or
hybrid tracking. Do not merge or deploy this experiment.

VERIFIED repository main: `802a6b569a0badd05888c608b9b8938ac181253f`.
The documented private replay used implementation `8f1ce8f`. PR #293 changed
documentation only. Its 74 archives, 148,588 base cases and 6,481,715
applicable counterfactuals (5,315,180 qualified) gave 182 wrong first commits,
including reappearance 2/144,299 qualified and delayed movement 6/254,492.
CA-5 FAILED; READY_FOR_SHADOW; zero independent boardings in that evidence.
The draft vault release metadata was accessible (148 assets); its binary
archives were not materialized in this environment. No private input or
private error trace was read. All new cases and numbers below are invented,
not the eight private errors or estimates of real passenger risk.

## Mechanisms (source inspection, not a diagnosis of all eight)
- `truthHole` in `passiveCounterfactual.ts` deletes the truth vehicle in
  [boarding−120s, boarding−60s) or [boarding−200s, boarding−100s).
  The transform requires its start to be inside the session, but does not
  require an earlier in-session sighting. It can overlap a session's first
  poll; some "reappearances" may functionally be never-observed vehicles.
  Keep the family labels and denominators unchanged; tag the actual
  stock failing traces by observed-before-hole and commit phase in a
  private analysis. The legitimate previously observed variant can also
  fail: `rememberedPosition` assumes one stop plus floor(seconds/15)
  unseen progress. This is not a physical upper bound. A fast rival can
  close from outside that range and pass the stock first commit.
- `shiftedTruthContent` substitutes earlier provider content at 20s/40s
  lag while retaining each row's receipt. `classifyTagoCadenceFreshness`
  measures receipt continuity and change, not observation age; with no
  provider time, a delayed stream can be "fresh." A stationary prefix,
  delayed first appearance, or narrowing gap can therefore cause a
  wrong first commit. Ground truth is deliberately ANY here: a delay can
  change the modelled first arrival. Preserve `rederiveGroundTruth` and
  score against it, not against the base identity. The model is NOT
  an independent physical rider truth. No change to evaluator.
- `replayMatching` threads passage memory and scores the FIRST commit
  irreversibly. Later withdrawal (F20) does not erase the earlier error.

## Candidate patch and decisions
Offline callback only, `scripts/matcher-evidence/recovery-candidate.ts`.
Stock matchVehicleWithSourceFreshness runs first. No new selection or
ranking; candidates can only veto the stock result on straight, verified
waiting approaches with receipt-only evidence; do not introduce new vetoes
on-board or on loops. A new reason persists using existing passage.withheld
for ambiguous missing/closing evidence; stock withheld/contest reasons
take precedence. Transient uncertain rival cadence does not permanently
latch by itself. Three explicit experimental policy labels:
- missing-only: if stock would commit to a receipt-timed vehicle while a
  previously placed approaching rival is absent, latch abstention.
  It treats the inferred unseen reach as insufficient proof of ordering.
- lag-only: latch a closing observed gap between two distinct approaches
  using prior and current offsets; transient veto if an approaching rival
  lacks fresh cadence at a proposed commit. This is a pessimistic signal,
  not a measured lag detector; ordinary stop discretization can fire it.
- combined: both. No production import and no custom gate eligibility.
  A never-observed rival is unidentifiable from an otherwise identical
  prefix. Explicit residual tests prove that this policy does NOT solve it.

## Reproducible minimal cases
All are synthetic 10s receipts, linear 20-stop routes, 2 buses, same stock
generator and evaluator. Tests assert qualified truth, wrong stock first
commit, candidate abstention, no expectation failure/non-fresh selection,
and unchanged re-derived truth. First commits relative to session start:
| Transform | S | Stock first commit | Stock unmodified control | Isolated guard |
|---|---:|---:|---|---|
| reappearance_60s | 12 | 60s | abstain | abstain |
| reappearance_100s | 12 | 60s | abstain | abstain |
| delayed_movement_20s | 10 | 30s | abstain | abstain |
| delayed_movement_40s | 12 | 90s | abstain | abstain |
| delayed_movement_40s (truth changes) | 11 | 60s | correct | abstain |

The 100s fixture gives the fast bus an invented 80s dwell near S-1.
Both reappearance fixtures prove the true bus was seen before the commit,
absent at it, and later visible with the same identity before S. The two
additional negative controls (reappearance_60s S=10, delayed_movement_40s
S=9) have no true bus sighting at or before the wrong commit and remain wrong.
These are not replicas of the private cases.

## Validation and coverage, 2026-12-29
Run from a checkout of the documented main with this patch applied:
```sh
node --experimental-strip-types --test services/api/test/recoveryCandidate.test.ts
node --experimental-strip-types --test services/api/test/matching.test.ts services/api/test/matcherProperties.test.ts services/api/test/vehicleChoice.test.ts services/api/test/passiveCounterfactual.test.ts services/api/test/recoveryCandidate.test.ts
node --experimental-strip-types scripts/matcher-evidence/compare-recovery-candidate.ts
node --experimental-strip-types scripts/matcher-evidence/compare-recovery-ablations.ts
```

Local Node v24.24.0: 206/206 relevant tests passed (including 9 new),
source import-graph check passed after all repository API source files were
retrieved. The entire project CI, Swift, API integration and compile-time
TypeScript checks were not run in this partial source checkout. No live
provider call, no rider session or deployment. The standalone candidate
test rerun after adding the isolated guard assertions also passed.

Comparison of all 56 transforms across 33 exercised families on a
deterministically selected set of 87 synthetic bases from 1,371 generated
(69 waiting/18 on-board). 3,462 applicable, 2,985 qualified, 477 indeterminate
identical across policies. This is a targeted partial comparison, not a
random sample or a CA-5 evidence run.
| Policy | Correct | Wrong | Explicit abstain | Correct / qualified |
|---|---:|---:|---:|---:|
| Stock | 1347 | 32 | 1579 | 45.13% |
| Missing-only | 1347 | 30 | 1581 | 45.13% |
| Lag-only | 1235 | 26 | 1693 | 41.37% |
| Combined | 1235 | 24 | 1695 | 41.37% |

Combined: correct→abstain 108, correct→provider_failure 4,
wrong→abstain 8, correct→wrong 0. Other qualified outcomes 27→31,
not counted as explicit abstention. Commit coverage 46.20%→42.18%.
Median seconds to correct first commit 146.386→120, but different surviving
correct-case sets mean this does NOT establish a latency improvement.
No directed invariant errors or truth-shift mismatches. Non-fresh
selections zero for the qualified evaluation results in stock/combined.

| Family | Qualified | Stock C/W | Missing-only C/W | Lag-only C/W | Combined C/W |
|---|---:|---:|---:|---:|---:|
| reappearance | 73 | 34/4 | 34/2 | 30/4 | 30/2 |
| delayed_movement | 137 | 94/9 | 94/9 | 74/3 | 74/3 |
| late_appearance | 171 | 66/19 | 66/19 | 62/19 | 62/19 |

All 1,371 **unmodified synthetic** bases (identity WAIT/ON_BOARD transforms)
also compared. These deliberately include overtaking paths; do not confuse
stock 7 wrong here with the documented 0 wrong on original private feeds.
| Stock | Missing-only | Lag-only | Combined |
|---|---|---|---|
| 806 correct, 7 wrong, 558 abstain | 806 / 7 / 558 | 702 / 1 / 668 | 702 / 1 / 668 |
Stock/missing correct coverage 58.79%, lag/combined 51.20% (−7.59 pp).
The lag candidate is not suitable for promotion. Missing-only is a
promising narrow experiment, not ready for production or a proven
resolution of the two private failures.

F20: no change to serving withdrawal or confirmation; stock first-commit
scoring unchanged. F21/F22/F24: existing contestedApproach untouched; tests
check no promotion, identical rankings, inherited reasons and preservation
over repeated polls; F22 original pre-eligibility rule unchanged.
F23: stock negative control still shows wrong shadow choice; rider raw list,
manual confirmation and continuity remain protected. Existing stock
regressions run green, but the experimental callback is not a substitute
for a full integration/property rerun if ever considered for serving.

## Next action — authorized private checkout only
1. Materialize exactly the checksummed 74-archive snapshot from the private
   draft vault; keep raw files/private traces under an owner-only directory
   outside Git. Verify source digest, raw hashes and accounting, including
   empty windows. Do not fetch new live observations as a replacement.
2. For every collection, run the stock role-only tracer on
   reappearance_60s, reappearance_100s, delayed_movement_20s,
   delayed_movement_40s with `--limit=20 --window-s=7200`. Reconcile
   totals to 2 and 6; annotate whether the eventual truth was previously
   seen, commit before/during/after the gap, last sighting/offset,
   projected reach, cadence, whether first-arrival truth changed, plus
   contestedApproach. Do not publish raw ids, timestamps or traces.
   Example:
   ```sh
   umask 077
   for id in reappearance_60s reappearance_100s delayed_movement_20s delayed_movement_40s; do
     node --experimental-strip-types scripts/matcher-evidence/trace-counterfactual.ts "$window" --counterfactual="$id" --limit=20 --window-s=7200 > "$PRIVATE_OUT/$id.json"
   done
   ```
3. In that same verified offline checkout compare per-collection
   `runCounterfactuals(streams)` against
   `runCounterfactuals(streams, {matcher: recoveryMissingCandidate,
   matcherPolicy: RECOVERY_MISSING_POLICY})` and the lag/combined
   callbacks (named policy required; do not give these a production label).
   Reuse checksum and network guards in the existing replay driver.
   Pool outcome counts only; do not export raw evaluations, case ids or
   traces. Paired all-family and original-feed coverage, correct→wrong,
   nonfresh and invariant deltas are mandatory; recheck private source
   hashes and two independent deterministic repetitions. Keep provider
   failures separate. Candidate reports are intentionally rejected by
   counterfactualGateEvidence. Do not populate or lower CA-5 on a partial
   replay. No confirmation-window change until all failures are understood.
4. If actual cases share no observable prefix distinction, collect independent
   physical boarding evidence or retain manual confirmation. No algorithm
   can derive a provider observation timestamp or passenger boarding from
   receipt-only position data alone. Keep CA-5 FAIL and READY_FOR_SHADOW.

Milestones: repository source retrieval ✓; actual stock evaluator synthetic
reproductions ✓; offline candidate/ablation ✓; relevant tests ✓;
authorized private replay and production readiness **BLOCKED/NOT DONE**.
