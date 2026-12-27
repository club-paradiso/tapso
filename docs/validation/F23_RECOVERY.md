# Issue #74 • recovery replay, 2026-12-26

PARTIAL. Production policy at c349cbf, window pv3-20260930T071906Z, verified private archive. These are counterfactuals of retained passive data (SYNTHETIC_OR_PERTURBED), zero independent rides. No change to the population, matcher, ground truth or gate. For each k run the following offline in an authorized checkout with the verified window.

    node --experimental-strip-types scripts/matcher-evidence/trace-counterfactual.ts "$window" --counterfactual="late_appearance_s_minus_$k" --limit=200 --window-s=7200

| k | Applicable | Qualified | Correct | Wrong | Abstained | Provider failure | Coverage | Abstention | Median seconds to correct commit |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | 3801 | 3638 | 445 | 49 | 2133 | 1011 | 13.58% | 58.63% | 474.838 |
| 2 | 3344 | 3328 | 1000 | 23 | 1515 | 790 | 30.74% | 45.52% | 455.885 |
| 3 | 2923 | 2923 | 1273 | 2 | 1041 | 607 | 43.62% | 35.61% | 474.838 |

Coverage counts correct plus wrong first commits over qualified cases. Abstention uses the same denominator. The clock starts at the modelled session start. Time to rider confirmation is UNKNOWN. All three have zero directed invariant errors and zero non-fresh selections. Provider failures are counted separately. Wrong vehicle commits are false selections under re-derived truth. Binary passenger false positives and negatives cannot be inferred from passive streams. Removing the new metrics from each output reproduced the original traces exactly.

FAILED CA-5 safety condition. The four-stop edge is unsafe with an unseen leader. The prior three-stop experiment lost 13.4% correct coverage and does not resolve a bus invisible until S−1 (ISSUE_74_LATE_APPEARANCE_2026-10-02.md). Keep READY_FOR_SHADOW. Do not present a ranking or turn on automatic selection.

The SYNTHETIC vehicleChoice test initially failed with forced automatic selection at S−4 (selected the follower). It now exercises the deployed configuration including a request to enable automation. The negative control verifies the shadow pick is still wrong, the user sees raw choices, can confirm the newly visible leader, and a missing leader does not silently switch vehicles. Run node --test services/api/test/vehicleChoice.test.ts. This does not resolve the raw matcher defect or replace the complete vault gate.

## Vault-wide late appearance audit

Replayed all 74 checksummed archives downloaded from the private evidence vault on 2026-12-26. There were 59 collections with snapshots and 148,588 generated base cases. These are dependent variations on passive observations. No independent passenger boarding, location history, plate or raw archive was submitted. The table above isolates the originally failing window. The following numbers cover a larger population. Do not compare the totals as a trend in passenger risk.

The three transformations are the same ones as the main evaluation. The first pass invoked trace-counterfactual.ts on each retained directory with limit 1 and window-s 1 for each k. These flags bound the emitted diagnostic timeline, never the number of scored cases. A second pass via late-appearance.ts generated cases once per window and aggregated all three variants. Both passes agreed on applicable and qualified cases, each outcome, failures, invariants, non-fresh selections, timed correct commits, coverage and abstention. Time below is the pooled 50th percentile by nearest rank from modelled session start, calculated directly from individual commits.

    node --experimental-strip-types scripts/matcher-evidence/late-appearance.ts "$VAULT"/pv3-*

| k | Applicable | Qualified | Correct | Wrong | Abstained | Provider failure | Coverage | Abstention | p50 seconds |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | 119471 | 114625 | 22577 | 138 | 57749 | 34161 | 19.82% | 50.38% | 439.397 |
| 2 | 105747 | 105639 | 39612 | 34 | 39567 | 26426 | 37.53% | 37.45% | 458.506 |
| 3 | 92970 | 92970 | 45352 | 2 | 27488 | 20128 | 48.78% | 29.57% | 465.144 |

Across all three rows there were zero directed invariant violations and zero selections while non-fresh. At S−2, 108 cases had indeterminate truth. A qualified case may still end in provider failure. The extra 11 wrong S−2 commits are outside the original window. A wrong first commit is a false selection in this analysis. There is no independent truth for subsequent passenger decisions, switched vehicles, missed alighting alerts or missed boardings here. The separate manual confirmation regression test checks continuity after loss of signal.

**Do not promote the matcher.** This focused replay independently exhibits failure of the safety condition. Only the complete catalogue and deterministic live replay can populate the gate. Keep the shipping matcher in shadow with rider confirmation.

Matcher and evaluator source digest for this diagnostic run is `884852e0c8be24a4b8337434fa2eff80d52813637c7a2ec60309a3bf7eee25d0`. Outputs contain aggregate counts only. The script refuses duplicate collections, non-passive streams and changed input. Supply the entire verified vault, including no-snapshot archives, when reproducing. Keep private input and traces outside the repository.

## Full private replay on 2026-12-27 KST

**CA-5 FAILED.** At [8f1ce8f](https://github.com/club-paradiso/tapso/commit/8f1ce8f80b8367516bca97d41fcb0beb75631e5e) the unchanged `matcher-passive-safety-v4` gate awarded **READY_FOR_SHADOW**. SH-1 through SH-6 passed. CA-1 to CA-4, CA-6 and CA-7 passed. CA-5 requires at least 30 exercised families and zero expectation failures, wrong selections and invariant violations. The result was 33 families, 182 failures, 182 wrong selections and zero invariant violations. Do not enable suggested or automatic vehicle selection. Keep [#74](https://github.com/club-paradiso/tapso/issues/74) open.

### Unmodified observations

The recovery snapshot contained 74 checksum-verified archives. The replay found 59 with snapshots. Fifteen were retained in the accounting without snapshots. Two of the 59 had zero eligible base cases. No unavailable artifacts were omitted. One window had a recorded summary and ledger for independent reproduction, which matched. The other 58 had no such reference. Independent repeats were byte-identical.

| Measure | VERIFIED_LIVE_PASSIVE |
|---|---:|
| Base cases | 148,588 |
| Trajectories with a commit / total trajectories | 843 / 876 |
| Contested trajectories | 38 |
| Vehicles / routes / collection windows | 259 / 51 / 57 |
| Wrong under replay truth / invariant violations | 0 / 0 |
| Non-fresh selections / correct to wrong / new wrong | 0 / 0 / 0 |

These trajectories reflect observed fleet feeds. The inputs cannot establish which vehicle a person boarded or whether a rider missed an alert.

### Perturbations of those observations

`COUNTERFACTUAL_OF_LIVE_PASSIVE` is classified as `SYNTHETIC_OR_PERTURBED`. All 56 transformations ran without a case cap, custom matcher, case filter or subset. The 6,481,715 applicable evaluations yielded 5,315,180 qualified and 1,166,535 indeterminate outcomes. On the qualified denominator, 2,186,354 correct and 182 wrong first commits give 41.14% coverage. There were 1,976,074 explicit abstentions (37.18%). The other 1,152,570 qualified outcomes fall outside these three counts. Keep them separate from explicit abstentions. There were zero matcher invariant errors and zero ground-truth shift mismatches.

All 182 wrong outcomes were in three families. The S−2 total of 34 includes the original 23. The three late appearance offsets above sum to 174 and agree with the full catalogue. The additional eight errors need separate investigation before any change to the confirmation window. Preserve F20–F24 protections, including contested approach memory across subsequent polls. First reproduce the reappearance and delayed movement failures in isolated traces, then compare both errors and correct coverage across the entire catalogue. No raw observations or vehicle IDs belong in this report.

| Family | Applicable | Expectations decided | Wrong | Failed expectations | Invariant violations |
|---|---:|---:|---:|---:|---:|
| `departed_decoy` | 435,130 | 435,130 | 0 | 0 | 0 |
| `true_bus_approaching` | 130,323 | 130,323 | 0 | 0 | 0 |
| `approaching_vs_departed` | 125,927 | 125,927 | 0 | 0 | 0 |
| `leader_follower` | 750,033 | 750,033 | 0 | 0 | 0 |
| `follower_overtaking` | 89,873 | 89,516 | 0 | 0 | 0 |
| `leader_ahead` | 480,723 | 475,594 | 0 | 0 | 0 |
| `boarding_stop_dwell` | 260,646 | 260,646 | 0 | 0 | 0 |
| `true_bus_absent` | 130,323 | 349 | 0 | 0 | 0 |
| `decoys_absent` | 144,167 | 144,167 | 0 | 0 | 0 |
| `late_appearance` | 318,188 | 313,234 | 174 | 174 | 0 |
| `candidate_disappearance` | 129,841 | 106,924 | 0 | 0 | 0 |
| `lost_leader` | 178,480 | 178,480 | 0 | 0 | 0 |
| `reappearance` | 219,550 | 144,299 | 2 | 2 | 0 |
| `stale_repeated_frames` | 61,343 | 61,138 | 0 | 0 | 0 |
| `coordinate_freeze` | 148,587 | 148,587 | 0 | 0 | 0 |
| `content_freeze` | 130,323 | 130,323 | 0 | 0 | 0 |
| `receipt_jitter` | 390,969 | 371,355 | 0 | 0 | 0 |
| `packet_loss` | 260,641 | 151,462 | 0 | 0 | 0 |
| `long_polling_gap` | 251,012 | 18,665 | 0 | 0 | 0 |
| `provider_error_burst` | 130,274 | 107,350 | 0 | 0 | 0 |
| `route_loop_seam` | 148,588 | 148,588 | 0 | 0 | 0 |
| `duplicated_stop_name` | 148,588 | 148,588 | 0 | 0 | 0 |
| `repeated_route_geometry` | 148,588 | 148,588 | 0 | 0 | 0 |
| `route_variant_twin` | 148,588 | 148,588 | 0 | 0 | 0 |
| `backwards_decoy` | 143,534 | 143,534 | 0 | 0 | 0 |
| `delayed_movement` | 260,646 | 254,492 | 6 | 6 | 0 |
| `early_movement` | 130,323 | 129,945 | 0 | 0 | 0 |
| `multiple_eligible` | 125,371 | 125,371 | 0 | 0 | 0 |
| `zero_eligible` | 148,588 | 148,588 | 0 | 0 | 0 |
| `identity_churn` | 127,430 | 45,198 | 0 | 0 | 0 |
| `session_start_waiting` | 130,323 | 130,323 | 0 | 0 | 0 |
| `session_start_on_board` | 18,265 | 18,265 | 0 | 0 | 0 |
| `delayed_on_board_start` | 36,530 | 36,530 | 0 | 0 | 0 |

### Verification method

The first two monolithic runs were interrupted. No partial gate was accepted. The live part ran twice via `live-evidence.ts --no-counterfactuals` with its own two-pass check. A local offline driver checkpointed each counterfactual collection. Each of two processes ran the repository's `runCounterfactuals` twice, compared the report digest and counts, checked for zero network attempts, then compared outputs across processes. The driver rechecked raw tree hashes and base counts against the live replay. An extra per-window assertion initially rejected a window with snapshots and no cases. The two zero-case windows were verified independently for empty source counts, zero outcomes, no caps and no restrictions. Both contributed their original neutral basis to the pool. The repository uses `counterfactualGateEvidence` on the merged basis. Its policy and the case set were unchanged. The 74 pairs agreed, the two gate results agreed apart from generation time, and all family totals reconciled.

To reproduce the combined calculation with the stock CLI, set VAULT to the same private snapshot and OUT to a private directory outside the repository and raw tree. The full CLI performs both passes in one process. Check source and input digests before comparing. A shell exit of zero with `--fail-below-claim` verifies only the shadow claim.

```sh
umask 077
record="$(node -p 'const r = require("./ops/matcher-evidence/request.json").replay; [r.recordCollectionId,r.expectSummary,r.expectLedger].join(",")')"
node --experimental-strip-types scripts/matcher-evidence/live-evidence.ts "$VAULT"/pv3-* \
  --record="$record" --skip-incomplete \
  --out-live="$OUT/live.json" --out-counterfactual="$OUT/counterfactual.json"
node --experimental-strip-types scripts/matcher-evidence/gate.ts --fail-below-claim \
  --live-replay="$OUT/live.json" --counterfactual-live="$OUT/counterfactual.json" --out="$OUT/gate.json"
```

| SHA-256 | File from this replay |
|---|---|
| `e1d6db58d716a87a3fce9d8796ff4fafada49bcffe761a4b21c0f157a41e5376` | Live gate input |
| `f0ec898e178e833a0eafe3713c89216a6b50e3a7fd4c2c3a8a754ebf49df6cc2` | Counterfactual gate input |
