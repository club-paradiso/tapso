# TAPSO V6: clarity

Living ExecPlan (`.agent/PLANS.md`). Base: `main` `7b5b328` (2026-12-14), every V5 strand merged.

## 1. Outcome and non-goals

The same product, said with fewer decisions, less text and a clearer hierarchy. A first-time rider knows what to do the moment the app opens; on the bus the phone can go in a pocket.

Measured by, before and after: taps and screens per way in; visible Korean characters per screen; cards and buttons per screen; what fits above the fold on an iPhone at the default text size.

Non-goals: new transit features, a place-to-place route planner (the map app's job, `DECISIONS.md`), automatic bus selection, any change to server behaviour, removing a trust or limitation notice (they may be folded behind an ⓘ, never dropped).

## 2. Constraints (reality labels as in `docs/CURRENT_STATE.md`)

- `VERIFIED` (code read of `7b5b328`): 12 `SetupStep` cases; Home shows up to eight blocks for a returning rider; the trips screen carries four explanation lines around its cards; `TapsoAppModel.swift` was 2,909 lines with 142 functions.
- `VERIFIED` (2026-12-14): this Mac has only the `iPhone 16` simulator (iOS 26.x, Xcode 26.3); `AGENTS.md` names `iPhone 17`. Every iOS run in this plan uses `iPhone 16`.
- `VERIFIED`: free disk is 3–5 GB; one iOS build and test pass uses about 1.5 GB of DerivedData, kept in a temporary folder and deleted.
- `UNVERIFIED`: everything on a real iPhone, on a real bus. Japanese and Simplified Chinese strings have no native review.

## 3. Milestones

| # | Bundle | Items | Done when |
|---|---|---|---|
| 1 | Structure, no behaviour change | O1, O2, O3 | all checks pass; no string or layout change |
| 2 | Tokens and components | M1, M2, M4, N4, L6 | component snapshots; contrast table |
| 3 | Copy | L1–L4, K3, K4, G9 | kolint clean; four tables share keys; web drift test passes |
| 4 | Home and settings | A3, B1–B6 | above-the-fold count before/after |
| 5 | One setup flow | A1, A2, C1–C4, D1–D3, K1 | taps per way in, before/after |
| 6 | Trips list | E1–E6, N1 | characters on screen before/after; VoiceOver sentence test |
| 7 | Bus check and readiness | A4, F1–F5, G3 | snapshots per permission state |
| 8 | Ride screen | G1, G2, G4–G8 | notice-priority function tested; snapshots per moment |
| 9 | After the ride, last bus | H1–H3, J1–J3 | snapshots; map-app chooser tests |
| 10 | Lock Screen and island | I1–I4, M6 | height tests; snapshot matrix |

L5 (native review) and K2 (real screenshots) are listed, not claimed.

## 4. Decisions

- **O1, how far to split the model (2026-12-14).** The plan suggested four child models. Splitting the observable state moves 51 `private(set)` properties and every view binding at once, and Swift's `private` is per file, so method sections cannot move to extension files without opening the setters to the whole module. Bundle 1 therefore moves the value types (`TapsoAppModelTypes.swift`, 390 lines) out and leaves behaviour where its state is. The setup-flow state becomes its own model in bundle 5, where that flow is rebuilt anyway; a split there is a rewrite with tests, not a move.
- **O2.** `boardingPlaces`, `trips`, `tripDistinctions` and `rideMeters` answer from a per-catalog cache (`CatalogAnswerCache`), cleared whenever a catalog is installed. They are pure functions of the catalog and the names.
- **O3.** The two clock loops on the trips screen use one modifier, `periodicTask(id:every:startsImmediately:)`. The ride's own polling stays on `RideReadScheduler`; the NightGuard loop keeps its date-driven wait.

## 5. Reproduction

Commands are in `AGENTS.md`, with `name=iPhone 16` and `-derivedDataPath` in a temporary folder.

## 6. Progress

- 2026-12-14: plan written. Bundle 1 built and tested: iOS 158 tests, 3 skipped (the existing skips), 0 failures; localization, brand, colour-semantics and project-membership checks pass.

- 2026-12-14: bundle 2. Three corner radii (12/18/24; the ride hero takes 24). Secondary buttons 48 pt by token. Motion tokens `settle` and `arrival`. Surface tiers as components (`SurfaceComponents.swift`: `RowGroup`, `NoteLine`, `InfoButton`/`InfoSheet`). Status names in `docs/product/STATUS_NAMES.md`, applied in bundle 3. `DesignSystemTests`: 18 text/surface pairs all at or above 4.5:1 in light and dark (lowest: coral next-stop 5.0:1 light, tertiary on the raised dark surface 5.0:1); button heights 56/48/44 measured from rendered views. The website keeps its five radii (`apps/web/src/styles/tokens.css`); `design/tokens/tokens.json` is unchanged because the web reads it.

- 2026-12-14: bundle 3. Auxiliary verbs spaced the one way the strings already used 56 times ("알려 주세요"); "탈 거예요?" asked as "이 버스 탈까요?"; one name per status (`docs/product/STATUS_NAMES.md`); the routes note no longer says stop-name search is "not ready" (it ships, from Home); the search hint drops the stop count. The prepare headline's "2" is now `RideGuidancePolicy.prepareStops`, and `CopyNumberTests` holds all four languages to it. Website mirror and generated rider copy updated; web 260/260, core 440/440, iOS 162 (3 skipped, as before), kolint 0 findings on the 21 changed Korean strings. Not done here: the photo permission sentence (Info.plist) and real operator/privacy text are §7 owner items.

- 2026-12-14: bundle 4. Settings screen (gear on Home): favourites (swipe to remove), home change/remove, notification/location/Live Activity status with a link to the Settings app, auto start and stop alerts, sources (agency names verbatim in every language), Pretendard OFL, version. Home for a returning rider: question, rides, home, other ways (one row group); the auto-start row and the privacy sentence moved to Settings (privacy stays on a first ride's Home); recent-stop chips no longer repeat the ride-again rows; in the evening (18:00–05:00) a registered home sits right below the question; no beta badge on the bus-number entry; the intro card drops its three steps. Localization check now knows the `settings` namespace; `info.open` became `common.moreInfo`. iOS 166 tests (3 skipped as before), localization, colour, brand checks pass. Before/after renders made, not yet compared side by side. Deferred: naming and reordering favourites need a stored field; the website's Home still shows the three intro steps.

- 2026-12-15: bundle 5, first part. "어디서 타요?": the question comes before the destination line; with Precise Location already granted the nearest stops are found on entry (no prompt is raised by opening the screen); otherwise "내 근처 정류장 찾기" is the main button with a one-line reason; past twelve places the list is still shown, most buses first, with "N곳 모두 보기" (V5 showed only "type a name"). The demo flow's question now matches ("어디서 타나요?" → "어디서 타요?"). Search: one empty state when the place search takes over; the data date shows under results, or always when a refresh failed. Taps for a first ride with location already allowed: search → result → nearest stop → bus → confirm = 5 taps + typing (V5: 6, the extra one being "내 근처"). iOS 169 (3 skipped), core 440, web 260, kolint 0 on bundle 4–5 Korean. Not done in bundle 5: C1 (place result straight to stop candidates), C3 (standard search field), K1 (one name for map import), and the full one-skeleton merge of catalog and bus-number flows (A1); they stay open.

Exact next action: bundle 5 second part (C1, K1), or bundle 6.
