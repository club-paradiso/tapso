#!/usr/bin/env bash
set -euo pipefail
propose="$(cd "$(dirname "$0")" && pwd)/propose.sh"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
cd "$scratch"
mkdir bin
export PATH="$PWD/bin:$PATH"
export GITHUB_OUTPUT="$PWD/output" GITHUB_STEP_SUMMARY="$PWD/summary"
export GITHUB_REPOSITORY=synthetic/test GITHUB_SERVER_URL=https://example.invalid GITHUB_RUN_ATTEMPT=1
export GITHUB_RUN_ID=123 existing='[]' fail_pr=no
cat > bin/gh <<'MOCK'
#!/usr/bin/env bash
case "$1" in
  api) printf '%s\n' "$existing" ;;
  pr) printf '%s\n' "$*" >> "$GITHUB_STEP_SUMMARY"; [[ "$fail_pr" == no ]] ;;
  *) exit 99 ;;
esac
MOCK
chmod +x bin/gh
git init --quiet -b main repo
git init --quiet --bare remote.git
cd repo
git config user.name 'Synthetic tester'
git config user.email 'test@example.invalid'
git commit --quiet --allow-empty -m base
git remote add origin ../remote.git
git push --quiet origin main
git push --quiet origin HEAD:refs/heads/data/jeju-catalog-refresh
export GITHUB_SHA="$(git rev-parse HEAD)"
git commit --quiet --allow-empty -m data
printf 'Synthetic review.\n' > review.md

bash "$propose" catalog check
grep -qx pending=false "$GITHUB_OUTPUT"
echo 'PASS no open draft'
fail_pr=yes
if bash "$propose" catalog publish title review.md; then exit 1; fi
git ls-remote --exit-code origin refs/heads/data/jeju-catalog-refresh-run-123.1 >/dev/null
[[ "$(git ls-remote origin refs/heads/data/jeju-catalog-refresh | cut -f1)" == "$GITHUB_SHA" ]]
echo 'PASS denied draft creation is red and preserves both refs'
GITHUB_RUN_ID=124 REFRESH_PR_MODE=manual bash "$propose" catalog publish title review.md
git ls-remote --exit-code origin refs/heads/data/jeju-catalog-refresh-run-124.1 >/dev/null
grep -q 'Open a draft review manually' "$GITHUB_STEP_SUMMARY"
echo 'PASS explicit manual review path'
existing='[{"head":{"repo":{"full_name":"synthetic/test"},"ref":"data/jeju-catalog-refresh-run-124.1"},"html_url":"https://example.invalid/pr/1"}]'
bash "$propose" catalog check
grep -qx pending=true "$GITHUB_OUTPUT"
GITHUB_RUN_ID=125 bash "$propose" catalog publish title review.md
[[ -z "$(git ls-remote origin refs/heads/data/jeju-catalog-refresh-run-125.1)" ]]
echo 'PASS existing review prevents overlapping publication'
existing='[]'
GITHUB_RUN_ID=126 fail_pr=no bash "$propose" timetable publish title review.md
grep -q 'timetable draft PR created' "$GITHUB_STEP_SUMMARY"
echo 'PASS automated draft path'
git push --quiet origin HEAD:refs/heads/main
if GITHUB_RUN_ID=127 bash "$propose" timetable publish title review.md; then exit 1; fi
[[ -z "$(git ls-remote origin refs/heads/data/jeju-timetable-refresh-run-127.1)" ]]
echo 'PASS stale base is refused'
