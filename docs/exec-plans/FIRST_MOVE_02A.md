# ExecPlan: FIRST MOVE — Directive 02-A

## Outcome and constraints

Restore safe diagnostics, reviewable refreshes and reproducible evidence. Preserve manual vehicle confirmation, matcher thresholds and APNs activation boundaries. Verification uses synthetic inputs, checked-in fixtures and bounded public production reads. Linux has no Xcode or iPhone.

## Verified baseline

The clean checkout and remote main were at `ed8f64a36714d1b7999dc2f9d6d24c1ef1880595`. Production health reported that build, Redis sessions in the production namespace, shadow matching and disabled APNs. The legacy refresh branches are preserved for comparison.

## Acceptance matrix

| Package | Findings | Baseline and cause | Status | Changes and regression tests | Local | CI | Production | PR/merge | External dependency or residual risk |
|---|---|---|---|---|---|---|---|---|---|
| 02A-01 | F-03 | Generic logging includes the bearer URL and unexpected error text | VERIFIED_LOCAL | Router, event serialization and API test | API 1,060/1,060 | PR checks | Baseline only | [#215](https://github.com/club-paradiso/tapso/pull/215) | Vercel ingress URL and historical logs |
| 02A-02 | B-01, F-02, F-07 | GitHub denied draft creation after branch publication | VERIFIED_LOCAL | Validated snapshot workflow and mock publication suite | 6/6 publication scenarios | PR checks | Baseline only | [#217](https://github.com/club-paradiso/tapso/pull/217) | Choose PR identity and review a fresh snapshot |
| 02A-03 | B-01, F-02, F-07 | Same denial; legacy candidate conflicts with old source expectations | VERIFIED_LOCAL | Timetable validation and published proposal contract | Parser 29 pass, 1 skipped | PR checks | Baseline only | [#217](https://github.com/club-paradiso/tapso/pull/217) | BIS data and owner review |
| 02A-04 | B-02, F-01 | Stdout contamination and separate process exit 126 | VERIFIED_LOCAL | Result contract, workflow, validator and tests | API 1,062/1,062; synthetic collect/replay | PR checks | Real window and vault replay pending | [#216](https://github.com/club-paradiso/tapso/pull/216) | Evidence-of-record vault access and scheduled collection |
| 02A-05 | F-05 | TAGO timeouts are classified; deployment polling exceeded its stated worst-case budget | VERIFIED_LOCAL | Post-deploy deadline and outcome summary | Bash and YAML syntax | PR checks | 5 public reads on the baseline | Operational configuration PR | Upstream TAGO and deployed workflow |
| 02A-06 | LA-08 | APNs disabled; example config drift | VERIFIED_LOCAL | API configuration example and owner runbook | Push suite 23/23 | PR checks | Disabled | Operational configuration PR | Apple and device verification in 02-C |
| 02A-07 | F-09, B-17 | Stale production and Redis prose | VERIFIED_LOCAL | Current state and configuration docs | Read-only runtime concordance | PR checks | Redis enabled | Operational configuration PR | Integration |

## Reproduction and next action

Use `npm ci --prefix services/api --omit=optional` and `npm --prefix services/api test`, `bash scripts/refresh/test-propose.sh` and `node --experimental-strip-types scripts/release-gates/jeju-v1.ts --check`. Confirm PR checks and review before merge. Run the post-merge workflows over independently reviewed snapshots, then compare API health data and evidence status with the corresponding commit. Platform log retention, historical evidence access and signed device push are separate verification dependencies.
