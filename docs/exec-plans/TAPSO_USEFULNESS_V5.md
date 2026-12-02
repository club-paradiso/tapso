# ExecPlan: TAPSO usefulness V5

Format: `.agent/PLANS.md`. Living document; update as work lands. Base: `main` at `abf2fee` (2026-12-01).

## 1. Outcome and non-goals

Outcome: a person taking a bus in Jeju finds their stop in their own language, is told which bus to take and why, confirms it without hunting for a number plate, and reads the same honest answer on the Lock Screen and the Dynamic Island as in the app.

Five strands, each shipped as pull requests that can be reviewed and merged on their own:

- A. Place and language recognition
- B. Shortest and best trip
- C. Less work to confirm the bus
- D. Dynamic Island and Lock Screen
- E. Everyday usefulness (open audit items, tap count)

Non-goals, unchanged from `docs/DECISIONS.md` and `docs/PRD.md`: automatic bus selection, arrival-time prediction, continuous passenger location, resolving `kko.to` / `naver.me` links, renaming or translating an official stop name, any change to production server settings.

## 2. Constraints and assumptions

| Fact | Label |
|---|---|
| The catalog stop record is `{id, name, lat, lng}`; 4,338 of 4,338 stops have coordinates; there is no English or other alternate name, and the server reads only TAGO's `nodenm` | `VERIFIED` by reading `services/api/data/jeju-transit-catalog.json` and `tagoProvider.ts:178-198` |
| No timetable is on the phone. NightGuard's `next` is per route number and direction string, at the trip's start or a named timepoint. Nothing joins a catalog variant or a boarding stop to a timetable direction | `VERIFIED` by reading `OfficialTimetable.swift`, `NightGuard.swift`; the crosswalk is not automatable (0 of 389 name matches, `TAPSO_V4_IMPLEMENTATION.md`) |
| No road geometry: along-route distance is a sum of stop-to-stop chords, and a walk is a straight line × 1.3 at 75 m/min | `VERIFIED` (`TripApproach.swift:30`, `NearbyStops.swift:28-48`); the factor and pace are `ASSUMED` |
| TAGO positions carry no observation time; freshness is TAPSO's receipt time | `VERIFIED` 2026-09-11 |
| Readiness is `READY_FOR_SHADOW`; CA-5 fails on real bases (23 wrong commits, issue #74) and now reads `MISSING` because the matcher digest went stale; CA-6/7 fail on volume | `VERIFIED` by reading `MATCHER_SAFETY_EVIDENCE_V4.md` §10 |
| Real-base matcher evidence needs the private raw streams in `passive-evidence-vault`; only the synthetic suite and `gate.ts --check` run without them | `VERIFIED` by reading `.github/workflows/matcher-evidence.yml` |
| Vision reads Chinese and Japanese map screenshots usefully when those languages are added | `ASSUMED`; no real screenshot of any map app has been read (`KNOWN_ISSUES.md`) |
| Everything on a real iPhone | `UNVERIFIED` except install, launch and search (2026-12-01) |

### What the audit of 2026-11-08 still leaves open (checked against `abf2fee`)

| Finding | Today |
|---|---|
| U-02 trip list reads a departed bus as arriving | Fixed (#200): 60 s polling, age label, grey after 90 s, "정류장 근처" |
| U-03 estimate reads as confirmed | Partly open: no "~" on the Lock Screen count, the expanded trailing count, the minimal waiting count or the app hero; the compact and minimal-waiting VoiceOver labels omit "예상" |
| U-04 estimate looks live | Partly open: `TrustQualifier` is muted, but the "~" counts in compact and minimal keep the journey colour |
| U-05 trust from a localisation key | Fixed: `RideGuidance.isEstimated` |
| U-06 last bus at 24:xx | Partly open: displayed as 다음날, but `LastBus.minutes` still rejects hour ≥ 24, so the level stays unknown |
| U-08 stale proposals tappable | Fixed, with two gaps: a transient failure while creating the session stops polling and offers no retry; the stopped screen still draws "실시간으로 확인하는 중" |
| U-10 fixed type sizes | Open (`LiveActivitySurfaces.swift:187, 242, 263, 353, 359, 379`; `RouteBadge`) |
| U-11 timetable asterisk, targets | Fixed |
| U-12 list reorders under the finger, catalog scans in `body` | Open: vehicle list replaced every 10 s in server order; trip list re-sorts per arrival; `BoardingFirstViews.swift:17, 191, 199, 327` |

## 3. Strands

### A. Place and language

**Today.** `DestinationSearchIndex.search` (`JejuTransitCatalog.swift:212`) ranks exact, prefix, contains, 초성 over the Korean place name only. A non-Korean query reaches a stop only through 30 curated guides (`TouristStopGuides.swift`). Vision reads `["ko-KR", "en-US"]` (`VisionScreenshotTextRecognizer.swift:17`), with no test of the list. Nearby stops are the nearest poles within 800 m (then 2 km), labelled "걸어서 약 N분 · 약 Nm" with no word that it is a straight line. The ride Live Activity follows the journey language; the "돌아갈 시간" countdown does not (`TapsoReturnAttributes` has no language field; `ReturnActivitySurfaces.swift:24-41, 60, 144`).

**Rider problem.** A visitor who reads "Jeju-si Beoseu Teomineol" on a sign, or types "terminal", finds nothing unless the stop is one of 30.

**Measure.** Share of the 4,338 stops (as places) reachable by a Latin-letter query: today the 30 guide stops; target every place by its romanised name, and every place whose name contains a glossary term by that English word. Counted by a test over the committed catalog.

**Decisions.**

- *Search-only alias index, built on the phone, never displayed.* Each place gets a romanised key derived from its Korean name by the Revised Romanization of Korean (국립국어원 고시 제2000-8호) letter table, applied syllable by syllable with the standard assimilation rules left out. Reason: the transliteration without sound changes is a pure function of the name, needs no dictionary, and a sign reader's spelling varies anyway; the match is on a normalised key (lowercased, spaces, hyphens and apostrophes removed), prefix and contains only. The row always shows the official Korean name. *Rejected:* a generated alias file (a second artifact to keep in step with the catalog for a pure function); translating names (forbidden); a pronunciation-accurate romaniser (needs morphology the core does not have, and would still differ from signs).
- *A small glossary of facility words for search only* (공항 airport, 터미널 terminal, 시장 market, 병원 hospital, 학교 school, 대학교 university, 입구 entrance, 해수욕장 beach, 시청 city hall, 항 port, and similar). It maps a query word to the Korean term and searches for that term; it never produces a name. The list, with its source (dictionary sense, written by hand), lives in the core with a test that every Korean term occurs in the catalog.
- *Chinese and Japanese queries stay on the curated guides.* A deterministic Hangul → Hanja or kana mapping does not exist without a dictionary; `ASSUMED` out of reach.
- *Vision languages follow the app language.* Korean first always, then English, then `zh-Hans` or `ja-JP` only when that is the journey language. Reason: stop names on every map app are Korean; extra recognisers could cost Korean accuracy (`ASSUMED`), so they are added only for the rider likely to have that screenshot. The effect stays `ASSUMED` until a real screenshot is read.
- *Walking lines say what they are.* "직선거리 기준" is added to the nearby-stop line; the estimate itself is unchanged.
- *Nearby boarding stops serve the destination.* In the boarding step "내 근처" already filters to stops that reach the destination; the place-search list does not know the destination, so it stays distance-ordered. No change beyond the label.

**PRs.** A1 romanised and glossary search (core, tests first; app wiring). A2 Vision language list by journey language; nearby label; the return countdown's language is fixed in D.

### B. Shortest and best trip

**Today.** `trips(from:to:)` gives one option per variant, fewest stops first (`BoardingFirstTrips.swift:103-135`). `TripApproach` orders by the nearest bus's along-route distance and the first row is badged "가장 가까이 있어요". Walk distance (`NearbyStops`) and approach are never combined. `DECISIONS.md:233` still says "가장 빨리 와요".

**Rider problem.** Two buses go there; the app says which bus is nearest but not which trip is the better choice, or why.

**Definitions.**

- *Shortest* is a property of the trip alone: fewest stops between boarding and destination; ties by along-route chord distance (when every stop has coordinates), then route number order.
- *Best* is an ordering of direct trips by evidence, lexicographic, never a score and never a time:
  1. a trip with an observed bus approaching within the 12-stop horizon, read less than 90 s ago, before one without;
  2. among those, the nearer bus (the existing `TripApproach` rule);
  3. then the shorter ride;
  4. then route number order.
  A trip is *also marked* shortest when it is. Each trip carries reasons, each tagged with its kind: `observed` (bus position, with its age), `scheduled` (a timetable fact at the route's origin, shown as "시간표상", never as a running bus), `fixed` (ride length). Walking distance to the boarding stop is a reason of kind `estimate` when the rider chose the stop through "내 근처"; it is not part of the order, because the rider has already chosen the stop on this screen.
- A stale read (≥ 90 s) drops rule 1 and 2 entirely: the order falls back to shortest, and no trip is marked best.

**Measure.** For every pair of boarding and destination places in a fixed sample of the committed catalog, the policy returns a total order that is stable under permutation of its input and under a re-read with the same positions (property tests). In the app: the first row states at most two reasons, each with its kind visible.

**Decisions.** The policy is `TripRanking` in `packages/transit-core`, Foundation only, tests first. No ETA, no minutes for a bus. Timetable reasons are limited to what NightGuard already answers per route number (last scheduled departure passed, or before first departure), fetched only for the routes on screen and only as a caution line; a "next departure at your stop" is not derivable (§2). *Rejected:* a weighted score (weights would be invented); converting stops or metres to minutes (an unauthorised prediction). Transfers are an owner decision (§5); until then only direct trips.

**PRs.** B1 `TripRanking` and tests; `DECISIONS.md` wording. B2 the trip list reads `TripRanking` and shows reasons by kind.

### C. Less work to confirm the bus

**Today.** One tap confirms (`VehicleCheckView.swift:131-137`). The card leads with the route badge and position, but its largest element is the masked plate (`.largeTitle .heavy`). The list is replaced every 10 s in the server's nearest-first order. A bus one stop past the boarding stop is in the list but reads "위치 확인 중" because `stopsPast` is decoded and never mapped (`LiveSessionInterpreter.swift:45`). Direction is not on the card. "다시 타기" shows nothing while the stop list loads (`TapsoAppModel.swift:1626-1647`).

**Rider problem.** The rider is asked to match four digits on a moving bus when "the 202 that is two stops away" is what they can actually see.

**Measure.** On the vehicle check: position is the largest text on the card and the plate is secondary (snapshot); a card never changes place between two reads unless a bus enters or leaves (unit test on the ordering function); a just-departed bus says so. Tap count stays 1.

**Decisions.**

- *Position first, plate as the tie-breaker.* The card's headline becomes "N정거장 전" / "정류장에 도착" / "방금 지나갔어요", with route and terminus above it; the plate moves to a caption line and is emphasised only when two cards share the same position.
- *Stable order.* The first read fixes the order; later reads update cards in place, append new buses at the end and remove gone ones. The ordering lives in the core (`VehicleCheck`) so it is testable. A rider can pull to re-sort.
- *One bus is still a question.* A single candidate keeps the `choose` stage and one tap; no wording that suggests TAPSO picked it (`READY_FOR_SHADOW` forbids a suggestion, `DECISIONS.md` 2026-10-02).
- *Saved rides* already remember variant, boarding and destination; the change is feedback while the stop list loads.
- *Issue #74 (CA-5).* At the commit instant the hidden bus is not in the feed, so no rule that reads one snapshot can see it; the two rules that remove all 23 wrong commits cost 13.4 % of correct ones and were judged fitted. The work here is an investigation with a stated exit: (1) refresh the gate evidence so CA-5 reads FAIL or PASS rather than `MISSING`; (2) evaluate, on `late_appearance_s_minus_1/2/3` together and on the clean families, a rule that is not a window change, namely withholding while the session's own history shows the feed gaining a bus nearer the stop than any it listed before (a late appearance already seen in this session); (3) ship only if wrong commits are 0 on all three families with correct-commit loss stated, and claim it only through the `matcher-evidence` workflow. The gate's criteria are not edited. If no rule qualifies, CA-5 stays FAIL and the document says why.

**PRs.** C1 vehicle check card, stable order, `stopsPast`, retry gaps of U-08, ride-again feedback. C2 matcher investigation for #74 (server only, evidence through the workflow).

### D. Dynamic Island and Lock Screen

**Today.** See U-03, U-04, U-10 above. While waiting, every surface shows "N정거장 전" from `stopsBeforeBoarding`; delayed and offline drop the number from the compact pill while the Lock Screen and minimal keep a dimmed one. System-stale (120 s) and server-delayed look identical, which is intended: both mean the count is old. Live Activity snapshots are dark only, at default size; waiting is covered only in the minimal. The return countdown ignores the journey language.

**Rider problem.** A glance at the island cannot tell "2 stops, seen now" from "2 stops, a guess" from "2 stops, two minutes ago".

**Measure.** For each of riding-live, riding-estimated, waiting, delayed, offline, lost: the four surfaces agree on (count shown or withheld, estimate marker, colour role), asserted by a table test over one presentation value; snapshots in Korean and English at default size and AX5, light and dark; no truncated numeral in the 26 pt minimal with a two-digit count, with and without the music mock.

**Decisions.**

- *One presentation value for the count.* The core gives each surface `CountPresentation` (value, kind: live / estimated / lastKnown / withheld, unit: stops left / stops before boarding). Surfaces render it; none adds "~" or dims on its own. Estimated is "~N" in the muted role everywhere, including the Lock Screen, the app hero and VoiceOver ("예상 N정거장").
- *Three old-data states stay three.* Delayed keeps a dimmed last-known count with the clock glyph; offline withholds the count in the island and keeps it dimmed on the Lock Screen with `wifi.slash`; lost shows the search glyph and no count. The compact pill for delayed gains the dimmed count so the island and the Lock Screen agree.
- *Type scales within the system's limits.* Lock Screen and expanded text use scaled metrics capped so the layout holds at AX5; compact and minimal stay fixed, because the system fixes those regions' size (`ASSUMED` from Apple's ActivityKit layout guidance; to be confirmed against the documentation in the PR). Fixed sizes that remain are listed with the reason.
- *The return countdown takes the journey language* (`TapsoReturnAttributes.language`, optional so an older activity still decodes).

**PRs.** D1 `CountPresentation`, estimate and old-data states on every surface, return-countdown language. D2 type scaling and the snapshot matrix; differences from the Figma board `05 Live Activity · Dynamic Island` are recorded here, not silently adopted.

### E. Everyday usefulness

**Today.** First launch to a confirmed ride, destination first: 5 taps plus typing over 5 screens (Home → destination search → boarding stop → trips → vehicle check). "다시 타기": 2 taps (1 from a control). Counted from the code at `abf2fee`, not on a device.

**Measure.** Taps and screens for the two flows, recounted after each PR and reported in §7.

**Decisions.**

- *Skip a screen that has one answer.* When exactly one boarding place reaches the destination, or exactly one trip leaves the chosen stop, the step is skipped and shown as a line the rider can tap to change. The vehicle check is never skipped.
- U-06: `LastBus.minutes` accepts the timetable's 24:xx–29:xx as next-day times, as `TimetableClock` already does.
- U-12: catalog work moves out of `body` into the model, computed when its inputs change.
- The snapshot size filter (`SnapshotEvidenceTests`) names screens it never receives; fix the filter rather than the names.
- Beta feedback: the owner reads `/operator/feedback`; the token is never asked for here. Items the owner passes on are added to this strand.

**PRs.** E1 U-06, U-12 (trip list), single-answer skips, snapshot filter, tap count.

### F. A ride that does not flicker (added 2026-12-02, owner's device report)

**Report.** With the Beta build on the owner's iPhone, "the signal keeps cutting out" during use. Which line was on screen is not recorded yet; no ride trace has been read (`UNVERIFIED` cause).

**Today (code read).** No visible state had a threshold: one failed request of the offline class (`networkConnectionLost`, `cannotConnectToHost`: ordinary during a cell handover) set `ride.isOffline` at once (`TapsoAppModel.swift:2234`); a count was fresh for 30 s (`FreshnessPolicy.conservativeDefault`) against a 15 s cadence and a 20 s request timeout, so one slow or failed read read as "위치가 늦어요"; the vehicle check emptied its list on every failure, passing or not. On the server a confirmed bus missing from one snapshot answers `degraded` at once, by a deliberate test (`confirmedRideProgression.test.ts:192`).

**Measure.** One dropped request on a usable network changes nothing on screen; two in a row, or the system reporting no path, says "연결 끊김". A count is never shown as current past 45 s, never as anything but stale past 120 s (unit tests on `RideConnectionPolicy`). On a device: the ride trace of one real ride, counting transitions into delayed and offline.

**Decisions.**

- `RideConnectionPolicy` in the core: a 45 s fresh window for a confirmed ride (two far cadences plus a retry, `ASSUMED`), offline only after two offline-class failures in a row or when `NWPathMonitor` reports no path, and a 30 s grace for the vehicle-check list after its last good read. The stale bound (120 s) and the Live Activity's stale date are unchanged, so silence still shows.
- *Rejected for now:* a server grace for a confirmed bus missing from one snapshot. It was built and reverted the same day: it contradicts a test that states the present rule, changes the committed cross-language session fixtures, and how often a row goes missing on a real ride is not measured. It needs the trace first.
- The rider web app (`apps/web/src/rider/core/rideController.ts:230`) has the same single-failure offline rule; it follows once the native rule has device evidence.

**PR.** F1 `RideConnectionPolicy` and its use in the ride and the vehicle check.

### G. Home and the last bus (added 2026-12-02, owner's request)

**Request.** Register home once; be warned before the last bus home leaves, with a countdown.

**Today.** No saved place exists. The "돌아갈 시간" countdown (`ReturnReminderClient`, `TapsoReturnAttributes`) is built but never starts in Jeju: its rows read TAGO's service hours, and TAGO publishes none for Jeju (`KNOWN_ISSUES.md`). The official timetables answer per route number and direction string, at the route's starting stop: 232 route numbers have a last departure in the table, 20 of them with a stated day type (the rest are `unknown` for "tonight", with the table's last time as a dated fact). No table can be joined to a catalog variant, and none gives a time at the rider's stop. The only local notification today is `StopNudgeController`'s immediate one.

**Rider problem.** Out in the evening, the rider has to work out alone when the last bus home is.

**Measure.** From a place and a saved home, the core returns, per direct route, the timetable's last departure with its kind and its limits stated, or says it cannot; a warning is scheduled only from a table that claims today. Unit tests over fixtures of each NightGuard status.

**Decisions.**

- *Home is one saved stop place, kept on the phone only* (owner decision, 2026-12-02, by this request). It is a place the rider typed, not a tracked location; nothing is sent to the server. Recorded in `DECISIONS.md` with the PR.
- *Where the rider is comes from the rider or the ride*, never from tracking: the stop they just got off at, a stop they pick, or one "내 근처" sample.
- *The time is the timetable's last departure from the route's starting stop, and the screen says so.* The warning is therefore early by an unknown travel time from the origin to the rider's stop, which is the safe direction to be wrong in only if the rider reads it as "be at the stop by then at the latest, earlier is unknown"; the copy says "시간표상 막차 HH:MM 기점 출발" and never "막차가 HH:MM에 와요". Where a route number has several directions that cannot be told apart for this trip, the earliest last departure among them is used.
- *A warning needs a table that claims today.* `unknown` and `uncertain` rows show the table's time as a dated fact and schedule nothing.
- *Countdown* reuses the return Live Activity (5 min to 8 h window, unchanged); *warning* is a local notification at a lead the rider chooses (default 30 min, `ASSUMED`), scheduled on the phone, cancelled when the rider starts a ride home.
- *Rejected:* geofencing home to guess the rider is out (background location for a convenience); estimating the bus's time at the rider's stop from stop counts (an invented time).

**PRs.** G1 core: `HomeReturn` (saved home, direct routes home, last-departure advice from NightGuard answers), tests first. G2 app: home registration, the "집으로 막차" card, notification and countdown.

## 4. Order of work

Docs (this plan, the `DECISIONS.md` wording) → B1 → F1 → B2 → G1 → G2 → A1 → C1 → D1 → E1 → A2 → D2 → C2. F and G moved ahead of the rest on 2026-12-02: they are what the owner met on a device. Core-only changes first, because they are verified by `swift test` without spending a full iOS test run; disk is the constraint on this machine (11 GB free at start).

## 5. Owner decisions (nothing below is done without one)

1. Automatic bus confirmation (`TRANSIT_AUTOMATIC_MATCHING_ENABLED`, bounded automation and above).
2. Transfers in the product.
3. Paid Apple Developer account, APNs key, TestFlight.
4. Production server settings; any paid external service.
5. The app-wide control tint (mint today).

## 6. Reproduction

`AGENTS.md` → Verification, in order, with `iPhone 17` as the simulator. Snapshots: `TEST_RUNNER_TAPSO_SNAPSHOT_DIR=<dir> xcodebuild test -testLanguage ko` (and `en`).

## 7. Progress

- 2026-12-01: plan written from a code read of `abf2fee`. Baseline tap count: destination first 5 taps + typing, 5 screens; ride again 2 taps. Nothing built yet.

- 2026-12-02: B1 `TripRanking` written test-first (branch `feat/trip-ranking`; `swift test` 390 passed). Owner's device report added strands F and G. F1 written (branch `fix/ride-signal-grace`); a server-side grace was tried and reverted (see F).

- 2026-12-02 (later): pull requests opened, all draft, each on its own branch from `main`:

  | PR | Strand | What | Local evidence |
  |---|---|---|---|
  | #234 | F1 | `RideConnectionPolicy` | core 386, iOS 141 (3 skipped) |
  | #235 | B1 + B2 | `TripRanking`; the trip list says its order | core 390, iOS 141, web 260 |
  | #236 | G1 + G2 | `HomeReturn`; home row, last-bus card, warning, countdown | core 391, iOS 147, snapshots |
  | #237 | A1 | `StopNameRomanizer`, `StopFacilityGlossary`, `latinSearch` | core 390, iOS 141 |
  | #238 | C1 | position-first card, stable order, `stopsPast`, retry gaps, ride-again feedback | core 389, iOS 141, web 260, snapshot |
  | #239 | D1 | `RideCountDisplay` on every surface; return countdown language | core 388, iOS 143, snapshots |
  | #240 | A2 | Vision languages by rider language; "직선거리" on walk lines | core 384, iOS 141, web 260 |

  The branches overlap in `TapsoAppModel.swift`, `BoardingFirstViews.swift` and the string tables: #234, #235 and #236 merged cleanly together (the device build of 2026-12-02); the others have not been merged with them.

- Device, 2026-12-02: a Beta build of #234 + #235 + #236 (local branch `device/v5-combined`, not pushed) installed and launched on the owner's iPhone 15. No ride yet (`UNVERIFIED`).

- Not done, with the reason:
  - **E1.** The snapshot size filter was not broken (it renders `10-check-proposed` at three sizes); the audit claim was wrong. Skipping a single-answer step was dropped: exactly one boarding place is rare, and skipping the trip list would hide bus positions and the last-bus card. U-06 (`LastBus.minutes` at 24:xx) reads TAGO service hours, which Jeju does not have, so it changes nothing a rider sees. Tap counts are unchanged: 5 taps and typing destination-first, 2 for ride again. U-12's catalog work in `body` remains.
  - **D2.** Type scaling on the Live Activity (U-10) and the ko/en, default/AX5, light/dark snapshot matrix. Needs Apple's ActivityKit layout limits read first.
  - **C2.** Issue #74. Needs the private raw streams through the `matcher-evidence` workflow; nothing was run.
  - The compact pill for a delayed ride still withholds the count while the Lock Screen and the minimal show it dimmed.

- 2026-12-02 (evening): D2, C2 and the server half of F.
  - **#241 (D2)**, on top of #239: the Lock Screen measured 185 pt at the default text size with two-line copy and 367 pt at AX5 against the system's 160 pt ("The system may truncate a Live Activity if its height exceeds 160 points", Apple, read 2026-12-02). It now drops the detail's second line, then the rail, then the detail, and text follows the rider's size up to `accessibility2`. `LiveActivityHeightTests`: nine moments, four languages, twelve sizes. iOS 146 in ko and in en; 15 new Lock Screen snapshots per language. The expanded island's height was not measured; the Figma board was not compared.
  - **#242 (C2)**, documents only: issue #74 is not fixed. On the real base that failed, s-1 gives 49 wrong commits and s-3 gives 2 beside the known 23 of s-2; a 3-stop window leaves 24, a 2-stop window none at −31.2 % of correct commits and still fitted. The feed's real absence rate is now measured (`docs/validation/FEED_ABSENCE_2026-12-02.md`). What remains is a decision on what CA-5 must hold against, which is the owner's.
  - **#243 (F2)**: with that absence rate (1.5 % of direct snapshots, 97.6 % for exactly one), the server grace rejected earlier in this plan is justified and built: a confirmed bus missing from one snapshot keeps its step for 30 s. API 1079, core 383, web 260. It changes production behaviour on merge.
  - Device: the Beta build installed on 2026-12-02 holds #234 to #240. It does not hold #241 or #243 (#243 is server-side).

Exact next action: the owner rides once with the combined build and reports which line appears when the signal drops; the owner decides on #243 (server behaviour) and on CA-5's criterion (#242).
