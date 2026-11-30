# Rider web: PWA and browser capability matrix

Evidence levels: `VERIFIED_BROWSER` (Chromium 158 headless in this container), `UNVERIFIED` (not exercised), `NOT_BUILT` (deliberately absent). No physical device, Safari, WebKit or Firefox was available (`BLOCKED_BY_ENVIRONMENT`).

## Installation and offline

| Capability | Implementation | Chromium | iOS Safari / installed iOS PWA | Android Chrome |
|---|---|---|---|---|
| Manifest | `/app/manifest.webmanifest`: id/scope/start `/app/`, standalone, official icon 192/512 + maskable 512 | VERIFIED_BROWSER (fields) | UNVERIFIED | UNVERIFIED |
| Install | browser UI only; no custom prompt | UNVERIFIED | UNVERIFIED (Add to Home Screen) | UNVERIFIED |
| Service worker scope | `/app/sw.js`, scope `/app/`; the marketing page is not controlled | VERIFIED_BROWSER | UNVERIFIED | UNVERIFIED |
| Offline start | precached shell (this build's files only) + cached shell for navigations | VERIFIED_BROWSER | UNVERIFIED | UNVERIFIED |
| Offline search | app keeps the catalog in Cache Storage `tapso-rider-data-v1` | VERIFIED_BROWSER | UNVERIFIED (iOS may evict storage of unused sites) | UNVERIFIED |
| Update | new worker waits; banner; reload withheld during a ride; `SKIP_WAITING` on request | VERIFIED_BROWSER | UNVERIFIED | UNVERIFIED |

## What is never cached

The worker passes every transit API request straight to the network: sessions (and their bearer), live vehicles, timetables, NightGuard. A cached live answer would be an old answer shown as new. The catalog is versioned and public; the app caches it itself and labels its date.

## Background behaviour (honest limits)

| Question | Answer |
|---|---|
| Does the ride update with the screen off or another app in front? | **No.** Polling runs only while the page is visible (`document.visibilityState`). Browsers throttle or freeze hidden pages anyway. Coming back reads at once. |
| Do timers keep running when the phone locks? | Not assumed. Nothing depends on them. |
| Web Push alerts for get-off moments? | `NOT_BUILT`. The API has no Web Push contract for journey sessions; the Railway collector's VAPID push belongs to the legacy beta tools. Building it needs server work, a subscription store and per-browser verification (below). |
| Notification permission? | Never requested (browser test). |
| Location permission? | Never requested (browser test); `Permissions-Policy: geolocation=()` on `/app/`. |
| Keep the screen on? | Screen Wake Lock API, opt-in toggle; released by the browser when hidden, re-requested on return; reports "not supported" where absent. Chromium: API present (not exercised against a real display). Safari: UNVERIFIED. |
| Vibration on milestones | `navigator.vibrate` where it exists (not iOS Safari); a courtesy only. |
| Screen reader announcements | moment changes only (polite), milestones assertive; never every poll. |

## Verification matrix still owed (before any background promise)

| Browser / context | Foreground ride | Hidden 1 min then return | Locked 1 min then return | Installed PWA cold start offline | Update during ride |
|---|---|---|---|---|---|
| iPhone Safari (current iOS) | owed | owed | owed | owed (installed) | owed |
| Android Chrome | owed | owed | owed | owed | owed |
| Desktop Safari | owed | owed | n/a | n/a | owed |
| Desktop Chrome | VERIFIED_BROWSER (synthetic) | logic unit-tested | n/a | VERIFIED_BROWSER | VERIFIED_BROWSER |

Record each with device model, OS and browser version, network, and the outcome; synthetic rides only until gate W9.
