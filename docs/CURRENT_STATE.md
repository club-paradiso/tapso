# TAPSO: current state (2026-12-27)

Start here. This page describes what the app does on `main` today, where each part lives, what is proven and what is blocked, and where to pick up. When this page and an older document disagree, this page and the code win. Finished plans and superseded designs are in `docs/archive/`.

Reality labels as everywhere in the repository: `VERIFIED` (checked against the real thing), `OBSERVED` (seen in live data, a sample), `OFFICIAL_DATED` (official source with its download date), `ASSUMED`, `UNKNOWN`, `BLOCKED_*`.

## 1. What the app does

TAPSO (탑서) is an iPhone app for Jeju buses. The rider chooses where to get off and confirms a vehicle from the observed buses. The app follows the chosen vehicle and can show progress on the Lock Screen and Dynamic Island. Remote updates with the app closed still need APNs and device validation.

| Flow | Screens (`apps/ios/TapsoApp`) | Data |
|---|---|---|
| Home: "where are you getting off?" | `HomeView` (`HomeLayout` decides the order) | saved rides (`JourneyStore`) |
| Destination first | `CatalogSearchViews`, `SetupViews`, `BoardingFirstViews` | the Jeju catalog, searched on the phone |
| Route number first ("버스 번호로 타기") | `LiveRideSetupViews` | `/v1/routes`, `/v1/stops` |
| From a map app (share sheet, paste, screenshot, place search) | `ShareExtension`, `ScreenshotImportViews`, `PlaceLookupViews` | parsed on the phone; place search through `/v1/places` and Apple MapKit (`MKLocalSearch`) |
| Find and confirm the bus | `VehicleCheckView`; on a route number never seen with a bus it adds "이 노선은 실시간 위치가 확인되지 않았어요" | `/v1/vehicles`, journey session (`/v1/sessions`, whose answer carries `liveCoverage` from `services/api/data/jeju-live-coverage.json`) |
| The ride | `RideView`; Lock Screen and Dynamic Island in `Shared/LiveActivitySurfaces.swift` | server session progress |
| After the ride | `RideEndView`: walk hand-off, tonight's timetable (NightGuard), 막차 rows, full timetable | `/v1/night-guard`, `/v1/route-info`, `/v1/timetables` |
| "돌아갈 시간" countdown | `Shared/ReturnActivitySurfaces.swift` | computed on the phone |
| Repeat a ride | `TapsoShortcuts`, `LiveActivity/RideAgainControl.swift` | saved rides |

Build configurations (`TapsoBuild.swift`): **Debug** has the synthetic sample ride; **Beta** adds field tools (ride record, stop mark, feedback); **Release** is real Jeju data only.

What the app deliberately does not do: automatic bus selection (the rider confirms; the server switch is off), arrival-time predictions of its own (the provider's estimate is shown, labelled as the provider's: `DECISIONS.md`, 2026-12-02), journeys with more than one change or a timed transfer plan (one change is offered from the catalog: `DECISIONS.md`, 2026-12-02), continuous passenger GPS by default.

## 2. Code map

| Part | Where | Notes |
|---|---|---|
| iOS app | `apps/ios/TapsoApp` | SwiftUI; `TapsoAppModel` holds all state; `TapsoAPIClient` is the only network path |
| Shared by app and widgets | `apps/ios/Shared` | tokens (`TapsoTokens.swift`), ride surfaces, Live Activity policy |
| Widget extension | `apps/ios/LiveActivity` | Live Activities and the "다시 타기" control |
| Share extension | `apps/ios/ShareExtension` | reads a shared place on the phone |
| Swift core | `packages/transit-core` (`TapsoTransit`) | no SwiftUI; ride guidance (`RideGuidancePolicy`), ride state (`RideSession`, see `JOURNEY_STATE_MACHINE.md`), freshness, last bus (`LastBus` + `SafeReturn`), past-the-stop rescue (`PassedStopRescue` + `Rescue`), NightGuard decoding, catalog search, screenshot import, the hybrid position engine (off), and a demo-only matcher |
| Transit API | `services/api` | Vercel function `tapso-api`; TAGO adapter, sessions (Upstash), the matcher `directed-route-progress-v1`, timetables, NightGuard, operating status |
| Website | `apps/web` | marketing site and waitlist at `/` |
| Rider web app (beta, unlisted) | `apps/web/app/index.html`, `apps/web/src/rider/` → `/app/` | the passenger product on the web: search, boarding, rider-confirmed foreground ride, timetable, NightGuard, PWA. Scope and limits: `docs/product/WEB_PRODUCT_SCOPE.md`; gates: `docs/validation/WEB_RELEASE_GATES.md` |
| Data | `services/api/data/` | catalog and official timetable versions are reported under `/health` → `staticData`. Repository evidence is recorded in [release gates](../artifacts/release-gates/jeju-v1.md) |
| Design | `design/tokens/tokens.json`, `docs/beta/DESIGN_DIRECTION.md`; Figma file `kkx04GvqOzHje7Dw5ikO9X` | Design System V3 "basalt"; mint means observed data only (`scripts/ios/check_colour_semantics.py`) |

API routes (`services/api/src/apiRouter.ts`): `/health`, `/v1/cities`, `/v1/routes`, `/v1/stops`, `/v1/vehicles`, `/v1/catalog`, `/v1/places`, `/v1/route-info`, `/v1/timetables`, `/v1/night-guard`, `/v1/operating-status`, `/v1/sessions`, `/v1/session`, `/v1/session-confirm`, `/v1/session-live-activity`, `/v1/matches`, `/v1/feedback`, and `/operator/*` (token-protected).

## 3. What is proven and what is not

| Area | State |
|---|---|
| Swift core, iOS build and tests | `VERIFIED` in CI on every push (jobs `transit-core`, `ios`; macOS only, no local Swift toolchain in the agent container) |
| API | `VERIFIED` by Node tests (1,105 including passive preflight backoff) and live in production |
| Live data | TAGO positions have no observation time; TAPSO uses receipt time. TAGO refuses bursts (HTTP 429; at most 4 concurrent reads per instance is `ASSUMED`) |
| Route 900 (동복리마을버스) | `OBSERVED` in the TAGO feed since 2026-11-17: a weekday probe (12 passes, 11:40–13:33 KST, all reads HTTP 200) saw one bus in 5 passes, on 3 of its 12 variants (`JEB405090002`–`004`). The earlier 14 probes on 2026-11-09 and 11-10 had seen none, so the gaps are `UNKNOWN` (between trips, or buses not always reporting). These were observations on the previous catalog. Recheck the new version independently. |
| Catalog | Production build 8f1ce8f80b83 confirmed version 441fb981f1ebb4fc on Dec 27 KST, with 988 usable variants and 4,338 stops. Three variants lacked a usable list. Of 4,338 stops, 4,293 have an exact crosswalk match. Keep ambiguous, missing and conflicting matches out of the verified set. |
| Timetables | `OFFICIAL_DATED` 2026-12-21, bundle 3a9f0dfbd31a41dd. Recheck after 2027-02-19, stale after 2027-03-21. Census of 221 entries includes 187 parsed, 29 conflicts and 5 with no timetable. The deployed base has 214 datasets after filtering the two obsolete snow-bus records. The bounded supplement for 1100 and 1100-1 remains separate. [Airport night service evidence](DATA_SOURCES.md) covers three reviewed workbooks. The Nov 9 first-bus observation was for an earlier download. |
| Release gates (`artifacts/release-gates/jeju-v1.md`) | 1 data, 2 search, 3 live, 6 data quality: PASS. 4 tracking: BLOCKED by a physical device. 5 background push: BLOCKED by a paid Apple account. 7 release: decided by CI. Gate 3 passes per route family: every family has a variant seen with a bus in some probe |
| Passive collection | [Dec 26 run](https://github.com/club-paradiso/tapso/actions/runs/51963874668) failed with 12 timeouts. #292 paces preflight and stops on 429. Check the next scheduled result independently of Railway health. |
| On a real iPhone | `UNVERIFIED`. 2026-12-01: the `Tapso Beta` build signs with the free Personal Team (app and both extensions, existing bundle ids) and installs on the owner's iPhone 15 (iOS 27.0.1); it launches, route search loads production data and the build reads `BETA` (owner report). No ride yet ([setup record](../artifacts/device-validation/2026-12-01-setup.md)) |
| APNs push, TestFlight | `BLOCKED_BY_APPLE_ACCOUNT`: needs the paid Apple Developer Program |
| Automatic matching | Off, `READY_FOR_SHADOW`. [F23 audit](validation/F23_RECOVERY.md) found 34 wrong first commits at S−2. Across all 33 counterfactual families CA-5 failed with 182 wrong selections in 6,481,715 applicable evaluations. Unmodified feed replay had zero wrong selections against replay truth. #74 remains open. The production matcher lives in services/api/src/matching.ts. |

## 4. Specified but not built into the app

These exist as specifications and server code only. Do not assume the app does them.

- **Journey Contract** (`docs/product/JOURNEY_CONTRACT_V3.md`, `services/api/src/journeyContract.ts`): a vocabulary for multi-ride journeys. No endpoint uses it.
- **Transfer Guardian** (`docs/product/JEJU_SAFETY_LAYER_V3.md`, `assessTransfer` in `services/api/src/journeySafety.ts`): no endpoint uses it.
- **Hybrid position tracking** (`HybridPositionEngine`): built and tested, off behind `TRANSIT_HYBRID_TRACKING_ENABLED` until device evidence exists (gate 4).

The Swift copies of the first two, an unused `JourneyStateMachine`, and the never-placed `TrustBadge` were removed on 2026-11-10.

## 4a. Web first (FINAL ASCENT, 2026-11-30)

The release strategy changed to web/PWA first; native release work (TestFlight, APNs, ActivityKit verification) is deferred, not removed. The rider web app ports the native rules (`RideGuidancePolicy`, `LiveSessionInterpreter`, `LivePollingPolicy`, `DestinationSearchIndex`) and the iOS string tables; it guides only while its page is visible and says so. OBSERVED 2026-12-26. The production API echoes https://tapso-nu.vercel.app on GET /health and reports one allowed origin. This verifies effective CORS for that origin. The private environment variable was not read. Ledger: `docs/exec-plans/FINAL_ASCENT.md`.

## 5. Open decisions for the owner

1. **Verify control contrast on-device.** V6 uses neutral controls and reserves mint for status. Review both appearances and the Share extension.
2. **Transit refresh reviews are owner-gated.** The last verified catalog and timetable refresh runs published branches but GitHub denied workflow-created draft PRs. The timetable was reviewed in #267 and #284, and the catalog in #290. The existing manual draft procedure is available when the repository denies automated PR creation. Check each workflow summary for the publication and review state.
3. **Figma drift:** the `TrustBadge / V2` component, the NightGuard placement on `09 Return / Rescue`, the mint home tiles and the live badge still show the old design.
4. **Verify the marketing captures.** #266 removed the obsolete TrustBadge mockups. The rider app still needs the shared trust strings. Replace any remaining illustration used as a store screenshot only with an approved capture from the release build.

## 6. Next steps, in order

1. Review the NightGuard and return accessibility matrix from #286 and #289. Verify spoken order, map choices and missed-stop recovery on both field phones.
2. Repeat the first-bus check on two more weekdays before changing the 365 06:00 한라대 row (`CONFLICTED` in the official file).
3. With the signed Beta build installed on the owner's iPhone (7-day install; reinstall on ride mornings), ride B-1, R-1/R-2 and B-6 (`docs/beta/FREE_TEAM_FIELD_TEST.md`). The Dec 1 installation is historical. Verify the new install on both phones.
4. Recompute live coverage with fresh count-only probes on this catalog. The three files cover the Dec 21 morning and two targeted Dec 26 night windows. Most variants only have one read. No number currently meets the evidence threshold for a never-observed warning. This cannot establish universal coverage. Keep the existing threshold of ten probes across at least two Korean days.

Use [the V6 recovery ledger](exec-plans/TAPSO_V6_TO_RELEASE.md) and [release materials](beta/STORE_DRAFT.md) for the current review. Audits: `docs/audits/`.

## 7. How to work on it

Commands are in `AGENTS.md` (Verification). The ones that run without macOS:

```bash
npm --prefix services/api install --omit=optional && npm --prefix services/api test
python3 scripts/ios/check_localization.py && python3 scripts/ios/check_brand.py
python3 scripts/ios/check_colour_semantics.py && python3 scripts/ios/sync_xcodeproj.py --check
node --experimental-strip-types scripts/release-gates/jeju-v1.ts --check
```

Rules that keep the app honest: never push to `main`; open a pull request and merge on green CI. Tests first for a behaviour change. Never show an estimate as live, or a timetable as a running bus. Never invent an endpoint, a limit or a time. After adding or removing a Swift file under `apps/ios`, run `python3 scripts/ios/sync_xcodeproj.py`.
