#!/usr/bin/env bash
# Run on macOS with XcodeGen and a disposable iPhone simulator.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
case "${1:-}" in
  before) revision=c349cbf824e41cbe3ab08f62b0b94db54e0a6060 ;;
  after) revision=HEAD ;;
  *) echo "Specify before or after" >&2; exit 2 ;;
esac
tools="$PWD/scripts/ios/setup-journey"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
git archive "$revision" apps/ios packages/transit-core | tar -x -C "$stage"
touch "$stage/.setup-comparison"
python3 "$tools/project.py" "$stage" "$1"
if [[ "${2:-}" == --prepare-only ]]; then exit 0; fi

device="${SIMULATOR_UDID:?Specify an isolated simulator}"
output="${EVIDENCE_DIR:?Specify an empty evidence directory}/$1"
mkdir -p "$output"
python3 "$tools/fixture.py" >"$output/fixture.log" 2>&1 &
fixture=$!
trap 'kill "$fixture" 2>/dev/null || true; rm -rf "$stage"' EXIT
sleep 1
kill -0 "$fixture"
curl -fsS http://127.0.0.1:8796/v1/catalog | grep -q synthetic-setup
cd "$stage/apps/ios"
xcodegen generate --spec project.yml --quiet
xcodebuild -project Tapso.xcodeproj -scheme SetupJourney \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$stage/Build" \
  -parallel-testing-enabled NO -resultBundlePath "$output/Run.xcresult" \
  test >"$output/test.log" 2>&1 || {
    grep -E 'error:|Test Case|failed|TAPSO_' "$output/test.log" | tail -n 50
    exit 1
  }
grep -E 'TAPSO_|Test Case|TEST SUCCEEDED' "$output/test.log"
test "$(grep -c 'TAPSO_SETUP entry=' "$output/test.log")" = 4
! grep -E 'POST|/v1/sessions' "$output/fixture.log"
