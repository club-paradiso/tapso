# Journey session diagnostics

Request telemetry uses resolved route categories, HTTP method, status, latency and a server-generated request ID. The same request ID joins error classifications to the request log. Journey events use a short one-way session reference and push token fingerprints. Request URLs, session query values, body content and exception details are excluded from these events.

Treat session credentials and Live Activity tokens as secrets. Before deploying this change, review who can read runtime logs and drains and document their retention. Vercel's [Runtime Logs](https://vercel.com/docs/logs/runtime) can include the URL path independently of the TAPSO logger. The current routing contract still carries the session credential in the URL. Existing records and platform-level collection require a separate owner review. Do that review using restricted access and report counts and time ranges rather than raw identifiers.

Plan a versioned client/server migration to stable endpoint paths and a credential carried in an authorization header. Add the header-based contract to the server first, verify that infrastructure diagnostics omit the credential, then migrate the native client. Retire the URL contract after supported client adoption is verified. Session credential rotation or bulk invalidation is a separate operational decision because it interrupts active rides.

### Staged rider authorization (02B-01)
New iOS sends X-Tapso-Session-Auth: bearer-v1 on POST /v1/sessions. A 201 contains a public r2_ ID (SHA-256 verifier) and a one-time sessionToken field. It is a 32-byte server-random secret, hex encoded. All read, confirmation, end and push-token operations authenticate Authorization: Bearer with the same fixed-expiry ride, before touching provider, store or pusher. It authorizes one ride only. A successful DELETE revokes the ride. Possession of a live bearer permits replay until deletion or expiry; create has no retry guarantee. Operator authorization remains separate. Push tokens select an activity, and telemetry request IDs only correlate logs.

Deploy server first; exercise the native client on Preview with synthetic rides, including relaunch and register/clear. Protected rows use a Redis key namespace inaccessible to the previous router. Server rollback interrupts protected rides; it cannot reopen them as legacy rides. Legacy clients retain their existing UUID authorization only during migration. After minimum supported client adoption, set TRANSIT_LEGACY_SESSION_CREATION=false, verify old creation is rejected, wait the four-hour lifetime and check operational counts before removing legacy paths. Do not approve release until retirement is evidenced. The old server's response to a new client creates a legacy ride during a mixed rollout.

Restrict log/drain access and review request headers, response body capture, reverse proxies and crash analytics using only a synthetic canary. Do not record raw samples in a ticket. Confirm retention and redaction before rollout. No authorization value is intentionally logged; URL safety alone cannot attest platform retention. No APNs or signing settings change.

### Optional idempotent creation (02B-03)
A supporting client can negotiate `X-Tapso-Session-Auth: idempotent-v1` on POST. Generate a random 32-byte creation secret per logical setup and send it as a hex bearer. Send a separate `Idempotency-Key` formatted as Unix milliseconds, a dot, and 16–64 URL-safe nonce characters. Only the same credential and attempt identify a replay. Neither belongs in a URL or analytics. The ride bearer returned on success is purpose-separated from the creation secret. Do not use an operator token here.

The same normalized input returns the same ride (201 first, 200 replay with current guidance). Conflicting input returns 409, a revoked ride 410, an expired/malformed key 400. A server or Redis deadline that expires during creation also refuses publication. The attempt window is five minutes with up to one minute of future clock skew. Redis publishes the ride and a ten-minute digest-only receipt in one Lua operation; deletion removes the ride immediately but leaves the short receipt to reject resurrection. Failure before publication writes neither. Replays still consume the bounded create budget. The earliest concurrent duplicates may do redundant synthetic/provider preparation before the atomic write. No client may assume older servers provide this contract. Current native flow leaves automatic POST retries disabled. Roll back server/client negotiation together: older servers reject this distinct scheme.

### Web rider and measurable legacy retirement (FINAL ASCENT, 2026-11-30)
The rider web app (`apps/web`, `/app/`) is the first `idempotent-v1` client. It stores the creation secret and key before sending, replays them unchanged after an ambiguous outcome (no answer, 5xx) inside the server window minus 30 s, and never retries a definitive refusal. The ride bearer is kept in the browser's `localStorage` under one key and deleted on end, 401, 404 and 410; it never enters a URL, history entry, service-worker cache or log. CORS exposes only `Retry-After` to listed origins, so the browser can honour it.

Every session event now carries `auth`: `journey_session_created` says `legacy`, `bearer-v1` or `idempotent-v1`; `journey_session_read`, `journey_session_ended` and `vehicle_match_confirmed` say `legacy_url_id` or `bearer`. Retirement is decided on these counts, never on assumption:

| Stage | Exit evidence (Runtime Logs, counts and time ranges only) | Owner action |
|---|---|---|
| R0 now | Server accepts all three schemes | none |
| R1 measure | 14 consecutive days in which `auth=legacy` creations are zero or only synthetic canaries, with the supported iOS build on `bearer-v1` | none |
| R2 refuse new legacy rides | `TRANSIT_LEGACY_SESSION_CREATION=false` on Production; post-deploy shows legacy creation answered 401 | set the variable |
| R3 drain | 4 h after R2 (the ride lifetime): zero `auth=legacy_url_id` reads | none |
| R4 remove | legacy id paths and the UUID branch deleted in a reviewed PR | merge |

Until R4, a legacy session id remains a bearer capability in the URL and in platform request logs; that residual risk is listed in `docs/validation/WEB_RELEASE_GATES.md` (W8).
