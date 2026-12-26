# TAPSO V6 recovery and release

## Outcome and constraints

An explicit choice of stop and bus, trustworthy alighting guidance and an evidence-based release decision. Preserve web first, the manual path, server shadow mode, hybrid off, and the existing gates. No continuous passenger tracking. No public release or paid enrollment here.

## Recovery checkpoint, 2026-12-26 UTC

Last verified main c349cbf824e41cbe3ab08f62b0b94db54e0a6060 (#259). Active recovery/v6-bundle-5, phase 1. Open draft #255 was based on a6ec653 (#254), not main. Of 121 remote branch tips outside main ancestry (including squash-merged work), only #255 had an open PR. #74 is open. Preserve existing evidence and branches.

- VERIFIED history. #250–252 and #257 delivered V6 1–4. #256 bounds 1100/1100-1. #259 delivers the first half of 5. Only HomeLayoutTests.swift overlapped the 26-file patch between the old base and current main. Kept #259's MainActor isolation. Replayed 8512c0c as b83911d with original author. See TAPSO_V6_CLARITY.md for the file and test matrix.
- [Historical failure](https://github.com/club-paradiso/tapso/actions/runs/49536269892) vs [green baseline PR](https://github.com/club-paradiso/tapso/actions/runs/50807619128). Inherited SettingsView isolation fixed by #257 (only authorization enum crosses actor), outage expectation aligned to 위치 늦음 and APNs Korean spacing aligned with native in main. Matcher reported 1/1083 API failures without test name, consistent with the API milestone failure. #255 alone captured trimmed as searched, breaking the marketing source assertion. Reproduced locally. Now checks capture, cancellation, response identity and explicit stop selection.
- IMPLEMENTED A1 shared scaffold, C1 address groups, C3 native search, K1 import naming and permission handling. VERIFIED locally via AGENTS.md web tests (260), localization, project membership, colour, brand, 20 Python validator tests and native copy. Remaining A1/A2/C/D acceptance includes real taps, cancellation, no-fix and accessibility on devices. K2 screenshots and L5 review outstanding.
- OBSERVED production GET /app/ 200, API /health 200, build 3281ff3c3004, Redis enabled, CORS echoes https://tapso-nu.vercel.app. Catalog c9eacac26d848f6a (991 routes, 4338 stops), timetable 0035ddc1ca65e1d8 (Nov 5, 230 datasets). APNs disabled. Scheduled runs 51782938027 and 51749785583 FAILED. Do not infer collector health from API health.

## Remaining milestones and reproduction

1. Next action: inspect PR checks and logs, fix failures, merge only after green, verify deployment. Revert the squash via PR if search regresses. Run AGENTS.md and .github/workflows/ci.yml on every affected slice.
2. PARTIAL V6. Follow the ID matrix in TAPSO_V6_CLARITY.md for 5–10 and capture actual rendered screens before accepting design.
3. PARTIAL web/API. Verify synthetic rider E2E, refresh jobs, collector and production reads. Keep Safari limitations visible.
4. #74 UNKNOWN on current evidence. Reproduce F23 with preserved bases before changing matching.ts. No promotion from READY_FOR_SHADOW.
5. BLOCKED_DEVICE and BLOCKED_FIELD_TEST. Only an iPhone 15 setup report dated Dec 1. Reinstall before testing. Require FREE_TEAM_FIELD_TEST.md evidence including R-1/R-2 twice each on separate days.
6. BLOCKED_APPLE_ACCOUNT for APNs and TestFlight. Verify B-7/B-8 after free pilot and credential setup. Review release copy and privacy.
7. Run node --experimental-strip-types scripts/release-gates/jeju-v1.ts --check. VERIFIED 1/2/3/6 pass, 4/5 blocked, 7 pending. No field or production release sign-off.

## 2026-12-26 recovery checkpoint after #260

Last verified main fe5035c829565a1f4750a51f3fefa279e52b7410. Last merged PR [#260](https://github.com/club-paradiso/tapso/pull/260). Closed the superseded #255 draft after merge, preserved its branch. Current branch release/v1-readiness for phase 6 release materials. Phases 2–7 run independently while device and account evidence is unavailable. Follow the latest checkpoint below when resuming.

- VERIFIED [push](https://github.com/club-paradiso/tapso/actions/runs/51911763108) and [PR](https://github.com/club-paradiso/tapso/actions/runs/51911794341) including Swift core, XCTest, widget, Beta build, project membership, brand, language tables, colour, API, web, rider E2E and matcher. [Merge](https://github.com/club-paradiso/tapso/actions/runs/51914561931) history check passed. Merge commits preserve the original ancestry. To back out, revert the relevant merge relative to its first parent in a new PR, test, merge and verify the affected build.
- OBSERVED GET /app/ 200, /health 200, CORS echo for production, collector healthy with live provider, last ticker push_unavailable. Vercel and Railway status checks green. The production API reported 3281ff3c3004 for this app-only change. Read-only smoke 20 passed. [Scheduled post-deploy verification](https://github.com/club-paradiso/tapso/actions/runs/51915392645) succeeded. Keep tracking TAGO timeout and 429 rates. The two earlier scheduled failures were a preflight timeout and a confirmation 504.
- PARTIAL review. Inspected representative Korean, English, Chinese and Japanese renders in [bundle 5](https://github.com/club-paradiso/tapso/actions/runs/51911634028) and [bundle 6](https://github.com/club-paradiso/tapso/actions/runs/51912048429). The first run's iOS job succeeded while its web job reproduced the old source assertion. The later #260 runs passed both. In 40b the explanations move under Info and large text stacks the count below the direction. A static route still appeared mint with no current bus. See #272. No actual in-hand tap count, human VoiceOver pass, native-language review or App Store screenshot acceptance.

| Scope | Branch, initial commit and review | Implementation and evidence to check |
|---|---|---|
| A1, A2, C1–4, D1–3, K1 | recovery/v6-bundle-5 b83911d, 6f08ed8 #260 | See TAPSO_V6_CLARITY.md §7. Compare actual steps against the historical 5-tap precise path under every permission and failure condition. |
| E1–6, N1 | design/v6-trips ec9d40a, cc823a1 #261 | BoardingFirstViews, TripSpeechTests. Direct heading, progressive notes, stale and fresh arrivals, VoiceOver distance parity. Inspect 40b and 40c. |
| A4, F1–5, G3 | design/v6-bus-check 74988e0 #262 | VehicleCheckView, SnapshotEvidenceTests, 20 permission combinations. Confirm manual choice and recovery with similar vehicles. |
| G1, G2, G4–8 | design/v6-ride a30f338 #263 | RideView, RidePresentationTests, colour marker negative control. Recheck concurrent warnings, delayed bus and missed destination. |
| H1–3, J1–3 | design/v6-after-ride b8d92a5 #264 | RideEndView, ReturnScreenLayoutTests. Eight map availability combinations. Verify live app handoff and last bus. |
| I1–4, M6 | design/v6-live-activity 0cc0d26 #265 | LiveActivitySurfaces, LiveActivityHeightTests and SnapshotEvidenceTests. Lock Screen height and island speech. Island outlines in CI are mock outlines. |
| Web | fix/web-rider-accuracy a9b6445 #266 | Marketing components and islandStory. Remove retired trust badge and hidden-count ladder. 261 tests, build and typecheck on this branch. |
| Timetables | fix/december-bis e5cb9c1 #267 | Recovered 0f42551. 187 parsed, 29 conflicts, five without timetable. Python parser 31 passed, one skipped. API 1089 passed. Keep 1100/1100-1 bounds. |
| F23 | fix/matcher-f23 b4f9fe9 #268 | See docs/validation/F23_RECOVERY.md. 23 wrong S−2 commits reproduced on the failing shifted window. #74 OPEN. Keep server shadow and hybrid off. |
| Field | qa/device-validation ef2bf3b #269 | FREE_TEAM_FIELD_TEST.md, field.html, field_summary.py. Local-only worksheet, three analyzer tests. Separate user marks from automatic traces. |
| Remote delivery | release/testflight-readiness 1340515 #270 | TapsoAppModel token rotation, cancellation and retries. 35 backend tests on mocks. |
| Distribution | ci/release-build 2af1a9b #271 | Clean unsigned device Release contract. Signed archive and delivery require an Apple team. |
| M2, M4 | design/v6-control-colour 2ccaeba #272 | TapsoTokens, RouteBadge, primary actions and Share. Seven justified mint uses, ten validator tests. Recheck primary actions in dark appearance. |

### Operational constraints

- The Dec 21 catalog refresh d924137 has 988 variants. Gate 3 is pending for this catalog because no circulating night service was observed. Keep it separate from the Nov 8 production catalog. Probe only the missing family in service hours and regenerate the gate before promotion. Automated snapshot branches succeeded but workflow draft creation was denied in runs 50685130780 and 50688069221. Do not weaken the publication tests.
- Synthetic performance only. Five runs of scripts/performance/synthetic-ride-load.ts at 100 sessions, median cold read p95 9.32 ms. Out of 300 requests 198 coalesced and 100 shared, two upstream calls. Keep RideReadScheduler single flight with generation fencing and existing freshness intervals. No device CPU, power, background push, or long-ride claim.
- BLOCKED_DEVICE and BLOCKED_FIELD_TEST for current signatures, both phones and supervised B/R evidence. Reinstall fresh Beta and record device, OS, build and KST date. Check B-6 with keep-alive off and on. R-1 and R-2 each require passes on two distinct days. Do not send raw evidence automatically.
- BLOCKED_APPLE_ACCOUNT and BLOCKED_CREDENTIALS for push, B-7/B-8 and TestFlight. Review docs/beta/STORE_DRAFT.md, support.html and docs/PRIVACY.md. Confirm account, legal operator, published support and privacy links, current signatures, privacy disclosures, agency terms and authorized distribution before any submission.
- NOT_READY. Watch CI, review screenshots, resolve outstanding threads, verify main and rerun the gate. Monitor signals and incidents in docs/beta/BETA_OPERATIONS.md. The currently supported release remains the unlisted foreground web beta.
