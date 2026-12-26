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
