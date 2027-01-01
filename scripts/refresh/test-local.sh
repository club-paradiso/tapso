#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
bash -n scripts/refresh/jeju-local.sh
python3 - <<'PY'
import sys
sys.path.insert(0, 'scripts/timetables')
import fetch_jeju_bis as fetch
import ssl
assert fetch.PAUSE_SECONDS >= 1
context = fetch.Client(None).context
assert context.check_hostname and context.verify_mode == ssl.CERT_REQUIRED
PY
