# TAPSO: current state (2026-12-26)

Start here. This page describes what the app does on `main` today, where each part lives, what is proven and what is blocked, and where to pick up. When this page and an older document disagree, this page and the code win. Finished plans and superseded designs are in `docs/archive/`.

Reality labels as everywhere in the repository: `VERIFIED` (checked against the real thing), `OBSERVED` (seen in live data, a sample), `OFFICIAL_DATED` (official source with its download date), `ASSUMED`, `UNKNOWN`, `BLOCKED_*`.

## 1. What the app does

TAPSO (탑서) is an iPhone app for Jeju buses. The rider says where they get off, TAPSO finds the physical bus, the rider confirms it, and the ride is followed on the Lock Screen and in the Dynamic Island until the stop.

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
| API | `VERIFIED` by Node tests (1,089 on the 2026-12-26 recovery baseline) and live in production |
| Live data | TAGO positions have no observation time; TAPSO uses receipt time. TAGO refuses bursts (HTTP 429; at most 4 concurrent reads per instance is `ASSUMED`) |
| Route 900 (동복리마을버스) | `OBSERVED` in the TAGO feed since 2026-11-17: a weekday probe (12 passes, 11:40–13:33 KST, all reads HTTP 200) saw one bus in 5 passes, on 3 of its 12 variants (`JEB405090002`–`004`). The earlier 14 probes on 2026-11-09 and 11-10 had seen none, so the gaps are `UNKNOWN` (between trips, or buses not always reporting). With that, no route number is on the never-observed list; the app notice (see §1) stays for any number that lands there later |
| Timetables | `OFFICIAL_DATED` 2026-11-05; first-bus check 2026-11-09: 12 of 13 first departures matched (`docs/validation/TAPSO_V4_FIRST_BUS_CHECK_2026-11-09.md`). Goes stale after 2027-02-03; the release gate warns after 2027-01-04 |
| Release gates (`artifacts/release-gates/jeju-v1.md`) | 1 data, 2 search, 3 live, 6 data quality: PASS. 4 tracking: BLOCKED by a physical device. 5 background push: BLOCKED by a paid Apple account. 7 release: decided by CI. Gate 3 passes per route family: every family has a variant seen with a bus in some probe |
| On a real iPhone | `UNVERIFIED`. 2026-12-01: the `Tapso Beta` build signs with the free Personal Team (app and both extensions, existing bundle ids) and installs on the owner's iPhone 15 (iOS 27.0.1); it launches, route search loads production data and the build reads `BETA` (owner report). No ride yet ([setup record](../artifacts/device-validation/2026-12-01-setup.md)) |
| APNs push, TestFlight | `BLOCKED_BY_APPLE_ACCOUNT`: needs the paid Apple Developer Program |
| Automatic matching | off; readiness `READY_FOR_SHADOW` (`docs/validation/MATCHER_SAFETY_EVIDENCE_V4.md`) |

## 4. Specified but not built into the app

These exist as specifications and server code only. Do not assume the app does them.

- **Journey Contract** (`docs/product/JOURNEY_CONTRACT_V3.md`, `services/api/src/journeyContract.ts`): a vocabulary for multi-ride journeys. No endpoint uses it.
- **Transfer Guardian** (`docs/product/JEJU_SAFETY_LAYER_V3.md`, `assessTransfer` in `services/api/src/journeySafety.ts`): no endpoint uses it.
- **Hybrid position tracking** (`HybridPositionEngine`): built and tested, off behind `TRANSIT_HYBRID_TRACKING_ENABLED` until device evidence exists (gate 4).

The Swift copies of the first two, an unused `JourneyStateMachine`, and the never-placed `TrustBadge` were removed on 2026-11-10.

## 4a. Web first (FINAL ASCENT, 2026-11-30)

The release strategy changed to web/PWA first; native release work (TestFlight, APNs, ActivityKit verification) is deferred, not removed. The rider web app ports the native rules (`RideGuidancePolicy`, `LiveSessionInterpreter`, `LivePollingPolicy`, `DestinationSearchIndex`) and the iOS string tables; it guides only while its page is visible and says so. OBSERVED 2026-12-26. The production API echoes https://tapso-nu.vercel.app on GET /health and reports one allowed origin. This verifies effective CORS for that origin. The private environment variable was not read. Ledger: `docs/exec-plans/FINAL_ASCENT.md`.

## 5. Open decisions for the owner

1. **The app-wide control tint is still mint** (`TapsoRootView` `.tint(mintDeep)`, primary buttons), so controls read as "live" too. Keep, or move controls to a neutral or brand colour.
2. **Transit refresh reviews are owner-gated.** The last verified catalog and timetable refresh runs published branches but GitHub denied workflow-created draft PRs. The recovery timetable review is #267. Check each workflow summary for the publication and review state.
3. **Figma drift:** the `TrustBadge / V2` component, the NightGuard placement on `09 Return / Rescue`, the mint home tiles and the live badge still show the old design.
4. **The website** (`apps/web`) still draws a `TrustBadge` in its mock app screens, a badge the app does not have. Its 7 strings (`trust.vehicle.*`, `trust.data.*`) are kept in the iOS tables only because the website quotes them; drop both together.

## 6. Next steps, in order

1. Snapshot evidence of the return screen and NightGuard in Korean and English, at default size and AX5, then a VoiceOver checklist (V4 PR 4).
2. Repeat the first-bus check on two more weekdays before changing the 365 06:00 한라대 row (`CONFLICTED` in the official file).
3. With the signed Beta build installed on the owner's iPhone (7-day install; reinstall on ride mornings), ride B-1, R-1/R-2 and B-6 (`docs/beta/FREE_TEAM_FIELD_TEST.md`). Build, signing and install work (2026-12-01).
4. Live coverage: the never-observed list is empty since route 900 reported on 2026-11-17. It is recomputed from every probe by `scripts/route-coverage/live-coverage.ts` (criterion: at least 10 probes on at least 2 Korean days, `ASSUMED`); most route numbers still have only 2 probes, so more probes are what would put a silent route on it.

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
