"""Create a simulator-only test scheme in a disposable git archive."""
from pathlib import Path
import sys
import shutil

root = Path(sys.argv[1]).resolve()
if not (root / ".setup-comparison").is_file() or (root / ".git").exists():
    sys.exit("Expected a disposable archive")
ios = root / "apps/ios"
test = ios / "JourneyUI"
test.mkdir()
shutil.copyfile(Path(__file__).with_name("SetupJourneyTests.swift"), test / "SetupJourneyTests.swift")


def replace(path, before, after):
    text = path.read_text()
    if text.count(before) != 1:
        sys.exit(f"Expected exactly one {before} in {path}")
    path.write_text(text.replace(before, after))


replace(ios / "TapsoApp/TapsoAPIClient.swift", "https://tapso-api.vercel.app", "http://127.0.0.1:8796")
replace(ios / "TapsoApp/PlaceLookupViews.swift", "return (try await appleSearch(query), .apple)",
        'if query == "000" { return ([], .apple) }; throw URLError(.cannotConnectToHost)')
spec = ios / "project.yml"
replace(spec, "        ITSAppUsesNonExemptEncryption: false\n        LSRequiresIPhoneOS: true",
        "        ITSAppUsesNonExemptEncryption: false\n"
        "        NSAppTransportSecurity:\n          NSAllowsLocalNetworking: true\n"
        "        LSRequiresIPhoneOS: true")
replace(spec, "\nschemes:\n", """
  JourneyUI:
    type: bundle.ui-testing
    platform: iOS
    sources: [JourneyUI]
    dependencies:
      - target: Tapso
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.lucanomics.tapso.JourneyUI
        GENERATE_INFOPLIST_FILE: YES
        TEST_TARGET_NAME: Tapso
        SWIFT_ACTIVE_COMPILATION_CONDITIONS: MODE
schemes:
  SetupJourney:
    build:
      targets:
        Tapso: all
        JourneyUI: [test]
    test:
      config: Debug
      targets:
        - JourneyUI
""".replace("MODE", "BASELINE" if sys.argv[2] == "before" else "CURRENT"))
