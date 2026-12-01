# Rider web security assessment (2026-11-30)

Scope: the rider web app (`apps/web/src/rider`, `/app/`) and the API contract it uses. Method: code review of the client and the API router, unit tests (`apps/web/test/rider*.test.ts`, `services/api/test/apiRouter.test.ts`) and browser tests (`apps/web/e2e/run.mjs`). No production session was created; no penetration test was run.

## Credentials

| Item | Decision | Evidence |
|---|---|---|
| Ride creation | `idempotent-v1`: 32-byte creation secret (`crypto.getRandomValues`) as a Bearer, plus `Idempotency-Key` `<ms>.<24 URL-safe chars>`; both header-only | `sessionAuth.ts`; format matches the server regex (unit test) |
| Ambiguous outcome | the stored attempt is replayed unchanged, at most 3 times, only while ≥ 30 s of the server's 5-min window remain; a definitive refusal is never retried and clears the attempt | `riderSession.test.ts`; browser double-tap test (1 ride) |
| Ride bearer | server-derived (HMAC of the secret and key), returned once; the creation secret is discarded once the ride exists | unit test checks the stored record holds neither the secret nor a `sessionToken` field |
| Where the bearer lives | `localStorage["tapso.rider.activeRide.v1"]` only. Never in a URL, history state, service-worker cache, analytics or console | router test (no credential in any path), platform test (no `console.*`, no token near URL APIs), worker test (API passes through) |
| Deletion | on end, 401, 404, 410 and expiry; a record that does not validate is removed, never repaired | unit + browser tests (tampered bearer → 401 → deleted) |
| Session id | `r2_…` is a one-way hash of the bearer and is not itself a credential; it appears in the API path | API contract (`riderSessionID`) |

### Why `localStorage` and not an HttpOnly cookie

The API lives on another origin (`tapso-api.vercel.app`) and has no cookie session model; adding one would need cross-site cookies (`SameSite=None`), CSRF defences and a new server contract for one client. The bearer is scoped to one ride, expires within 4 h and authorises only reading, confirming and ending that ride. Residual risk: script injected into `/app/` could read it. Mitigations: CSP `script-src 'self'` with no inline script or eval; React rendering without `dangerouslySetInnerHTML` (tested); no third-party script, tracker or analytics; `frame-ancestors 'none'` and `X-Frame-Options: DENY`; `Referrer-Policy: no-referrer`. Pretendard CSS/fonts from jsDelivr are the only third-party resource (style and font only, no script).

## Browser hardening on `/app/`

| Header / policy | Value |
|---|---|
| CSP (meta, from the build's API origin) | `default-src 'self'; script-src 'self'; style-src 'self' https://cdn.jsdelivr.net; font-src 'self' https://cdn.jsdelivr.net; connect-src 'self' <api> https://cdn.jsdelivr.net; img-src 'self' data:; manifest-src 'self'; worker-src 'self'; object-src 'none'; base-uri 'self'; form-action 'self'` |
| CSP (header) | `frame-ancestors 'none'` |
| Others | `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, `Permissions-Policy: geolocation=(), camera=(), microphone=(), payment=(), usb=()`, `X-Robots-Tag: noindex` |
| Requests | `credentials: "omit"`, `referrerPolicy: "no-referrer"`, `cache: "no-store"` except the public catalog |

Browser tests assert no CSP violation and no console error on the main flows.

## API side

| Check | State |
|---|---|
| CORS | allow-list only (`TRANSIT_ALLOWED_ORIGINS`), exact match; methods and headers explicit; now exposes only `Retry-After`; unlisted origins get nothing (test). Production list is empty: the owner must add `https://tapso-nu.vercel.app` |
| Cross-session access | `r2_` operations require the bearer whose hash is the id (timing-safe); verified before provider, store or push side effects (existing tests, 02B-01) |
| Rate limits | per caller (120/min default) and a deployment-wide creation budget; direct CORS keeps the real client address (a proxy would have merged all riders into one bucket) |
| Caching of private answers | session answers are `cache-control: no-store`; the worker never touches the API |
| Logging | session events carry a one-way `sessionRef` and now `auth` (scheme counts); no bearer or secret is logged (test) |
| Operator endpoints | unchanged, token-protected, never linked |

## Residual risks

| Risk | Severity | Owner action / plan |
|---|---|---|
| Legacy rides (non-`r2_`) are authorised by the id in the URL, which platform request logs can record | P2 (existing) | staged retirement R1–R4 in `JOURNEY_SESSION_LOGGING.md`, measured by the new `auth` field |
| A script injection on `/app/` would expose the current ride's bearer | P3 | CSP and no third-party script; review any future dependency |
| jsDelivr outage or compromise affects fonts only | P3 | could self-host Pretendard later (adds ~MBs to the repo) |
| Vercel platform logs and drains | P2 (existing, from 02-A) | owner review of log access and retention |
