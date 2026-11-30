# Web release gates (rider web app, `/app/`)

Separate from the native gates in `artifacts/release-gates/jeju-v1.md`, which are not changed by this file and keep their own verdicts (gate 4 tracking: BLOCKED by a physical device; gate 5 background push: BLOCKED by a paid Apple account).

**Declared web release scope:** route and stop information, official timetable and NightGuard (schedule only), and **foreground** ride assistance with rider-confirmed buses. Not in scope and not promised: background or lock-screen alerts, automatic bus selection, arrival predictions, place/address search. If background alerts are ever promised, a new mandatory gate W11 (per-browser background verification, `WEB_PWA_CAPABILITIES.md`) applies first.

Status as of 2026-11-30, branch `feat/final-ascent/web-rider`.

| Gate | Requirement | Evidence now | Status | Remaining blocker | Rider impact if released without it |
|---|---|---|---|---|---|
| W1 Data integrity and freshness | the app uses only the API's reviewed catalog and dated timetable; shows their dates; never presents a schedule as running | catalog decoded with the server's checks; dates shown; NightGuard footnote; production `/health` catalog `c9eacac26d848f6a`, timetable `OFFICIAL_DATED` 2026-11-05 (post-deploy run 46411161210) | PASS (lab) | timetable goes stale after 2027-02-03 (existing native gate warning) | — |
| W2 Search and navigation | stop, initials, tourist and route-number search; variants never merged; back/reload restore screens | 14 catalog parity tests (Swift test cases ported) + browser tests | VERIFIED_BROWSER | production CORS origin (owner) | without CORS the app cannot load the catalog and says "탑서 서버에 연결할 수 없어요" |
| W3 Official route and timetable accuracy | route stops and timetable views are the server's, unmodified | the app renders `/v1/timetables` and `/v1/night-guard` as served; first-bus field check is the native process (`TAPSO_V4_FIRST_BUS_CHECK_2026-11-09.md`, 12/13) | PASS (inherits) | 365 06:00 row `CONFLICTED` (existing) | the conflicted table is withheld, not shown |
| W4 Secure session and foreground ride | idempotent creation, bearer handling, deletion, out-of-order protection, polling policy, failure states | 20 session/guidance unit tests, browser: full ride, double tap (1 ride), reload, two tabs, 401, 410/expiry, outage, offline | VERIFIED_BROWSER (synthetic provider) | owner: `TRANSIT_ALLOWED_ORIGINS`; preview run against the real API with a synthetic-safe route | — |
| W5 PWA, offline, update | scoped worker, offline shell and catalog, update never interrupts a ride | browser tests in Chromium | VERIFIED_BROWSER (Chromium only) | Safari/iOS installed PWA and Android Chrome: `PENDING_DEVICE` | iOS may behave differently offline (storage eviction) |
| W6 Accessibility and languages | WCAG 2.2 AA automated subset, keyboard, dialogs, announcements; four languages with no missing key | axe A/AA on 6 screens light/dark (0 violations); keyboard test; key-completeness and drift tests | VERIFIED_BROWSER (automated + scripted keyboard) | manual VoiceOver/TalkBack pass; native-speaker review of web-only en/ja/zh copy | automated checks do not prove full conformance |
| W7 Browser compatibility and visual QA | 320–1440 px without overflow; reviewed screenshot matrix | 33 reviewed screenshots, `docs/validation/web-qa/README.md` | VERIFIED_BROWSER (Chromium) | WebKit/Firefox not installed here; real iPhone Safari | layout differences on Safari not seen |
| W8 Security, operations, deployment | CSP, headers, no credential in URL/log/cache, function budget, CI | `WEB_SECURITY_ASSESSMENT.md`; platform tests; web project keeps 5 functions, API 12; CI jobs `web`, `web-rider-e2e` | VERIFIED_LOCAL / VERIFIED_CI on PR | legacy URL-id sessions until retirement R4 (`JOURNEY_SESSION_LOGGING.md`); Vercel log retention review (existing) | — |
| W9 Real-world passenger validation | at least 3 foreground rides on real Jeju buses with the web app on a phone, each recorded (route, device, browser, outcome, any wrong or late moment) | none | PENDING_FIELD_EVIDENCE | a person on a bus | unknown real-world behaviour (late feed, wrong stop counts) |
| W10 Public release approval | owner decision; then remove `noindex`, link from the marketing page, revise the marketing guard "the website is not a browser version of TAPSO" | — | BLOCKED_BY_OWNER | owner | — |

## Verdict

**READY FOR INTERNAL WEB TESTING**, once the owner sets `TRANSIT_ALLOWED_ORIGINS` and merges. Not a limited or public beta yet: W4/W5/W7 have no real-API or device evidence, and W9 has none.
