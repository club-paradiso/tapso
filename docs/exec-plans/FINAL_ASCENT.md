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

| WS | Scope | Status | Evidence |
|---|---|---|---|
| A | Baseline reconciliation | REVALIDATED | §1 |
| B1 | Web session credentials | IMPLEMENTED, VERIFIED_BROWSER (synthetic) | `rideController.ts`, `sessionAuth.ts`, `riderSession.test.ts`, e2e 401/expiry/double-tap |
| B2 | Idempotent creation | IMPLEMENTED, VERIFIED_BROWSER (synthetic) | first `idempotent-v1` client; double tap and reload create one ride |
| B3 | Public API security | IMPLEMENTED (PR #230), VERIFIED_LOCAL | CORS exposes `Retry-After`; `auth` scheme counts; retirement plan R0–R4 |
| B4 | Vercel function budget | REVALIDATED | API 12, web 5, unchanged |
| B5 | Matcher memory | IMPLEMENTED, VERIFIED_LOCAL on real vault windows (PR #231) | §7 |
| C | Transit intelligence in the client | IMPLEMENTED | read-only consumer; schedule never shown as running; matcher shadow; no ETA |
| D | Web product | IMPLEMENTED, VERIFIED_BROWSER | PR #229 |
| E | Design | IMPLEMENTED (second design after owner feedback), VERIFIED_BROWSER | `WEB_DESIGN_SYSTEM.md`, `web-qa/` |
| F | PWA | VERIFIED_BROWSER (Chromium); devices PENDING | `WEB_PWA_CAPABILITIES.md` |
| G | Accessibility, languages | VERIFIED_BROWSER (automated subset + keyboard); native-speaker review PENDING | axe 0 violations; key-completeness tests |
| H | Performance | VERIFIED_LOCAL (lab) | `WEB_PERFORMANCE.md` |
| I | Tests | VERIFIED_LOCAL; CI pending on PRs | web 260, API 1,073/1,074, e2e 27 |
| J | Browser visual QA | VERIFIED_BROWSER (Chromium only) | 33 reviewed screenshots |
| K | Release engineering | IMPLEMENTED | `WEB_RELEASE_GATES.md`; owner action below |
| L | Independent audit | self-audit only (subagent usage limit reached) | §8 |
| M | PRs | #229 web, #230 API, #231 matcher (drafts) | — |
| N | Native device pass (Personal Team) | signed Beta build installed on the owner's iPhone; launch BLOCKED_BY_OWNER (trust the developer profile on the phone); rides PENDING_FIELD_EVIDENCE | `artifacts/device-validation/2026-12-01-setup.md` |

## 4. Changed files (by PR)

- #229 `feat/final-ascent/web-rider`: `apps/web/app/`, `apps/web/src/rider/**`, `apps/web/public/app/**`, `apps/web/scripts/{native-copy,rider-csp,build-rider-sw}.mjs`, `apps/web/scripts/rider-sw.template.js`, `apps/web/e2e/**`, `apps/web/test/rider*.test.ts`, `apps/web/{vite.config.ts,vercel.json,package.json,package-lock.json}`, `services/api/scripts/synthetic-rider-server.ts`, `.github/workflows/ci.yml` (job `web-rider-e2e`), docs listed in the PR.
- #230 `feat/final-ascent/api-web-contract`: `services/api/src/apiRouter.ts`, `services/api/test/apiRouter.test.ts`, `docs/validation/JOURNEY_SESSION_LOGGING.md`.
- matcher: `scripts/matcher-evidence/live-evidence.ts`, `services/api/src/{liveReplayEvidence,passiveCounterfactual}.ts`, their tests, `docs/validation/MATCHER_EVIDENCE_OPERATIONS.md`.

## 5. External blockers and owner actions

| Blocker | Why code cannot solve it | Minimum owner action | Gates |
|---|---|---|---|
| API refuses the rider origin | Production configuration change | On the `tapso-api` Vercel project, Production: `TRANSIT_ALLOWED_ORIGINS=https://tapso-nu.vercel.app`, then redeploy | W2, W4 |
| No production or preview reads from this container | Egress policy and connector scope | none for development; release verification runs in GitHub Actions | W1, W8 |
| macOS CI runners queued | Runner availability | none; native gates are `DEFERRED_NATIVE` | native only |

## 6. Next actions

1. Owner: `TRANSIT_ALLOWED_ORIGINS=https://tapso-nu.vercel.app` on the API (Production), review and merge #230 then #229.
2. A preview or production smoke of `/app/` against the real API (CI runner or owner browser); confirm Vercel serves `/app/sw.js` from the filesystem before the SPA rewrite.
3. Device pass: iPhone Safari and installed PWA, Android Chrome (`WEB_PWA_CAPABILITIES.md` matrix), VoiceOver.
4. Three recorded foreground rides on real buses (gate W9).
5. Matcher gate-evidence run time: choose sharding or result reuse (§7).

## 7. B5 matcher memory

Root cause: the counterfactual suite ran over every retained window at once. Fix (PR #231): one window at a time, aggregates only. Verified on real vault data: 4 windows identical to the old output apart from the source digest; all 64 archives live-only complete under a 1 GB heap (1,784 s). Open: the job still exceeds 350 minutes; owner decision. Details in `docs/validation/MATCHER_EVIDENCE_OPERATIONS.md` on that branch.

## 8. Self-audit (2026-11-30)

| # | Finding | Severity | Action |
|---|---|---|---|
| 1 | First design read as a generic template (owner) | P1 product | redesigned; checklist in `web-qa/README.md` |
| 2 | Route options page 10,460 px tall | P2 | grouped and collapsed |
| 3 | Skip link not first Tab stop (focus moved to main on load) | P2 a11y | focus moves only after in-app navigation |
| 4 | Duplicate state word in degraded ride states | P3 | removed |
| 5 | Catalog re-downloaded every visit (`no-store`) | P2 perf | HTTP cache allowed |
| 6 | Hashed bundles revalidated every visit (Vercel default) | P3 perf | immutable header |
| 7 | Home search promised place/address search the web does not do | P2 honesty | placeholder says stop names only |
| 8 | Vercel rewrite precedence for `/app/sw.js` not observed on the platform | P2 deploy risk | verify on preview (next action 2) |
| 9 | Legacy URL-id sessions remain bearer capabilities | P2 existing | retirement plan, PR #230 |
