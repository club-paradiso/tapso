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
