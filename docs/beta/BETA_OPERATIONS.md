# Beta operations: what to watch, how to respond

Built only on data that exists today. No new infrastructure or analytics SDK.

## Where the signals are

| Signal | Source | How to read |
|---|---|---|
| API up and configured | `GET /health` (public) | sessions store, APNs `enabled`/`missing`, places, build commit |
| API smoke and session lifecycle | GitHub Actions `post-deploy.yml`, daily 01:23 UTC and after each API deploy | Actions tab; a red run is an incident |
| Ride creation, reads, trust and provider outcomes | Vercel runtime logs, events `journey_session_created` / `journey_session_read` (`trust`, `provider`, `observation`, `position`, `vehicle`, `progressSource`), keyed by `sessionRef` (one-way, 12 hex) | Vercel › tapso-api › Logs, filter by event |
| Rides refused by the deployment budget | event `journey_session_create_refused` | same |
| Bus confirmations | event `vehicle_match_confirmed` | same |
| Live Activity pushes accepted by APNs | events `live_activity_tick` (counts), `live_activity_push_skipped`; collector `live_activity_ticker` on Railway | Accepted by APNs **does not mean seen**: only device evidence shows a rider saw or heard it |
| Tester reports | `GET /operator/feedback?limit=50` with `Authorization: Bearer $RIDE_CAPTURE_OPERATOR_TOKEN` | JSON, newest first; entries expire after 30 days |
| Matcher safety | `matcher-evidence.yml` weekly | readiness stays `READY_FOR_SHADOW` |

## Beta indicators

Computed weekly by hand from the sources above. Each line names its denominator.

| Indicator | Definition | Source |
|---|---|---|
| Ride creation success | `journey_session_created` ÷ `POST /v1/sessions` requests | Vercel logs (`transit_api_request` route `session_create`) |
| Bus confirmation rate | sessions with `vehicle_match_confirmed` ÷ sessions created | logs, joined on `sessionRef` |
| Degraded share | reads with `trust` ≠ `live` ÷ reads, for confirmed rides | `journey_session_read` |
| Provider error rate | 5xx and `PROVIDER_*` ÷ requests | `transit_api_request` |
| APNs accepted | accepted ÷ attempted pushes | tick and push logs (zero until APNs is configured) |
| Device-observed alerts | protocol cases B-7/B-8 and R-* where the tester recorded the alert | `artifacts/device-validation/` |
| Wrong stop count reports | `wrong_remaining_stops` reports ÷ rides | `/operator/feedback` |
| Missed warnings | `missed_alert` reports ÷ rides | same |
| Crashes | `app_froze_or_quit` reports. No crash reporter is installed; TestFlight crash reports once TestFlight is used | feedback, App Store Connect |

## Pilot load bounds

- **New rides:** at most 30 per minute per deployment (`TRANSIT_SESSION_CREATE_LIMIT_PER_MINUTE`; 0 turns the
  limit off).
  - Each creation costs two uncached TAGO reads.
  - Over the limit the app gets 429 with Retry-After and retries.
- **Live rides:**
  - Reads go through `ActiveRideSnapshotProvider`: a 5 s shared window per route, coalescing, and 600 upstream
    reads a minute per instance.
  - The app polls every 10–15 s in the foreground; the tick samples 20 indexed rides every 20 s, only while APNs
    is on.
- **Feedback:** 5 reports a minute per caller.
- **No load test has been run against production.** One needs the owner's authorization.

## Incidents

| Symptom | First action | Rollback |
|---|---|---|
| `post-deploy` red, or `/health` failing | Check Vercel deployment status and runtime errors | Vercel › tapso-api › Deployments › promote the previous Ready deployment |
| Wrong stop counts reported by several testers | Ask testers to stop riding on that route; read `journey_session_read` lines for `progressSource`/`trust` | Revert the PR on main (the app's behaviour ships only with a new build) |
| TAGO quota or 5xx storms | Lower `TRANSIT_SESSION_CREATE_LIMIT_PER_MINUTE` | Set `TRANSIT_SESSIONS_ENABLED=false`: the app shows sessions unavailable and does not pretend to track |
| A push says something the app would not | Remove `APNS_PRIVATE_KEY` (push turns off; `/health` shows `missing`) | The app keeps updating while open |
| Suspected data exposure | Rotate `RIDE_CAPTURE_OPERATOR_TOKEN` (Vercel and Railway) and the Upstash token | — |

Every change to production configuration is logged in the PR or issue that motivated it.

## Daily read-only check

[Production health](../../.github/workflows/production-health.yml) runs daily at 12:42 KST or manually on main. Pull requests exercise offline contracts only. For local use run `node --experimental-strip-types scripts/operations/production.mjs`. The three default GETs cover the web shell, manifest and API health. To include the Railway collector, set the optional Actions variable or local environment variable `COLLECTOR_HEALTH_URL` to its public HTTPS Railway domain with path `/health`. Do not include an operator token. No session is created. No raw response is logged.

- FAIL requires investigation. Compare the checked-out revision with the actual Vercel deployment. Check the two project builds, API CORS, service policy, data refresh jobs, provider and collector logs. If versions diverge during deployment, verify the latest main and rerun. For an actual regression pause rollout and revert the offending PR through normal green CI. Retain snapshots, the journal and the previous deployment.
- WARN reports the existing timetable refresh warning or recent provider errors from one API instance. A quiet instance gives no fleet-wide guarantee. For throttling respect Retry-After and check request fan-out before retrying. The health check never requests TAGO itself.
- BLOCKED for APNs is expected during free testing. SKIP means the collector was not observed. Neither is a pass for the corresponding capability. The ticker check includes the documented five-minute pause when APNs is off, with two tick intervals and a network timeout of slack. A current heartbeat alone cannot prove an active capture, device receipt, absence of duplicate alerts or power usage.

### Passive matching evidence and TAGO outages

Inspect the scheduled window result separately from the Railway heartbeat. [Run 51963874668](https://github.com/club-paradiso/tapso/actions/runs/51963874668) started at 23:51 KST on Dec 26. Of 39 logical preflight calls, one of ten route lookups and eleven of 29 vehicle reads timed out. The result was `PREFLIGHT_PROVIDER_FAILURE` with zero streams. This tells us neither whether buses were running nor how the matcher performed.

The passive preflight waits one second between successful reads. Consecutive failures raise the next delay to two, four and then eight seconds. A success resets the delay. HTTP 429 stops the window during discovery or route selection, even if an earlier route showed a vehicle. Keep the failed window in the ledger. Wait for the next scheduled window, respect Retry-After and check the provider before any manual rerun. The CLI limit is 40 preflight calls, so at most 312 seconds of pacing are added. The call budget, transport retries, observation cadence and passenger polling policy are unchanged. Verify the next natural run for start time, failed calls and usable streams before concluding that availability has improved.
