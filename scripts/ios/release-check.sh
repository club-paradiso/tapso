#!/usr/bin/env bash
# Verify the generic-device Release products without access to a signing team.
set -euo pipefail
cd "$(dirname "$0")/../.."
derived="$(mktemp -d "${TMPDIR:-/tmp}/tapso-release.XXXXXX")"
trap 'rm -rf "$derived"' EXIT
xcodebuild -quiet -project apps/ios/Tapso.xcodeproj -scheme Tapso -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO clean build
app="$derived/Build/Products/Release-iphoneos/Tapso.app"
python3 - "$app" <<'PY'
from pathlib import Path
import plistlib
import sys

app = Path(sys.argv[1])
def read(path):
    with path.open("rb") as data:
        return plistlib.load(data)

info = read(app / "Info.plist")
bundle = "com.lucanomics.tapso"
if info["CFBundleIdentifier"] != bundle or info["NSSupportsLiveActivities"] is not True:
    sys.exit("Release app identity or Live Activity support is missing")
extensions = [read(path) for path in (app / "PlugIns").glob("*.appex/Info.plist")]
if sorted(e["CFBundleIdentifier"] for e in extensions) != [bundle + ".LiveActivity", bundle + ".Share"]:
    sys.exit("Release extensions missing or unexpected")
for extension in extensions:
    for key in ("CFBundleVersion", "CFBundleShortVersionString"):
        if extension[key] != info[key]:
            sys.exit("Release version mismatch")
if read(app / "PrivacyInfo.xcprivacy")["NSPrivacyTracking"] is not False:
    sys.exit("Review the privacy manifest before release")
print("Unsigned Release bundle verified", info["CFBundleShortVersionString"], info["CFBundleVersion"])
PY
