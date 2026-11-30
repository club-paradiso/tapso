# ExecPlan: FINAL ASCENT (web/PWA first)

Living ledger for the FINAL ASCENT directive. Native iOS release work is deferred, not removed. When this file and `docs/CURRENT_STATE.md` disagree about the native app, `CURRENT_STATE.md` wins; this file owns the web rider product.

Status vocabulary: `REVALIDATED`, `ALREADY_IMPLEMENTED`, `IMPLEMENTED`, `VERIFIED_LOCAL`, `VERIFIED_CI`, `VERIFIED_BROWSER`, `VERIFIED_PREVIEW`, `VERIFIED_PRODUCTION`, `BLOCKED_BY_OWNER`, `BLOCKED_BY_ENVIRONMENT`, `PENDING_FIELD_EVIDENCE`, `DEFERRED_NATIVE`, `OUT_OF_SCOPE`.

## 1. Verified starting baseline (2026-11-30, KST evening)

| Fact | Evidence | Status |
|---|---|---|
| `main` = `c0107b2f5099508226dd9982a963704b0fd201ef` (#226) | `git rev-parse HEAD` on a fresh clone | REVALIDATED |
| CI on `c0107b2`, `08d1e16` (#223), `beda87e` (#228), `1c9b3ea` (#227): `api`, `web`, `matcher-evidence`, `main-history-policy`, `native-change-scope` success; `transit-core` and `ios` **queued** on `macos-15` | GitHub Actions runs 46411647633, 46411617636, 46411161237, 46411115227 | macOS jobs pending. The previous macOS run (0f06639) waited 2.5 h for a runner, then passed. Not a failure, not yet verification |
| Production API build `beda87e3a607`; post-deploy smoke 20/20 and session lifecycle 8/8 | Post-deploy verification run 46411161210 | VERIFIED_PRODUCTION (read through CI logs) |
| Scheduled post-deploy 2026-11-30T10:00Z failed once: `confirm 504 PROVIDER_TIMEOUT` | run 46395741598 | Upstream TAGO timeout, classified correctly; the next push-triggered run passed |
| Scheduled `Matcher evidence` `gate-evidence` died: `JavaScript heap out of memory` (exit 134) | run 46348520208, job 141626824715 | Workstream B5 |
| Local API tests 1,073/1,073; web tests 202/202 | `npm --prefix services/api test`, `npm --prefix apps/web test` (Node 22.23.5, Linux container) | VERIFIED_LOCAL |
| `apps/web` is the marketing site and waitlist only, not a product | `docs/CURRENT_STATE.md` §2, `apps/web/src` | REVALIDATED |
| Production API refuses every browser origin (`TRANSIT_ALLOWED_ORIGINS` empty by default) | `.env.example`, `apiConfig.ts` `cors.allowedOrigins` | The web rider needs one owner-set variable (§5) |
| This container cannot reach `tapso-api.vercel.app`, `tapso-nu.vercel.app` or TAGO (egress proxy 403), and the Vercel connector sees only another project | `curl` through the agent proxy; Vercel MCP `list_projects` | BLOCKED_BY_ENVIRONMENT: production reads go through GitHub Actions logs |

## 2. Strategic decisions

1. **Where the rider product lives.** A second Vite entry in `apps/web` served at `/app/` on the existing marketing deployment. No new Vercel project, no new serverless function (the web project keeps its 5 functions), no new runtime dependency. The marketing page, its prerender and its tests are untouched. Internal tools stay on the API project under `/ride-capture/` and are never linked.
2. **How it reaches the API.** Directly, cross-origin, through the CORS allow-list the API already implements (`TRANSIT_ALLOWED_ORIGINS`). No proxy rewrite: a proxy would put every rider behind one egress address and collapse the per-caller rate limit.
3. **Session credentials.** The web client is the first `idempotent-v1` client: a per-setup 32-byte creation secret and an `Idempotency-Key` (both header-only), replayed unchanged on an ambiguous outcome inside the server's 5-minute window. The ride bearer lives only in `localStorage` under one key, never in a URL, history entry, log, cache or analytics, and is deleted on end, 401, 404 and 410.
4. **One meaning, two clients.** The web ports the Swift rules verbatim rather than inventing its own: `RideGuidancePolicy`, `LiveSessionInterpreter`, `LivePollingPolicy`, `DestinationSearchIndex`, tourist guides. Shared copy is extracted from `apps/ios/Resources/*.lproj/Localizable.strings` at build time and checked for drift.
5. **Controls are neutral, mint stays data.** Primary buttons use basalt ink (light) and shore (dark). Mint marks observed live data only (`check_colour_semantics.py` rule), which settles `CURRENT_STATE.md` open decision 1 for the web without touching the native app.
6. **Not public yet.** `/app/` is unlinked from the marketing page and `noindex` until gate W10 (owner release approval).

## 3. Workstream status

| WS | Scope | Status | Notes |
|---|---|---|---|
| A | Baseline reconciliation | REVALIDATED | §1 |
| B1–B3 | Web session contract, CORS, CSP | IN_PROGRESS | |
| B4 | Vercel function budget | REVALIDATED | API 12/12 untouched; web project adds no function |
| B5 | Matcher memory | IN_PROGRESS | branch `feat/final-ascent/matcher-memory` |
| C | Transit intelligence in the web client | IN_PROGRESS | read-only consumer of existing endpoints; matcher stays shadow |
| D–G | Rider web product, design, PWA, a11y, i18n | IN_PROGRESS | branch `feat/final-ascent/web-rider` |
| H–J | Performance, tests, browser QA | NOT_STARTED | |
| K–M | Release docs, audit, PRs | NOT_STARTED | |

## 4. Changed files

Filled in as each PR is cut.

## 5. External blockers and owner actions

| Blocker | Why code cannot solve it | Minimum owner action | Gates |
|---|---|---|---|
| API refuses the rider origin | Production configuration change | On the `tapso-api` Vercel project, Production: `TRANSIT_ALLOWED_ORIGINS=https://tapso-nu.vercel.app`, then redeploy | W2, W4 |
| No production or preview reads from this container | Egress policy and connector scope | none for development; release verification runs in GitHub Actions | W1, W8 |
| macOS CI runners queued | Runner availability | none; native gates are `DEFERRED_NATIVE` | native only |

## 6. Next actions

Kept current at the end of every working block.
