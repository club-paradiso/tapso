# Setup journey measurements

Native setup comparison runs on demand with GitHub-hosted macOS simulators. Use a disposable simulator with no personal data. Run the two versions on separate clean simulators with the same model, locale and runtime. The script stages a git archive, points the API client at the Python loopback fixture, prevents network fallback to Maps, and adds an XCUITest scheme to the staged project. Distribution projects, entitlements and API clients stay unchanged. Vehicle check requests a waiting session. The fixture verifies the route, both sequences and waiting state, then responds with 503. No session or vehicle is ever created.

```sh
export SIMULATOR_UDID="your-disposable-simulator-udid"
export EVIDENCE_DIR="$(mktemp -d)"
bash scripts/ios/setup-journey/run.sh before
# Use the second clean simulator for the second run.
bash scripts/ios/setup-journey/run.sh after
```

The baseline is c349cbf, the last main before #260. Count explicit app taps from a fresh Home through the first vehicle check. Keyboard characters, automatic focus, system dialogs and scrolling are outside that count. Read TAPSO_SETUP lines only from a successful run. TAPSO_TRIPS counts the characters of screen-intersecting accessibility labels including buttons, which can differ from visible glyphs and VoiceOver speech. Review the Trips attachment alongside the metric. The fixture uses invented stops, coordinates and route service. This does not validate current operations, Maps, external imports, physical permission prompts or a real rider.
