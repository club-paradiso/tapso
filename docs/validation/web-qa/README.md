# Rider web QA evidence

Browser evidence for the rider web app (`apps/web`, `/app/`), produced by `apps/web/e2e/run.mjs --shots=…` on 2026-11-30 and reviewed by eye. "After fix" means a defect was found in an earlier capture of the same screen and corrected before this one. These captures are of the second visual design (signage/timetable direction, after owner feedback that the first one read as generic AI output).

## Evidence level

| What | Level |
|---|---|
| Browser | Chromium 158.0.8127.36 headless, Linux container. **WebKit and Firefox are not installed here** (`BLOCKED_BY_ENVIRONMENT`) |
| iPhone | Chromium device emulation only. Not Safari, not an installed iOS PWA, not a device (`PENDING_DEVICE`) |
| Data | Real catalog, timetable and holiday files; the real API handler and session coordinator; **SYNTHETIC buses** (plates start with `SYN`) on a virtual clock (`services/api/scripts/synthetic-rider-server.ts`) |
| Fonts | jsDelivr is unreachable from this container: captures use system fonts, not Pretendard |
| Result | 27 passed, 0 failed |

## Browser tests

| Scenario | Result |
|---|---|
| first visit: intro, search, no console errors or CSP violations | pass |
| stop search: name, spacing, initials, empty result | pass |
| tourist search in English resolves to official Korean stop names | pass |
| route number search, variants, official timetable and NightGuard | pass |
| place options are grouped by number and collapsed | pass |
| full ride: duplicate start, confirm, waiting, riding, prepare, next, arrived, end | pass |
| double tap on start opens exactly one ride | pass |
| provider outage and recovery: rechecking, never a false alert | pass |
| offline: banner and offline moment; reconnect resumes | pass |
| reload restores the ride; a second tab follows; ending in one ends both | pass |
| an invalid stored credential ends the ride and deletes it (401) | pass |
| an expired session ends the ride | pass |
| corrupted local data never breaks the app | pass |
| saved journeys: recent ride appears, can be saved, re-opens boarding | pass |
| language en: shared copy and layout | pass |
| language ja: shared copy and layout | pass |
| language zh-Hans: shared copy and layout | pass |
| dark appearance | pass |
| keyboard: skip link, visible focus, dialog traps and returns focus | pass |
| axe-core WCAG 2.2 A/AA rules on main screens (automated subset only) | pass |
| ride screen passes axe in light and dark | pass |
| responsive: 320–1440 px without horizontal overflow | pass |
| desktop ride layout (1440) | pass |
| no permission is ever requested (location, notifications) | pass |
| PWA: manifest, service worker scope, offline start with the device catalog | pass |
| PWA update: a waiting worker is announced and never forces a reload during a ride | pass |
| emulated iPhone 15 (Chromium, not WebKit): home and ride render | pass |

## Screenshot registry

| Screen | Viewport | Appearance | Language | Scenario | Visual review |
|---|---|---|---|---|---|
| [Home (first visit)](2026-11-30/home-ko-light-390.png) | 390×844 | light | ko | empty library | OK: question, outlined search field, number link, three plain numbered lines, foreground limit as fine print; no cards |
| [Search results](2026-11-30/search-place-ko-390.png) | 390×844 | light | ko | query 제주 대 | OK: underlined tabs, ruled results |
| [Search empty](2026-11-30/search-empty-ko-390.png) | 390×844 | light | ko | no match | OK: empty state with recovery hint |
| [Search (tourist)](2026-11-30/search-tourist-en-390.png) | 390×844 | light | en | query Seongsan | OK: English spot name resolves to official Korean stop name |
| [Route detail + timetable + NightGuard](2026-11-30/route-365-ko-390.png) | 390×844 | light | ko | route 365, real official timetable bundle | OK after fix: selection ring added to variant rows (selected state was invisible after the redesign) |
| [Route options for a place](2026-11-30/place-options-ko-390.png) | 390×844 | light | ko | 제주대학교 | OK after fixes: grouped and collapsed (was 10,460 px); decorative "내릴 곳" kicker removed |
| [Vehicle confirmation](2026-11-30/ride-check-ko-390.png) | 390×844 | light | ko | SYNTHETIC buses | OK after fix: one filled button; "이 중엔 없어요" and "여정 취소" are text links (an outlined secondary out-weighed the disabled primary) |
| [Ride: bus coming](2026-11-30/ride-waiting-ko-390.png) | 390×844 | light | ko | SYNTHETIC, 2 stops before boarding | OK: destination-sign band, mint bar = live data; stops before boarding, no milestone |
| [Ride: prepare](2026-11-30/ride-prepare-ko-390.png) | 390×844 | light | ko | SYNTHETIC, 2 stops left | OK: amber bar and word |
| [Ride: next stop](2026-11-30/ride-next-ko-390.png) | 390×844 | light | ko | SYNTHETIC, 1 stop left | OK: coral bar and word |
| [Ride: arrived](2026-11-30/ride-arrived-ko-390.png) | 390×844 | light | ko | SYNTHETIC, at destination | OK: arrival, "내렸어요" action |
| [Ride ended + NightGuard](2026-11-30/ride-end-ko-390.png) | 390×844 | light | ko | after the synthetic ride | OK: end screen with NightGuard and timetable as ruled panels |
| [Ride: provider outage](2026-11-30/ride-outage-ko-390.png) | 390×844 | light | ko | SYNTHETIC provider 502 | OK: grey bar, last-known count dimmed; no duplicated state word |
| [Ride: offline](2026-11-30/ride-offline-ko-390.png) | 390×844 | light | ko | browser offline | OK: offline note and moment |
| [Home with saved ride](2026-11-30/home-saved-ko-390.png) | 390×844 | light | ko | one saved journey | OK: saved journey with star toggle |
| [Home](2026-11-30/home-en-light-390.png) | 390×844 | light | en | first visit | OK: English |
| [Home](2026-11-30/home-ja-light-390.png) | 390×844 | light | ja | first visit | OK: Japanese |
| [Home](2026-11-30/home-zh-Hans-light-390.png) | 390×844 | light | zh-Hans | first visit | OK: Simplified Chinese |
| [Route detail](2026-11-30/route-365-ko-dark-390.png) | 390×844 | dark | ko | route 365 | OK: dark; brand mark raised with a hairline (was invisible basalt-on-basalt) |
| [Ride: bus coming](2026-11-30/ride-waiting-ko-dark-390.png) | 390×844 | dark | ko | SYNTHETIC | OK: dark sign band |
| [Home](2026-11-30/home-ko-light-320.png) | 320 | light | ko | layout | OK: layout check, no horizontal overflow |
| [Home](2026-11-30/home-ko-light-375.png) | 375 | light | ko | layout | OK: layout check, no horizontal overflow |
| [Home](2026-11-30/home-ko-light-390.png) | 390 | light | ko | layout | OK: question, outlined search field, number link, three plain numbered lines, foreground limit as fine print; no cards |
| [Home](2026-11-30/home-ko-light-430.png) | 430 | light | ko | layout | OK: layout check, no horizontal overflow |
| [Home](2026-11-30/home-ko-light-768.png) | 768 | light | ko | layout | OK: layout check, no horizontal overflow |
| [Home](2026-11-30/home-ko-light-1024.png) | 1024 | light | ko | layout | OK: layout check, no horizontal overflow |
| [Route detail](2026-11-30/route-365-ko-light-1024.png) | 1024 | light | ko | layout | OK: layout check, no horizontal overflow |
| [Home](2026-11-30/home-ko-light-1440.png) | 1440 | light | ko | layout | OK: layout check, no horizontal overflow |
| [Route detail](2026-11-30/route-365-ko-light-1440.png) | 1440 | light | ko | layout | OK: layout check, no horizontal overflow |
| [Ride (desktop)](2026-11-30/ride-waiting-ko-light-1440.png) | 1440×900 | light | ko | SYNTHETIC | OK: sidebar, sign and ticket beside the stop rail |
| [Search offline (device catalog)](2026-11-30/search-offline-ko-390.png) | 390×844 | light | ko | offline start via service worker | OK: offline start from service worker shell and device catalog |
| [Update waiting during a ride](2026-11-30/update-during-ride-ko-390.png) | 390×844 | light | ko | new worker installed | OK: update announced, reload withheld during a ride |
| [Ride (iPhone 15 emulation, Chromium)](2026-11-30/ride-waiting-iphone15-emulated.png) | 393×659 @3x | light | ko | SYNTHETIC | OK: Chromium emulation only; not WebKit, not a device |

## Generic-UI ("AI slop") check of the redesign

Manual checklist (no-slop-design / Hallmark reflex list), counted on the captures above. The Impeccable CLI detector was **not run**: executing that unvetted npm package was refused by this environment's permission policy.

| Item | Result |
|---|---|
| Card grids, nested cards, same big radius and shadow everywhere | removed: hairline rules, 6 px plates, 10 px controls, no shadows |
| Glass blur | removed from top and tab bars |
| Pill badges / eyebrow labels | removed; "kicker" lines remain only where they carry data (direction of travel) |
| Two filled buttons together | none; one filled action per screen |
| Info-icon boxes | replaced by left-ruled notes without icons |
| Scroll fade-ins, gradients, emoji icons | none |
| Uppercase letter-spaced labels | only the TAPSŌ wordmark (brand) |
| Korean `keep-all`, no negative tracking, buttons `nowrap` | applied |
| Floor: contrast, focus, reduced motion, overflow, invented facts | axe A/AA pass on main and ride screens; focus ring; reduced-motion rules; 320–1440 px without overflow; synthetic data labelled |

## Reproduce

```bash
npm --prefix services/api install --omit=optional
cd apps/web && npm ci
node e2e/run.mjs --shots=e2e/out
```

CI runs the same suite in the `web-rider-e2e` job and uploads the screenshots as an artifact.
