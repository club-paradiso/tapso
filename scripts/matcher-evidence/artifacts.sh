#!/usr/bin/env bash
set -euo pipefail

case "${1:?operation required}" in
  download-legacy)
    destination=${2:?zip destination required}
    if ! status=$(curl -sSL --max-time 120 -H "Authorization: Bearer $GH_TOKEN" \
      -H 'Accept: application/vnd.github+json' -o "$destination" -w '%{http_code}' \
      "https://api.github.com/repos/$GITHUB_REPOSITORY/actions/artifacts/$ARTIFACT_ID/zip"); then
      echo "::error title=Legacy evidence download failed::GitHub artifact transport failed. Check runner access or restore the verified vault copy."
      exit 1
    fi
    case "$status" in
      200) ;;
      410) echo "::error title=Legacy evidence expired::Restore an approved copy with the recorded checksum before replay."; exit 1 ;;
      403|404) echo "::error title=Legacy evidence unavailable::Check access and historical retention. Restore the verified private copy if available."; exit 1 ;;
      *) echo "::error title=Legacy evidence download failed::GitHub returned HTTP $status."; exit 1 ;;
    esac
    ;;
  verify-sanitized)
    directory=${2:?evidence output directory required}
    for file in current-policy-summary migration-summary migration-cases counterfactual-summary passive-shadow-validation-v3-wrong-commits; do
      if [[ ! -s "$directory/$file.json" ]]; then
        echo "::error title=Partial matcher evidence::Missing sanitized evidence: $file.json"
        exit 1
      fi
    done
    ;;
  *) exit 2 ;;
esac
