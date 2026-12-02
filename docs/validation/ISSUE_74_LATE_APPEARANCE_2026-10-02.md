# Issue #74: `late_appearance_s_minus_2` on real bases, measured (2026-10-02)

Status: **not fixed, by decision.** Readiness stays `READY_FOR_SHADOW`; CA-5 stays FAIL.
The counterfactual family is unchanged and was not narrowed.

Every result here is `SYNTHETIC_OR_PERTURBED` (`COUNTERFACTUAL_OF_LIVE_PASSIVE`): the
counterfactual suite applied to retained raw passive collections, offline. Nothing is a
live observation or an independent ride. Vehicle identities appear nowhere below.

## Inputs

- The five raw collections in the private vault release (`passive-evidence-vault`),
  each verified against its `.sha256` before use; one (`pv3-20260930T155501Z`) has no
  applicable case.
- Matcher at this branch's head: `directed-route-progress-v1`. The counterfactual
  catalogue `COUNTERFACTUALS` is unchanged.
- Tools: `scripts/matcher-evidence/trace-counterfactual.ts` for the role-only traces, and
  `runCounterfactuals` with a replacement matcher for the candidate rules. The script is
  a scratch harness, not committed, about 30 lines. The replacement is labelled with its
  own policy name, so `matchReplay` refuses a mislabelled run.

## The 23 failures, confirmed

| Collection | `late_appearance_s_minus_2` applicable | failing |
|---|---:|---:|
| `pv3-20260925T052712Z` (evidence of record) | 4 699 | 0 |
| `pv3-20260930T071906Z` | 3 344 | **23** |
| `pv3-20261001T021451Z` | 2 361 | 0 |
| `pv3-20261002T110609Z` | 2 709 | 0 |

The full suite over all four bases fails on nothing else: 23 expectation failures and 23
wrong commits in 772 000 applicable evaluations, all in this family. That answers the
issue's first open question.

The role-only traces show one shape:

- All 23 are on one route variant (`JEB405328101`), at four boarding events (stop
  sequences 31, 51, 54 and 55). The repeated cases are the same event under different
  session start times.
- **Every wrong commit is at offset −4**, the far edge of the approach window. The
  hidden first-arriving bus is between the committed bus and the stop: it is at −3 or −2
  until it first reports at −2.
- The committed bus had been in sight for 4 to 28 polls, so a minimum observation
  duration does not separate these cases.
- The hidden bus arrives 194 to 415 s after the commit.

## Candidate rules, measured

Correct commits across all families and bases are the coverage measure. Wrong commits
and expectation failures are the safety measure.

| Rule | Wrong commits (all bases) | Late-appearance failures | Correct commits | Change |
|---|---:|---:|---:|---:|
| Production (`approachWindowStops` 4) | 23 | 23 | 229 035 | — |
| Never select at the window's far edge (−4) | 0 | 0 | 198 395 | **−13.4 %** |
| Approach window of 3 stops | 0 | 0 | identical to the row above on the three bases run | |

Per base, the far-edge rule loses 13.5 %, 12.5 %, 15.3 % and 12.9 % of correct commits.
It adds no wrong commit, no expectation failure and no invariant violation in any family.

The loss is spread over families in which the true bus is plainly visible, for example
`true_bus_approaching`, `follower_behind_k3`, `decoys_absent` and `reappearance_60s`.
So it is lost coverage, not lost risk.

## Why neither rule ships

1. **It is fitted to the family's parameter.**
   - The family hides the leader until it reports two stops out. A commit at −4 leaves
     an unobserved gap of three stops, and the leader can hide in it. A commit at −3
     leaves two stops, and under this family the leader would already be visible there.
   - A leader hidden until one stop out (`s_minus_1`) defeats the 3-stop rule in the
     same way. The problem is partially observable, as the issue states: no rule that
     reads the feed can see a bus the feed does not report.
   - Adopting the rule would turn CA-5 green by matching one parameter. It would not
     remove the hazard.
2. **The cost is real and the gain is nil today.**
   - Thirteen percent of correct commits are lost on clean cases.
   - Readiness would still not rise: CA-6 and CA-7 fail on sample volume
     (`MATCHER_SAFETY_EVIDENCE_V4.md`).
3. **The hazard does not reach a rider at the current readiness.**
   - At `READY_FOR_SHADOW` the matcher's pick reaches no rider (issue #80, enforced in
     code since 2026-10-02).
   - The rider identifies the bus from raw positions and confirms by tap.
   - Automatic matching stays refused below `READY_FOR_BOUNDED_AUTOMATION`, and the
     boarding watch (F20) withdraws an automatic selection once the hidden bus is seen
     at the stop.

## What would change this decision

- Before any delayed-commitment rule is adopted, add `late_appearance_s_minus_1` and
  `late_appearance_s_minus_3` beside the existing family. A rule can then be judged on
  families it was not tuned on. This adds to the catalogue and removes nothing. It is a
  release-gate change for a reviewed PR.
  - **Done 2026-10-12** (branch `feat/boarding-position-release-validation`): both are in
    the catalogue beside s-2, whose id is unchanged. On the synthetic bases all three apply
    with 0 wrong commits (`SIMULATED`, `MATCHER_SAFETY_EVIDENCE_V4.md` §5). Their real-base
    result is `MISSING` until the next gate-evidence run, and the source digest changed, so
    CA-5 reads `MISSING` until then. The s-2 FAIL recorded above still stands.
- Field evidence of how often a Jeju bus is absent from TAGO while within four stops of
  a stop would turn the hidden-leader hazard from `SIMULATED` into a measured rate.
  Today it is `MISSING`.

## 2026-12-02: the bracketing families on real bases, and the feed's real absence rate

Status unchanged: **not fixed.** No matcher rule ships, the catalogue and the gate are untouched,
CA-5 stays FAIL in fact (its committed evidence still reads `MISSING`: see the last paragraph).

Everything here was measured locally with a scratch harness (about 40 lines, not committed):
`runCounterfactuals` over verified raw collections, with `matchVehicleWithPolicy` as a replacement
matcher labelled with its own policy name. Results are `SYNTHETIC_OR_PERTURBED`
(`COUNTERFACTUAL_OF_LIVE_PASSIVE`). This is **not gate evidence**: only the `matcher-evidence`
workflow produces that.

### s-1 and s-3 on real bases (was `MISSING`)

The three late-appearance families alone, on the four collections of the original measurement
(each verified against its `.sha256`), under the production matcher (`approachWindowStops` 4):

| Collection | s-1 wrong / applicable | s-2 | s-3 |
|---|---:|---:|---:|
| `pv3-20260925T052712Z` (evidence of record) | 0 / 5 249 | 0 / 4 699 | 0 / 4 169 |
| `pv3-20260930T071906Z` | **49** / 3 801 | **23** / 3 344 | **2** / 2 923 |
| `pv3-20261001T021451Z` | 0 / 2 649 | 0 / 2 361 | 0 / 2 085 |
| `pv3-20261002T110609Z` | 0 / 3 108 | 0 / 2 709 | 0 / 2 324 |

The 23 of s-2 reproduce exactly. The family the old rule was not tuned on is worse: a leader hidden
until one stop out gives 49 wrong commits on the same base, and s-3 gives 2. Every wrong commit is
again in the one collection.

### Approach windows 4, 3, 2 and 1, whole catalogue

The full catalogue (every family) on the three collections where it was run to the end
(`pv3-20260930T071906Z`, `pv3-20261001T021451Z`, `pv3-20261002T110609Z`; 516 637 applicable
evaluations per rule; the evidence of record was run on the late-appearance families only, for
time). No rule produced an invariant violation.

| `approachWindowStops` | Wrong commits | s-1 | s-2 | s-3 | Correct commits | Change |
|---:|---:|---:|---:|---:|---:|---:|
| 4 (production) | 74 | 49 | 23 | 2 | 150 781 | — |
| 3 | 24 | 24 | 0 | 0 | 131 252 | −13.0 % |
| 2 | 0 | 0 | 0 | 0 | 103 713 | −31.2 % |
| 1 | 0 | 0 | 0 | 0 | 65 561 | −56.5 % |

Wrong commits are all in the late-appearance family, for every rule.

### What the numbers settle

1. **The 3-stop rule was fitted, and now that is measured, not argued.** It clears s-2 and s-3 and
   leaves 24 wrong commits on s-1.
2. **A 2-stop window clears all three families at a third of the coverage.** It would turn CA-5
   green on today's catalogue. It is still a window: a leader hidden until it reports *at* the stop
   (an `s_minus_0` the catalogue does not have) is one stop inside it, by the same argument as
   before. Shipping it would again match the catalogue's parameters and not remove the hazard, at
   more than twice the cost of the rule already rejected.
3. **No rule that reads one feed can see a bus the feed does not list.** What a session can do is
   already done: the boarding watch (F20) withdraws a selection once the hidden bus is seen at the
   stop, and below `READY_FOR_BOUNDED_AUTOMATION` the rider's tap, not the matcher, commits.

### The field rate the issue asked for

`docs/validation/FEED_ABSENCE_2026-12-02.md`, `OBSERVED` over all 50 retained windows with streams:
a tracked bus is absent from 1.5 % of direct-TAGO snapshots; 97.6 % of direct absences last exactly
one snapshot and none lasted 60 s; 5.8 % of entries into a stop's one-stop approach follow an
absence. The family hides a leader for 194 to 415 s. So the hazard exists in kind (a bus does enter
an approach unseen for a snapshot) and the recorded failures are far harsher than anything observed.
That narrows what a rider would meet; it does not narrow the gate, which tests the worst case on
purpose.

### What would change the decision now

- A product decision on what CA-5 must hold against. As written (zero wrong commits on every
  late-appearance family, including any added later), no approach window satisfies it without
  being fitted. Options the owner could weigh, none taken here: a criterion that reads the hazard
  through the boarding watch's withdrawal (wrong *and not withdrawn before the rider's stop*), or
  a rate bound justified by an observed absence distribution. Either is a gate change for a
  reviewed PR, not a matcher fix.
- The committed gate evidence. The `gate-evidence` job cannot finish (about 14 hours against a
  350-minute limit, `MATCHER_EVIDENCE_OPERATIONS.md`), so CA-5 has read `MISSING` since the
  catalogue grew on 2026-10-12. The figures above are what that job would show for these four
  collections; they do not replace it.

