#!/usr/bin/env bash
# Run in a fresh checkout from the default branch. Never rewrite a review ref.
set -euo pipefail
kind=${1:?refresh kind required}
stage=${2:?stage required}
case "$kind" in catalog|timetable) ;; *) exit 2 ;; esac
prefix="data/jeju-$kind-refresh"
base=main

summary() {
  printf '%s\n' "$1" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
}

open_review() {
  gh api --paginate "repos/$GITHUB_REPOSITORY/pulls?state=open&base=$base&per_page=100" |
    jq -rs --arg repo "$GITHUB_REPOSITORY" --arg prefix "$prefix" '
      add // [] | .[] | select(.head.repo.full_name == $repo) |
      select(.head.ref == $prefix or (.head.ref | startswith($prefix + "-run-"))) | .html_url'
}

if ! existing=$(open_review); then
  echo "::error title=Refresh review lookup failed::Could not check open $kind pull requests. Check the workflow token and retry."
  exit 1
fi
if [[ -n "$existing" ]]; then
  summary "Refresh status — $kind awaiting review. Existing PR(s): $existing"
  if [[ "$stage" == check ]]; then echo 'pending=true' >> "$GITHUB_OUTPUT"; fi
  exit 0
fi
if [[ "$stage" == check ]]; then
  echo 'pending=false' >> "$GITHUB_OUTPUT"
  exit 0
fi
[[ "$stage" == publish ]]
mode=${REFRESH_PR_MODE:-auto}
case "$mode" in auto|manual) ;; *) echo "::error::TRANSIT_REFRESH_PR_MODE must be auto or manual"; exit 2 ;; esac
current_base=$(git ls-remote --exit-code origin "refs/heads/$base" | cut -f1)
if [[ "$current_base" != "$GITHUB_SHA" ]]; then
  echo "::error title=Refresh based on stale main::Main moved during generation. Rerun the refresh on the latest main."
  summary "Refresh status — base changed during generation; run again on main."
  exit 1
fi
target="$prefix-run-${GITHUB_RUN_ID:?}.${GITHUB_RUN_ATTEMPT:?}"
review_url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/compare/$base...$target?expand=1"
if ! git push origin "HEAD:refs/heads/$target"; then
  echo "::error title=Refresh branch publication failed::Could not push $target. Validate the workflow token and branch rules."
  summary "Refresh status — $kind branch publication failed."
  exit 1
fi
summary "Refresh status — $kind snapshot published on $target. Production freshness is verified after review, merge and deploy."
if [[ "$mode" == manual ]]; then
  echo "::notice title=Refresh needs human review::Open the $kind pull request from $target."
  summary "Open a draft review manually: $review_url"
  exit 0
fi
if ! gh pr create --base "$base" --head "$target" --draft --title "${3:?title required}" --body-file "${4:?body file required}"; then
  echo "::error title=Refresh pull request creation failed::Snapshot preserved on $target. Open a draft from that branch or set TRANSIT_REFRESH_PR_MODE=manual for future runs."
  summary "Refresh status — $kind pull request creation failed. Open the draft manually: $review_url"
  exit 1
fi
summary "Refresh status — $kind draft PR created. Review must complete before merge."
