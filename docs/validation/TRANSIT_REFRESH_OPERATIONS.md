# Jeju data refresh operations

Both workflows generate and validate data from the current default branch before publishing an isolated snapshot. Run **Jeju transit catalog** or **Jeju timetable import** from Actions → Run workflow → `main`, or use the weekly schedule. The job summary identifies the review branch and publication stage. An open review for the same data source freezes that snapshot until the PR is resolved. If `main` moves during generation, rerun from its latest commit. The former fixed-name refresh branches are historical review inputs.

## Draft PR permissions

The default `auto` mode requests a draft using a workflow token with contents and PR write access. GitHub can refuse PR creation through repository or organization policy despite those scopes. Check repository Settings → Actions → General → Workflow permissions to determine which policy applies. Keep automatic PR approval disabled in any automation design.

For human review under a policy that disallows GitHub Actions PR creation, set repository Settings → Secrets and variables → Actions → Variables → `TRANSIT_REFRESH_PR_MODE=manual`. This is a non-secret setting. A reviewer opens the draft from the compare link in the run summary. An unexpected denial in auto mode stays red and leaves the snapshot and its compare link available for recovery. A dedicated GitHub App installed on this repository with only the required contents and pull request permissions is a possible separately authorized alternative when automatic proposal and its CI checks are required. Confirm that checks actually start under the chosen PR identity before promoting a draft.

## Review and deploy

1. Review the catalog's discovery status and PR topology summary, new unavailable routes, crosswalk, live coverage and canonical release-gate outputs. For timetables review the census change report, conflicts, refusals and raw source provenance. Material changes need current official corroboration when coverage is at risk.
2. Use the normal protected review and CI path. If the other refresh or a source change lands first, regenerate from the latest main so the shared release-gate files agree with the combined inputs.
3. After merge and API deployment, use bounded GETs against `https://tapso-api.vercel.app/health` and `/v1/timetables`. Compare `build.commit`, `staticData.catalog.catalogVersion`, `staticData.catalog.generatedAt`, `staticData.timetables.bundleVersion`, `meta.asOf` and `meta.freshness` with the reviewed artifacts. The deployment's metadata is the production authority.
4. Roll back a problematic data delivery by reviewing a revert of that data PR, then verify metadata against the restored version. Rolling back workflow code is independent of any data snapshot.

The import records retrieval date, and source files may separately state their effective date. Timetable aging starts after 30 days, release-check warnings after 60 days, and stale begins after 90 days. Staleness emits an error annotation without forcing a nonzero release-gate exit by itself. The API withholds current timetable answers when stale and labels the historical rows by freshness. Published terminal departures remain terminal times. Unstated conditions, conflicting sources and unknown parser layouts retain their existing fail-closed rules.
