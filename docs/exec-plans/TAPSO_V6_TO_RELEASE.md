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
