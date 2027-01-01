#!/bin/bash
# Run from an audited commit. Only the isolated checkout receives writes.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$(pwd)
mode=${1:-download}
case "$mode" in download|--reparse) ;; *) echo "Use no flag or --reparse" >&2; exit 2 ;; esac
review=$(mktemp -d "${TMPDIR:-/tmp}/tapso-review.XXXXXX")
echo "Review directory: $review"
git clone --quiet --shared "$root" "$review/repo"
cd "$review/repo"
git rev-parse HEAD > "$review/base"
dir=fixtures/jeju/timetables/bis
mv "$dir" "$review/previous"
if [[ "$mode" == --reparse ]]; then
  cp -R "$review/previous" "$dir"
  python3 scripts/timetables/fetch_jeju_bis.py "$dir" --reparse
else
  python3 scripts/timetables/fetch_jeju_bis.py "$dir"
fi
python3 - "$dir" "$review/previous" <<'PY'
import json, hashlib, sys
from pathlib import Path
def records(folder):
    rows=json.loads((Path(folder)/'manifest.json').read_text())['timetables']
    if not rows or len({r['id'] for r in rows}) != len(rows):
        raise SystemExit('Empty or duplicate timetable inventory')
    return {r['id']:r for r in rows}
new,old=map(records,sys.argv[1:])
for key in sorted(new.keys() | old.keys()):
    a,b=old.get(key,{}),new.get(key,{})
    if b and b['outcome'] not in ('parsed','source_conflict','no_timetable','parse_refused'):
        raise SystemExit(f'Incomplete download {key}')
    if b.get('file') and hashlib.sha256((Path(sys.argv[1])/b['file']).read_bytes()).hexdigest()!=b['sha256']:
        raise SystemExit(f'Unexpected checksum {key}')
    if (a.get('sha256'),a.get('outcome')) != (b.get('sha256'),b.get('outcome')):
        print('Review:',key,(b or a)['name'],a.get('outcome'),'->',b.get('outcome'))
PY
python3 -m unittest discover -s scripts/timetables -p 'test_*.py'
python3 scripts/timetables/build_bundle.py --previous "$review/previous/manifest.json"
node --experimental-strip-types scripts/journey/timetable-views.ts
node --experimental-strip-types --test services/api/test/{timetableViews,officialTimetable,nightGuard,auditReach}.test.ts
node --experimental-strip-types scripts/release-gates/jeju-v1.ts --check
git add -- "$dir" services/api/data/jeju-timetables.json artifacts/timetables fixtures/journey/timetable-views-v1.json artifacts/release-gates/jeju-v1.{json,md}
git diff --cached --stat
git diff --cached --binary > "$review/validated.patch"
echo "Compare $review/repo/artifacts/timetables/jeju-timetable-census.md and $review/validated.patch before applying."
