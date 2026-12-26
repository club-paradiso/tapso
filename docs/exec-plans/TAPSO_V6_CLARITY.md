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

## 7. Bundle 5, part 2 — C1, C3, K1, A1 (review candidate, 2026-12-15)

### Baseline and scope

- VERIFIED by GitHub read: PR #254 is a draft stacked on #253; its head and branch `design/v6-one-setup-flow` both point to `a6ec653e3413b7fdce5624259fa8bad3feb71bda`. The five open V6 PRs are #250–254. This patch builds on that head rather than main.
- Preserve D1–D3, C2/C4: question first, quiet location only when precise permission is already granted, reason before explicit permission request, full manual list with the existing 12-row/show-all control, one empty state, catalog date/stale notice. No changes to API endpoints, ride matching, timetable definitions or vehicle confirmations.
- A1: both production entry paths share `RideSetupScreen`, `RideSetupQuestion`, native search, generic `SetupNearby` state and `SetupNearbyContent`; both still converge on the same real-route stop verification and vehicle check. Route-specific and catalog-specific data sources and navigation identities are deliberately retained (saved rides, share extension, screenshot import, transfers and demo have existing regression contracts). This is phase/scaffold unification, not a replacement of the entire observable app model.
- C1: place results show their actual candidate stops directly, grouped by exact place/address; no expand step or automatically selected stop. Existing 800m radius and 2km/3-result fallback retained; source and straight-line estimates retained. No result from outside Jeju; query-bound tasks/results prevent old queries being selectable. Matched stop-name search still does not run place lookup without a tap. Search text may go to map services; GPS is not included in the lookup. The demo remains synthetic.
- C3: platform search controls replace custom destination/boarding/route-number/route-stop input fields. Native clear/cancel/keyboard behavior needs device validation. Route-number queries require submission; only results for the current query are selectable. Source-specific questions, recaps and notices remain.
- K1: Home and import navigation use the same `home.mapImport.title` key; the legacy key is an equal alias and share instructions refer to the same visible name. The redundant import heading is removed; screenshot, paste, clear, search and privacy notices remain. Four string tables and the purpose string for location are updated; native-language review remains UNVERIFIED.

### Permission and accuracy contract

| State | Expected path (not a measured interaction count) |
| --- | --- |
| Precise permission pregranted | Open boarding question → one bounded foreground sample without prompt → choose a nearby/manual stop. |
| Not determined | Manual list immediately available; only an explicit nearby tap requests When-In-Use permission. If precisely granted, automatically finish the same bounded read, no second tap. |
| Approximate / denied / restricted | No new GPS read, no automatic prompt. Say why, retain search and manual choices. |
| No acceptable fix, timeout, no eligible stops within 800m, outside Jeju | Clear old nearby results; error/empty note and manual path. Retry only for a failed fix. |
| Route stop coordinates not surveyed | No nearby suggestion/read for that variant; manual ordered stops. |
| Back / new entry / background while waiting | Cancel pending permission continuation and sampling; token rejects late callbacks. |
| Catalog refresh / route changed | Re-resolve catalog choices against the current index; verify exact stop ID and sequence against the live variant. Do not infer or auto-confirm the physical bus. |

For nearby suggestions, rank only reachable boarding candidates with actual in-Jeju coordinates and distance <= 800m; at most five. Catalog group distances are to the closest eligible pole in the group, not a claimed exact boarding pole or routed walking distance. Route-specific candidates preserve provider sequences (including repeated pole names) and omit stops at/after a fixed destination or the last stop when destination is not yet known. Raw rider fixes are not persisted, logged or sent. Location is never a prerequisite. The existing 5-second nearby policy remains unchanged.

### Regression and verification ledger

Written (NOT EXECUTED on iOS):
- `HomeLayoutTests`: direct candidate policy (near, fallback, no result, outside Jeju), same-name place identities, ordered loop stops and unsurveyed/remote coordinates.
- `RideLocationSamplerTests`: quiet not-determined, one explicit permission tap then precise read, denied/restricted/reduced access, permission denial/reduced grant, cancellation before answer.
- `TapsoAPIClientTests`: both entries use the same bounded sampler with synthetic transport, no location-related network request/ride start, cancellation on changing entry, manual path under denied/reduced/restricted.
- Existing catalog→live exact-stop check, transfer and screenshot-import tests must continue to pass; existing ride and vehicle confirmation tests are mandatory.

VERIFIED in the Linux source-only workspace: repository localization/key/format check including K1 alias/share-name contract; colour semantics check and 9 Python negative-control tests; brand integrity and 11 Python negative-control tests; Xcode source membership check; web native copy byte-parity check (5 files); git diff whitespace check. These checks do not compile Swift or exercise the UI. Xcode/Swift toolchain unavailable in this workspace; do not carry forward the #254 test counts as results for this patch.

### Required before merge

Use a macOS checkout of this review branch:
```bash
swift test --package-path packages/transit-core
python3 scripts/ios/check_localization.py
python3 scripts/ios/check_colour_semantics.py
python3 scripts/ios/check_brand.py
python3 scripts/ios/sync_xcodeproj.py --check
node apps/web/scripts/native-copy.mjs --check
DD=$(mktemp -d)
xcodebuild -project apps/ios/Tapso.xcodeproj -scheme Tapso \
  -destination 'platform=iOS Simulator,name=iPhone 16' -derivedDataPath "$DD" build test
# Delete the temporary DerivedData only after saving the test evidence.
```

On the available iPhone simulator and real device, record the tap/screen counts for exact-stop, one/multiple place matches, no match, route-number, map-share, screenshot destination-only and retry/back paths. Run each in precise, not-determined→grant, not-determined→deny, approximate, denied/restricted and no-fix states. Confirm no extra permission alert on quiet entry, no auto-confirmation, no old search or wrong direction shown, and no stale GPS after cancellation. Check VoiceOver reading order/header and stop labels, native search accessibility, 44pt targets, Dynamic Type AX5, Korean/English/Japanese/Chinese, dark/light, and screenshot/import privacy. Collect true counts and snapshots; compare against the #254 five-tap + typing baseline for precise location. Do not claim unchanged tap count until measured.

Exact next action: build/test on macOS, run the permission and accessibility matrix, address failures, then consider merging part 2 after green CI. Bundle 6 remains separate.

## 8. V6 follow-up, 2026-12-26

The verification notes above describe the earlier branch. #260 recovered bundle 5 onto #259 with the original author. #261–265 implemented bundles 6–10, followed by #270, #272, #275–277, #280 and #283. See [TAPSO_V6_TO_RELEASE.md](TAPSO_V6_TO_RELEASE.md) for the requirements matrix, visual regressions and CI. The older five-tap estimate remains a baseline for comparison only. Device taps, full VoiceOver, Reduce Motion, native language review and approved store captures are still outstanding.

### Setup entry and trip text measurements

VERIFIED on isolated, Korean-language iOS simulators. [XCUITest comparison](https://github.com/club-paradiso/tapso/actions/runs/51946424412) ran eight cases on c349cbf and eight on a5f4337. [Before](https://github.com/club-paradiso/tapso/actions/runs/51946424412/artifacts/17913098284) and [after](https://github.com/club-paradiso/tapso/actions/runs/51946424412/artifacts/17913138107) include the Trips attachment. To repeat after artifact expiry, use two clean simulators and the [measurement script](../../scripts/ios/setup-journey/README.md). The same synthetic stops, places and route are served over loopback on both revisions. The harness verified seven waiting requests per build with the correct boarding and destination sequence. No session was issued.

| Home to vehicle check unless stated | Before | After |
|---|---:|---:|
| Exact stop | 4 | 4 |
| One place address | 4 | 4 |
| Same place name with two addresses | 5 | 4 |
| Route number | 5 | 5 |
| Map import then direct search | 5 | 5 |
| Back from boarding then reselect | 6 | 6 |
| Retry after failed lookup | 5 | 5 |
| No match, ends at empty state | 1 | 1 |

Counts include explicit app taps. Exclude keyboard characters, scrolling, system permission dialogs, passive waits and the final vehicle confirmation. On two addresses, the extra tap previously opened the first result. The new build still required the user to choose the actual stop. No conclusion about precise GPS, Maps share, OCR or physical reach follows from this test.

On the captured one-option trip screen, the rider-visible strings went from 275 to 130 characters, including spaces, punctuation and numbers, with 169 to 69 Hangul syllables. Compared the images with the TAPSO_TRIPS labels, omitting the combined spoken row and the icon-only Info label, retaining the visible button and navigation text. Count each string once without separators or iOS status bar. The 12 visible strings on each screen include a new direct-service heading in place of the long explanation. Total intersecting accessibility label lengths went from 326 to 214, including the combined row. These lengths do not measure actual VoiceOver duration. Verify speech with B-4.
