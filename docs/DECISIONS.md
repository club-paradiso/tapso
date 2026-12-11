# Architecture decisions

## Destination search runs on a reviewed catalog file, on the phone (2026-10-03)

**Decision:** every Jeju route variant and its ordered stops are built by a pipeline (`scripts/catalog/build-jeju-catalog.ts`, GitHub Actions, reviewed data PR) into one versioned file the API serves as-is (`GET /v1/catalog`, ETag = content version); the app caches it and searches locally. Identity stays the provider's: one variant per route ID, one stop per stop ID; only a compass marker is dropped to group two poles of one place. A destination chosen in the catalog is re-checked against the server's current stop list before boarding is offered. *Rejected:* a stop-search endpoint per keystroke (latency, quota, fails with TAGO); collapsing "202" and "202-1" or a route's directions into one choice. See `exec-plans/JEJU_PRODUCTION_V1.md`.

## Official timetables are served only where the file agrees with itself (2026-10-03)

**Decision:** parser v3 reads the BIS workbooks by format family and fails closed; a service whose summary disagrees with its trips, whose times run backwards, or whose sheets differ is `source_conflict` and never served. "Today" is claimed only where the table's own day label covers the date under the Korean holiday calendar; "휴일" never decides an ordinary Saturday; tables with no day type are shown as such. *Rejected:* correcting typos, interpolating between timepoints, treating holidays as Sundays without a label saying so.

## Native SwiftUI client

**Decision:** SwiftUI + ActivityKit + WidgetKit. Dynamic Island is central and a wrapper framework adds no value.

## iOS 17 minimum

**Decision:** target iOS 17. ActivityKit began on iOS 16.1, but iOS 17 provides a stable modern baseline for the chosen SwiftUI APIs and avoids maintaining a short-lived iOS 16 compatibility branch. No beta-only iOS 26 API is required.

## Framework-independent Swift core

**Decision:** keep matching, route progress, freshness, and transitions in a Swift package with Foundation only. Views and ActivityKit are adapters.

## XcodeGen plus checked-in project

**Decision:** `project.yml` is the maintainable source and the generated `.xcodeproj` is retained so the repository opens immediately. Regenerate after target/resource changes.

## TypeScript service without a framework

**Decision:** Node's HTTP and test modules are enough for the first provider boundary. Choose hosting, persistence, queueing, and a web framework only after measuring the credentialed API and pilot load.

## Transit API on its own Vercel project

**Decision:** the transit API deploys from a Vercel project rooted at
`services/api`, separate from the marketing site's project rooted at `apps/web`.

This is the revisit the entry below reserved for the moment the iOS client needs
these endpoints. Everything the functions import already lives under
`services/api`, so the build depends on no cross-root project setting. The TAGO
credential, the function budget, the rollback history, and the deploy cadence of
a public API stay out of the product site's project, and iOS gets a base URL
that is not the marketing domain.

**Decision:** journey sessions persist to Upstash Redis over its REST API, through a hand-written `fetch` client rather than a package.

The entry below rejected "a second hosting provider, a database, or a queue" when four cached reads justified none of them. What justifies one now is narrower: a ride session is per-rider mutable state that must outlive one serverless invocation, which no amount of caching provides. The scope stays small — one key per session, a TTL Redis enforces itself, and no schema to migrate.

The client is roughly sixty lines of `fetch` because Upstash's REST endpoint is an HTTPS POST carrying a JSON command array and a bearer token. `services/api` carries one runtime dependency on purpose; adding a package to build a request body `fetch` already builds would spend supply-chain surface on nothing, and the stub-`fetch` tests are the same either way.

Saves are compare-and-set, executed as a Lua script in one round trip. A plain `SET` would let two instances lose each other's updates and walk a rider backward along the route, which is the failure the coordinator refuses to make locally.

*Rejected:* `@vercel/kv` — the same Upstash underneath, plus Vercel coupling in a service this file deliberately keeps portable.
*Rejected:* `ioredis`/`node-redis` — TCP connection pooling is the wrong shape for serverless invocations.
*Rejected:* a per-session distributed lock. It would also dedupe the duplicate upstream poll, which compare-and-set does not, but it adds a failure mode compare-and-set lacks: a holder that dies blocks the ride until its lease expires. Revisit it with the shared fleet collector, where the duplicate poll is the actual problem being solved.
*Rejected:* last-write-wins. It is the bug.

*Rejected:* co-locating the transit endpoints in `apps/web/api`. It would force
either cross-root imports or moving the transit domain into the marketing app.
*Rejected:* a second hosting provider, a database, or a queue. Four cached reads
justify none of them, and the feature that would need a durable store is
withheld by the freshness gate.

**Decision:** one request handler, two transports. `src/apiRouter.ts` answers
every endpoint over Web `Request`/`Response`; `src/server.ts` and
`services/api/api/**` are transport adapters only. Local and production
behaviour cannot drift because there is only one implementation of it.

## No passenger GPS by default

**Decision:** identify the bus from vehicle observations and ride intent. Optional one-shot location may become supporting evidence, never a hidden continuous tracker.

## Marketing-site backend as co-located Vercel Functions

**Decision:** the waitlist and support endpoints live in `apps/web/api` and
deploy with the marketing site.

`services/api` binds to `127.0.0.1`, declares no dependencies, and has no host,
Dockerfile, or deployment pipeline. Deploying it to serve one public form would
have meant choosing a host, a runtime, a release process, and a CORS boundary
for a feature the existing Vercel project can already serve. Revisit this if the
iOS client ever needs the same endpoints; until then, one deployment is the
smaller system.

That revisit happened once the iOS client needed the transit endpoints; see
*Transit API on its own Vercel project* above. The waitlist and support
endpoints stay where they are.

The handlers use the Web Handler signature (`export async function POST(request:
Request)`), which gives exact raw-body access for webhook verification and lets
every endpoint be unit-tested with a plain `Request`.

## No SDKs at the marketing-site provider boundaries

**Decision:** reach Supabase through PostgREST and Resend through its REST API
with `fetch`.

Four HTTP calls do not justify two SDKs and their transitive trees, and
injecting `fetch` makes each boundary testable without a network. This matches
`services/api`, which also ships zero dependencies.

## Toss Payments for KRW support

**Decision:** implement support payment behind a `SupportPaymentProvider`
interface with a Toss Payments adapter, and keep it disabled until a merchant
account exists.

Toss covers the Korean payment methods TAPSO's riders actually use; Stripe does
not. Toss sends no signature on `PAYMENT_STATUS_CHANGED`, so the webhook handler
treats the request body as a notification and re-reads the payment from the Toss
API before recording anything. The amount is whatever the server stored when the
intent was created; a value supplied by the browser is only ever compared.

## Directed route progress replaces symmetric stop distance (2026-09-29)

**Decision:** the backend matcher is `directed-route-progress-v1`
(`services/api/src/matching.ts`). A waiting rider's bus is selected only from
one to four stops *before* the boarding stop; a bus at the stop or one past it
blocks every selection; a departed bus is never selected.

Passive Shadow v3 showed the symmetric term `20 − 5·|seq − S|` committing to
buses that had already left the rider's stop in 268 blind live cases. Tuning
its thresholds could not fix a term that cannot tell the two directions apart.
The blocking zone is convention-agnostic because TAGO's `nodeord` semantics are
unverified: under every reading, a bus reporting S or S + 1 may be dwelling at
the stop, and one reporting S may have left. Measuring the convention could
only ever relax coverage, never safety, so the rule does not depend on it. The
old policy is kept verbatim in `matchingLegacy.ts` for comparison; nothing that
serves a rider may import it.

## Session memory instead of commit-on-crossing (2026-09-29)

**Decision:** once any bus has been seen at, or crossing, the boarding stop
during a waiting session — or lost from view while it could have reached it —
no bus is automatically selected for the rest of that session
(`PassageMemory`, finding F4).

Found by the old-versus-new migration on synthetic data: the rider's own bus
reached the stop before its cadence was fresh, so it was (correctly) never
selected, and the bus behind it then became the "leading approaching vehicle".
Committing to whichever bus crosses the stop was rejected: it selects a
departed vehicle with no independent evidence that the rider boarded it.

## Rider state is the rider's declaration (2026-09-29)

**Decision:** `riderState` (`waiting_at_stop` by default, or `on_board`) is
input from the rider, with a separate rule for each; replays take it from the
capture's start declaration (a `boarded` marker at the first snapshot), never
from which vehicle the rider was on.

The default is the rule whose mistake is harmless: a rider who is really
aboard gets a confirmation prompt, while treating a waiting rider as aboard
would admit departed buses.

## A readiness gate replaces the thirty-ride count (2026-09-29)

**Decision:** automatic matching is governed by release gate
`matcher-passive-safety-v4` (`services/api/src/matcherSafetyGate.ts`), which
awards one of five readiness levels from machine-produced evidence. The
configuration refuses `TRANSIT_AUTOMATIC_MATCHING_ENABLED=true` below
`READY_FOR_BOUNDED_AUTOMATION`, and CI fails if the readiness the code claims
differs from the one the committed gate result awards.

The legacy campaigns (`broad-real-mode-30-boardings-v1`,
`beta-matcher-30-boardings-v2`) stay as historical definitions with their real
count of zero. Their risks are decomposed in
`docs/validation/EVIDENCE_SUBSTITUTION_MATRIX.md`. Minimum sample sizes rest on
the rule of three at the vehicle-trajectory level, with product tolerances
stated as choices (5 % for a suggestion the rider confirms, 1 % for an
unconfirmed commit), and were not fitted to existing evidence.

## Confirmation-assisted, not automatic, is the product target (2026-09-29)

**Decision:** the strongest level TAPSO aims for without new human evidence is
`READY_FOR_CONFIRMATION_ASSISTED`: the matcher may suggest, the rider's tap
commits.

Two facts no passive evidence can establish — how far the provider lags the
physical stop, and whether riders board the first bus to arrive — both matter
only if the product commits without the rider. Designing them out of the
safety path is sound; asking people to ride buses to measure them is not
necessary for the shipped behaviour.

## One ride-guidance model for every surface (2026-09-30)

**Decision:** `RideGuidancePolicy` in the Swift core maps a `RideSignal` (phase, remaining stops, freshness, destination passed, offline) to one `RideGuidance`: moment, vehicle identity and data freshness as separate signals, milestone, haptic, colour role, symbol, recovery action, copy keys and relevance. The app, the Lock Screen and every Dynamic Island region read it; none decides on its own.

The V1 app and Live Activity each had their own switch over the phase, and they already disagreed: a passed destination was presented and alerted as an arrival (`archive/product/UX_AUDIT_V2.md` P0-1). The policy keeps every V1 fail-closed rule and its tests, and adds `passedDestination`, `vehicleLost` and `offline` as distinct quiet moments. Journey state machine, session and progress semantics are unchanged; the matcher is not involved.

## Destination-first setup, rider-confirmed bus (2026-09-30)

**Decision:** setup asks where the rider gets off, then which bus (only when two directions reach the stop), then the boarding stop — never a trip origin. A bus is selected only by the rider's confirmation of a proposal, in the synthetic demo as in real journey sessions (shadow mode), because automatic selection is withheld below `READY_FOR_BOUNDED_AUTOMATION`. Two or more proposals are always a question.

## Product V2 runs on synthetic data until the app has a server path (2026-09-30)

**Decision:** the app keeps making no network request. Search, proposals and rides come from `DemoCatalog` and `DemoRideScript`, labelled synthetic in code and on Home. `services/api/test/crossLanguageAuthority.test.ts` stays as it is; the Swift `VehicleMatchingEngine` still ranks only the sample ride's demo fixture.

## The app reaches TAPSO's API through one client, and the server still decides (2026-10-01)

**Decision:** Product V3 connects the app to journey sessions (`docs/product/LIVE_JOURNEY_V3.md`). It supersedes the entry above for live rides only; the demo keeps its synthetic catalogue and scripts. Every network API lives in `apps/ios/TapsoApp/TapsoAPIClient.swift`, which addresses only `https://tapso-api.vercel.app` through documented endpoints and never names a Swift matcher type. The server's `directed-route-progress-v1` ranks in shadow mode and the rider's tap selects; the app translates the server's session into the surfaces it already has (`LiveSessionInterpreter`), and never re-derives freshness from a timestamp, because TAGO publishes none. `services/api/test/crossLanguageAuthority.test.ts` now enforces those rules instead of "no network": a network API in any other Swift file, another host, an undocumented path, or a matcher type in the client fails CI, and the Swift `VehicleMatchingEngine` is still called only by `startDemo` with demo fixtures. *Rejected:* calling TAGO from the phone (the credential must stay server-side) and porting the matcher to Swift (it would have to pass `fixtures/transit/directed-matcher-invariants.json` first, for no product gain).

## CI builds the iOS app and publishes snapshot evidence (2026-09-30)

**Decision:** a macOS `ios` job builds the committed project, runs the app and Live Activity tests, renders every Product V2 screen and ride surface in Korean and English, and checks XcodeGen membership parity. The committed `.xcodeproj` is kept in step by `scripts/ios/sync_xcodeproj.py` so it can be updated without a Mac. The job runs with `contents: read` and no persisted credentials; its only output is the artifact `ios-snapshot-evidence`. A branch-publishing job (`ci-evidence/<branch>`) was tried during Product V2 review and removed: it held a write token while installing an unpinned package from the network, and the artifact is the canonical evidence.

## The production session namespace belongs to production alone (2026-10-01)

**Decision:** the API decides at boot whether a deployment may serve journey sessions from its Redis namespace. A deployment with `VERCEL_ENV=production` serves them only from `tapso:prod:journey-session:`; no other deployment or process may use that namespace; the `verify` namespace is never served. A violation disables sessions with the reason in `/health` and in the `503`, rather than failing the boot, because the read endpoints have nothing to do with it.

Production and preview share one Upstash database (`archive/exec-plans/DURABLE_JOURNEY_SESSIONS.md`), so a namespace typo is the one mistake that would mix test rides into real ones or the reverse. `/health` now reports the namespace's category (`sessions.namespace`), never the prefix, so the rule can be checked from outside: the scheduled and post-deploy smokes fail a production deployment that reports any other category.

## Ending a ride deletes its session (2026-10-01)

**Decision:** `DELETE /v1/sessions/:id` deletes the row. A finished ride stops costing provider reads (journey sessions read TAGO uncached), its stop history stops existing, and a post-deploy check can leave production as it found it. The session id stays the only credential, as for reading and confirming: a UUID that only the rider's device holds.

## A shared place stays on the phone and only suggests where to get off (2026-10-01)

**Decision:** map hand-off V3 (`product/MAP_HANDOFF_V3.md`) parses shared content in the Swift core with no network request, keeps one parsed place in the App Group `group.com.lucanomics.tapso` for at most 30 minutes, and lets it reach a ride only through a setup that started from the import screen. Stops near the place are suggestions computed from two real coordinates (TAGO's and the map app's), never from synthetic ones, and the rider still chooses both the stop and the bus. *Rejected:* resolving `kko.to` / `naver.me` links (a network fetch on the phone and undocumented scraping); sending the place to the server for a stop search (no documented, authorized endpoint yet, and the place is not needed there); opening the app from the share extension (iOS supports `NSExtensionContext.open` only for Today and iMessage extensions, `VERIFIED`).


## Below confirmation-assisted readiness the rider identifies the bus from raw positions (2026-10-02, issue #80)

**Decision:** the readiness boundary is enforced in code. `vehicleChoicePresentation` (`services/api/src/journeySession.ts`) derives each session's `vehicleChoice.presentation` from `DEMONSTRATED_MATCHING_READINESS`: `rider_identifies` below `READY_FOR_CONFIRMATION_ASSISTED`, `matcher_suggestion` from it up. At `rider_identifies` the list is `riderVisibleVehicles`: the latest provider read's buses of the exact route variant, minus any two or more stops past the stop (waiting rider), ordered by stop count to the stop, then vehicle id, at most eight. It reads no matcher score, cadence verdict, passage memory, remembered position or approach window; a test gives the same final snapshot to a fresh session and to one with matcher history and requires the same list. The app (`LiveSessionInterpreter`) builds the vehicle step from `vehicleChoice` and shows `choose` for any count, never `proposed`; a missing or unknown presentation reads as `rider_identifies`. `candidates` and `shadowSelection` stay in the payload for evaluation and tooling. Confirmation is unchanged: any bus in the current snapshot, by the rider's tap.

This is option 2 of issue #80 (the approach of the closed #77), applied on the server so it costs no extra provider read and both languages read one field. *Rejected:* ruling that the confirmation list is not matcher output (option 1). It is filtered by the matcher's approach window, and the single-bus copy "이 버스로 보여요" read as the matcher's pick, which `READY_FOR_SHADOW` forbids. Ordering by position is allowed: it is what a rider at the stop sees, and it leaves the bus at the stop, which the matcher never selects, first.

## Variants that share one stop list under two route IDs stay separate (2026-10-03)

**Decision:** the first catalog build (`794f3bcb831d783e`) lists 32 stop lists twice under one number with two provider route IDs (e.g. 202 `JEB405320213` and `JEB405320237`). Live positions are read per route ID, so the two are kept as separate variants: `DestinationSearchIndex.routeOptions(to:)` numbers same-ended variants no stop tells apart (`DestinationRouteOption.twin`, in route ID order), the route choice screen labels them "같은 정류장을 도는 별도 운행 n/m" and tells the rider to come back and choose the other if their bus does not appear, and the readiness audit warns on both. *Rejected:* merging them (the session would read one route ID and miss the other's buses); hiding one (no source says which runs); reading both IDs in one session (doubles provider reads and changes the server's matching input, which this slice does not touch).

## 2026-10-06: Route choice is boarding-first

**Context:** on a device, the destination-first route screen ("어떤 버스를 탈까요?") listed every variant reaching the destination by terminus and origin ("신사동 방면 · 한라병원 출발 · 1곳에서 탈 수 있어요"), before the rider had said where they board. The owner found it very hard to use.

**Decision:** setup goes destination → **어디서 타요?** (only stops from which a variant reaches the destination later on its list: search, 최근 탄 곳, an optional one-shot "내 근처") → **the buses from there to there** (`DestinationSearchIndex.trips(from:to:)`: one option per variant, the shortest ride on a loop). Each bus shows its ride length and where its nearest bus is now (`/v1/vehicles`, `StopNudge.nearestStopsAway`). The list is sorted nearest bus first (along-route distance, never a time), and the first is marked 가장 가까이 있어요; the wording was "가장 빨리 와요" until the order was understood to be distance, not arrival (corrected 2026-12-01). Choosing one loads the server's current stop list and, when it confirms both ends at the same sequences, goes straight to the vehicle check.

Twins (the decision above) stay separate and are labelled "같은 길을 도는 별도 운행 n/m". The live column usually shows which of the two has a bus.

*Rejected:*
- keeping the variant list and adding live data to it (the rider still has to read origins and termini);
- ordering boarding stops by location by default (location stays optional: "내 근처" is a button, and one sample is never kept or sent).

## 2026-12-02: Home is a saved stop, and the last bus home is the timetable's origin departure

**Context:** after using the Beta build on a device, the owner asked that a registered home give a last-bus warning and a countdown. The only last-bus time for Jeju is the official timetable's last departure from a route's starting stop, per route number and direction; no table gives a time at the rider's stop, TAGO publishes no Jeju service day, and no table joins to a catalog variant.

**Decision:** home is one catalog stop place by name, kept on the phone (`SavedHome`, `tapso.home.v1`). "집으로 가기" makes it the destination of the ordinary boarding-first flow, and the trips screen then shows `HomeLastBusCard`: of the routes on screen whose table claims today with a departure still ahead, the latest (`HomeReturn.lastChance`), worded "시간표상 막차 HH:MM 기점 출발" with the stop it is measured at. A direction is taken only when exactly one ends at the trip's terminus by name; otherwise the earliest last departure among the candidates is used and the card says so. A table that does not claim today (no day type, uncertain, conditional) shows no time as tonight's and schedules nothing. The warning is a local notification a rider-chosen lead before that departure (default 30 minutes, `ASSUMED`); the countdown is the existing return Live Activity, to the departure less the safe-return margin, inside its 5-minute to 8-hour window.

*Rejected:*
- a geofence on home to notice the rider is out (background location for a convenience; the rider says where they are by choosing the boarding stop);
- a time at the rider's stop from stop counts or distance (an invented time);
- treating an undated table as today's (85 % of tables state no day type; a warning from one would be a guess).

## 2026-12-02: A confirmed bus missing from one snapshot keeps its step for 30 s

**Context:** on a device the ride "kept losing signal". The server answered `degraded` the first time a rider-confirmed bus was missing from a provider read, and the app draws that as "위치가 늦어요". Measured on every retained passive window (`validation/FEED_ABSENCE_2026-12-02.md`, `OBSERVED`): a tracked bus is missing from 1.5 % of direct-TAGO snapshots, 97.6 % of those absences last exactly one snapshot, and none lasted 60 s. At a 15 s cadence that is about one false "late" per twenty-minute ride.

**Decision:** for an explicitly confirmed ride whose last accepted evidence is at most `providerFailureGraceMs` (30 s) old, a read that answers without the bus keeps the ride on its last step with trust `live`, exactly as a failed read already does (`absorbProviderFailure`). The evidence time is not refreshed, so the client still ages the count (fresh 45 s, stale 120 s); nothing advances; the bus is never replaced. Past 30 s the answer is `degraded` as before, and `lost` after 75 s as before.

*Rejected:* a client-side grace that ignores the server's `degraded` (the client would be overruling the authority on the ride's state); lengthening `missingGraceMs` (it bounds when a ride reads as lost, a different question). The test that stated the old rule (`confirmedRideProgression.test.ts`, "a vehicle identity change is never followed") keeps every assertion it had, now at 35 s instead of 15 s, and gains the assertions for the first 30 s.

## 2026-12-02: The marker moves between two stops only from the bus's own GPS point

A rider watching the rail saw 돌이 stand still for a whole stop and then jump. The bus's GPS
point is already in every provider read; measured on 93 running buses it lies at the reported
stop or ahead of it toward the next one for 85
(`docs/validation/BETWEEN_STOPS_POSITION_2026-12-02.md`). The server now publishes the share of
that straight line covered (`progress.towardNextStop`: tenths, at most 0.9, absent when the
point is off the line), and the app places the marker by it.

- It is an observation at the server's receipt time, never dead reckoning: nothing moves the
  marker between two answers, and no clock is involved.
- It changes no count, moment, alert or word. Those stay with the provider's stop order.
- It is drawn only beside a live count of the rider's own ride (`RideBetweenStops.drawable`),
  and within one stop it never goes back.
- Rejected: advancing the marker by elapsed time (an invented position), and using the share
  to say "arriving" before the provider reports the stop (the point's age is unknown).

## 2026-12-02: "Shortest" is the least road, not the fewest stops

The trip list called the trip with the fewest stops shortest. Stops do not compare across
routes (an express's 5 stops can be 20 km), so the claim could point at the longer ride. When
every trip on a list has a road length (stop to stop along its own route, from the catalog's
coordinates) shortest is the least of those, trips within 100 m count as the same length, and
the row says both: "내릴 곳까지 12정거장 · 약 5.4km". If any trip has an unlocated stop the whole
list falls back to stops and says so. The bus's distance from the boarding stop, which the
order was already by, is now printed under "N정거장 전". After "내 근처" the walk to the stop is
stated as a straight-line estimate. None of these is a time, and the screen says the lengths
are a little under the road's.

## 2026-12-02: One change between two buses is in scope; a timed plan is not

Owner decision (2026-12-02): TAPSO may propose a ride with one change. Until now a boarding
place with no direct bus to the destination was simply not listed, and the rider had to plan
elsewhere.

- The search (`TransferSearch.swift`) is the catalog on the phone: two variants that share a
  place, the first from the boarding place, the second on to the destination. The change is at
  one place (the same stop, or the pole of the same name within 300 m); a walk between two
  differently named stops is not searched.
- Itineraries are ordered by the road they ride, one per pair of route numbers. No timetable,
  no waiting time and no arrival time goes into the order or onto the screen, and the screen
  says so.
- The journey is two ordinary rides. The first is a normal ride to the transfer stop, with
  every alert a ride has. When it ends there, the end screen opens the normal trip list from
  the transfer stop, read live, with every bus that goes on, not only the one the plan named.
- The plan between the two rides is two stop names and a route number, kept on the phone for
  six hours.
- Rejected: more than one change (the list grows without a way to rank it honestly), and
  holding the second bus's position during the first ride (it says nothing about a bus that
  will pass an hour later).

This replaces "multi-ride journeys or transfers" in the list of things the app deliberately
does not do (`docs/CURRENT_STATE.md`).

## 2026-12-02: The provider's arrival estimate is shown, as the provider's

Owner decision (2026-12-02): show arrival times. TAPSO still computes none. The trip list now
shows TAGO's own estimate for the boarding stop (`GET /v1/arrivals`, dataset 15098530) as
"예상 약 N분", under the observed position.

- It is drawn in its own grey line with the word 예상, never in the mint of an observed bus,
  and a note says whose number it is and what it does not tell (which bus, when computed).
- It belongs to a trip only by the trip's own variant (`routeId`). A route number is not enough.
- It never orders the list, never marks a trip best, and never reaches the ride screen, the
  Live Activity or an alert: the provider names no vehicle, so it cannot be about the bus a
  rider confirmed.
- It is dropped when the server's read is older than a stale position (90 s), above 90
  minutes, or under any label other than `PROVIDER_ESTIMATE`.
- Rejected: TAPSO's own prediction from distance and speed (no measured basis), and sorting by
  the estimate (it would put an unverified number above an observation).

