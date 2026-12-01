# Web rider product scope (FINAL ASCENT, 2026-11-30)

TAPSO's passenger product on the web: `apps/web`, served at **`/app/`** of the existing web deployment (`https://tapso-nu.vercel.app/app/`). The marketing page at `/` is unchanged and does not link to it. Native iOS release work is deferred; its code is untouched.

## Surfaces and boundaries

| Surface | Where | Audience | Notes |
|---|---|---|---|
| Rider web app | `apps/web/app/index.html`, `apps/web/src/rider/` → `/app/*` | passengers (unlisted beta) | `noindex`; its own CSP, manifest and service worker (scope `/app/`) |
| Marketing site | `apps/web/index.html`, `apps/web/src/` (except `rider/`) → `/` | public | prerendered; untouched |
| Waitlist/support functions | `apps/web/api/*` (5 functions) | public | untouched; no function added |
| Transit API | `services/api` → `tapso-api.vercel.app` | both clients | the rider app is a CORS client; 12-function budget untouched |
| Internal tools | `services/api/public/ride-capture/*` | operator | never linked from the rider app; separate origin |
| Native app | `apps/ios`, `packages/transit-core` | iPhone | `DEFERRED_NATIVE`; the web ports its rules, it does not change them |

Routing: `/app/` home · `/app/search?q=&by=number` · `/app/to/<place>` · `/app/board/<routeId>/<destSeq>?from=<seq>` · `/app/route/<routeNo>[/<routeId>]` · `/app/ride` · `/app/settings`. A path carries only public network facts; the ride credential is never in a URL (`test/riderPlatform.test.ts`).

## What a rider can do

| Capability | Status | How it behaves |
|---|---|---|
| Find the stop to get off at (Korean name, part, initials, spacing-insensitive) | VERIFIED_BROWSER | local search over the API's catalog (`DestinationSearchIndex` port), no request per keystroke |
| Find by a tourist spot name in en/ja/zh | VERIFIED_BROWSER | only the 30 curated guides; always resolves to the official Korean stop name |
| Find by route number; see every variant | VERIFIED_BROWSER | variants never merged; twins numbered; same-stop numbers labelled |
| See route stops, official timetable (dated), NightGuard | VERIFIED_BROWSER (synthetic clock, real bundle) | schedule only, measured at the table's timepoint, never "running" |
| Choose boarding stop; start a ride | VERIFIED_BROWSER | `idempotent-v1`; a double tap or reload never opens a second ride |
| Confirm the physical bus by plate | VERIFIED_BROWSER (synthetic) | rider picks; nothing is preselected (`rider_identifies`) |
| Follow the ride: waiting, riding, prepare, next stop, arrived, passed | VERIFIED_BROWSER (synthetic) | `RideGuidancePolicy` port; milestones only on exact fresh agreement |
| Degraded states: delayed, bus lost, offline, checking | VERIFIED_BROWSER (synthetic) | last-known count dimmed and labelled; no milestone |
| Recover a ride after reload, in a second tab | VERIFIED_BROWSER | the stored ride resumes; another tab follows ending |
| Saved and recent journeys | VERIFIED_BROWSER | this browser only; drift from the catalog is flagged, never re-pointed |
| Offline search after one visit | VERIFIED_BROWSER (Chromium) | service-worker shell + device catalog copy |
| Keep the screen on during a ride | IMPLEMENTED | Screen Wake Lock where the browser has it; the toggle says when it does not |
| Four languages | IMPLEMENTED | ko, en, ja, zh-Hans; shared copy = the iPhone app's tables; web-only copy not native-reviewed |

## What the web does not do (and says so)

| Not available | Why | Where the rider is told |
|---|---|---|
| Guidance while the screen is off, another app is open or the tab is hidden | browsers suspend pages; no verified background path | home notice, ride notice, settings "웹 버전의 한계" |
| Lock Screen / Dynamic Island / push alerts | no Web Push contract for rides; native ActivityKit is iOS-only | same |
| Automatic bus selection | matcher readiness is `READY_FOR_SHADOW` | vehicle step ("탑서는 버스를 혼자 고르지 않아요") |
| Arrival time predictions | no authorised source | none promised |
| Place or address search | `/v1/places` exists but the web flow is not built | search placeholder says "정류장 이름" only |
| Location features | none needed for the flow | no permission is ever requested (browser test) |

## Release posture

Not public. Activation needs, in order: the owner sets `TRANSIT_ALLOWED_ORIGINS=https://tapso-nu.vercel.app` on the API's Production environment (without it every API call fails as `unreachable`, which the app reports), the PRs are reviewed and merged, gates W1–W9 in `docs/validation/WEB_RELEASE_GATES.md` are met, and the owner approves W10 (remove `noindex`, link from the marketing page, revise the marketing guard "the website is not a browser version of TAPSO" in `apps/web/src/content/forbiddenClaims.ts`).
