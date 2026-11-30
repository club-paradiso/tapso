# Rider web performance report (lab, 2026-11-30)

## Method

`apps/web/e2e/perf.cjs` against the production build served by `e2e/static-server.mjs` (Vercel's rewrites and headers, gzip) and the synthetic API (gzip, real catalog). Chromium 158 headless, 412×915, network emulated at 150 ms RTT / 1.6 Mbps down / 750 kbps up, CPU slowed 4×, five runs per row, medians. LCP and CLS from `PerformanceObserver`; TBT as the sum of long-task time over 50 ms; INP as the longest Event Timing entry while typing a three-syllable query. **Lab numbers on a Linux container, not field data from riders.** No TLS locally (production adds the TLS handshake the new preconnect overlaps). Pretendard was unreachable, so system fonts rendered.

Raw runs: `docs/validation/web-qa/perf-2026-11-30-before.json`, `…-after.json`. The "before" runs used Playwright request interception, which disables the HTTP cache: their warm transfer is an artefact of the harness and is not compared.

## Results (medians)

| Scenario | Metric | Before | After | Target |
|---|---|---|---|---|
| Home, first visit | LCP | 1,424 ms | **1,288 ms** | ≤ 2,500 ms |
| | CLS | 0 | **0** | ≤ 0.1 |
| | TBT | 131 ms | **61 ms** | — |
| | transferred | 236 KB | 236 KB | — |
| Search results, first visit (catalog fetched) | LCP | 2,504 ms | **2,016 ms** | ≤ 2,500 ms |
| | usable search | 2,581 ms | **2,333 ms** | — |
| | TBT | 198 ms | **85 ms** | — |
| | INP (typing) | 40 ms | **32 ms** | ≤ 200 ms |
| Search results, return visit | LCP | — | **420 ms** | — |
| | usable search | — | **519 ms** | — |
| | transferred | — | **0 KB** (assets and catalog from cache) | — |

Bundle (gzip): rider JS 55 KB + React runtime 60 KB (shared chunk) + CSS 5 KB; catalog 115 KB once, then cached.

## What changed and why

1. **Index build** (`DestinationSearchIndex`): reaching-route counts with route indexes and a stamp array instead of string sets. Full catalog, unthrottled Node: 37 ms → ~20 ms; checked against a naive recount of every place.
2. **Catalog caching**: the catalog may use the HTTP cache (it is public with an ETag equal to its version); previously every visit re-downloaded 115 KB. Verified: second visit served from disk cache.
3. **Earlier catalog request**: starts before the first render; the API origin is preconnected.
4. **Immutable hashed bundles**: `/assets/*` now `max-age=31536000, immutable`. Vercel's default revalidates static files on every visit.

## Remaining bottlenecks

- First-visit search waits for the catalog (115 KB gzip). A smaller search-only projection served by the API would cut it; not done (API data contract change).
- All four languages ship in the main chunk (~15 KB gzip of copy). Lazy loading would cost a request for non-Korean riders before first paint; judged not worth it now.
- Field metrics (real devices, real networks) are not collected: no analytics is added by design. A one-off device measurement belongs to gate W9.
