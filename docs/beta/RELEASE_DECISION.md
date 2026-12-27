# Release decision

**2026-12-27 • NOT_READY.** The supervised free-team pilot is the next decision. #146 and the V6 recovery are merged. The 2026-12-01 installation is historical. Reinstall and run the current Beta on the paired phones before advancing. Use [the offline checklist](field.html) alongside [the protocol](FREE_TEAM_FIELD_TEST.md). A worksheet entry alone cannot validate an alert.

There are three possible decisions:
- `READY_FOR_INTERNAL_FIELD_PILOT`: core flows code-verified, instrumentation ready, a supervised pilot with
  stated limits.
- `READY_FOR_TESTFLIGHT_BETA`: build, account, backend, privacy and physical-device conditions all passed.
- `NOT_READY`.

A percentage of finished tasks never decides it; one open P0 blocks.

## Open blockers

| ID | Blocker | Owner | Status |
|---|---|---|---|
| P0-1 | #145 would revert reliability fixes if merged | Claude (done in #146) + owner (close #145) | Done: #146 merged, #145 closed |
| P0-2 | No APNs: with TAPSO closed and no keep-alive, the Lock Screen goes stale after 120 s and no get-off alert arrives | Owner (paid team, .p8) | BLOCKED |
| P0-3 | No paid Apple Developer team, so no TestFlight | Owner | BLOCKED |
| P0-4 | No physical ride evidence (gates 4, 5) | Owner (hardware, rides) | NOT_TESTED |
| P0-5 | A waiting rider saw the bus-to-destination count | Claude | Fixed in #146 (unit tests; device NOT_TESTED) |
| P1 | RideKeepAlive background-location workaround: App Review 2.5.4 risk for external testers | Owner decision | Open |
| P1 | zh-Hans/ja machine-translated | Native reviewers | Open |
| P1 | Live Activity text built in code (detail line, VoiceOver) now reads the journey language's `.lproj` (`RideText.string(_:language:)`) | Device check | CODE_IMPLEMENTED; device NOT_TESTED |
| P2 | Legacy URL-ID sessions still use a capability. New r2_ sessions require a separate bearer in apiRouter.ts | Engineering | Keep compatibility under review |
| P2 | Session expiry sends no end push (the activity relies on its stale date) | Claude, later | Open |
| P2 | Lock Screen limits Dynamic Type to AX2 within the 160 pt presentation. CI renders at requested AX5. Confirm usability and spoken output on hardware | QA | BLOCKED_DEVICE |
| — | Matching readiness `READY_FOR_SHADOW` (issue #74, CA-5 on real bases) | — | [Full CA-5 replay](../validation/F23_RECOVERY.md) failed on 182 counterfactual selections including 34 at S−2. Require rider confirmation. Keep hybrid tracking off. |

## Plan (owner decision, 2026-10-20)

1. Free-team pilot: every case a Personal Team can run, per `docs/beta/FREE_TEAM_FIELD_TEST.md`. B-7 and B-8 are out
   of reach without APNs, so this pilot runs with the app open or keep-alive on.
2. Paid enrollment only after that pilot meets its exit criteria.
3. Then APNs, and B-7/B-8 on a device.

## What moves it

**To `READY_FOR_INTERNAL_FIELD_PILOT`, all of:**
1. PR #146 CI green: `ios`, `transit-core`, `api`, `web`, `matcher-evidence`. Done.
2. #146 merged by the owner. Done.
3. A paired device runs the Beta configuration, and the tester has `docs/DEVICE_TEST_PLAN.md` §"Beta field
   protocol".
4. The pilot is limited to:
   - supervised riders;
   - the app kept open, or "앱을 나가도 계속 알려 주기" (keep-alive) switched on;
   - riders told that a closed app gets no alert until APNs exists.

**To `READY_FOR_TESTFLIGHT_BETA`, additionally:**
1. `docs/beta/HUMAN_ACTION_REQUIRED.md` steps 3–7 done.
2. APNs delivers to a device with the app force-quit: protocol cases B-7 and B-8 pass.
3. At least the short and medium ride protocols (R-1, R-2) pass on a Dynamic Island device, with sanitized
   evidence in `artifacts/device-validation/`. R-1 and R-2 each require two successful rides on different days.
4. Release gates 4 and 5 move from BLOCKED, on evidence only.
