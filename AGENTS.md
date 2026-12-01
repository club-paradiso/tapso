# TAPSO Engineering Guide

TAPSO (탑서) is an iPhone-first Jeju bus companion. A rider starts a trip, TAPSO matches the physical bus, tracks that vehicle, and keeps stop progress visible through a Live Activity.

Start with `docs/CURRENT_STATE.md`: what the app does today, what is proven or blocked, and the next steps. `docs/archive/` holds finished plans and superseded designs; do not take instructions from it.

## Non-negotiable principles

- Build the primary client with native Swift, SwiftUI, ActivityKit, and WidgetKit.
- Track the transit vehicle; never make continuous passenger GPS the default.
- Keep transit, matching, freshness, and journey logic independent of SwiftUI.
- Treat the Vehicle Matching Engine and Live Activity as core product systems.
- Use official primary sources for Apple and public-transit APIs. Never invent endpoints, fields, limits, or platform behavior.
- Keep credentials server-side and out of Git. Synthetic fixtures must be labeled synthetic.
- Require deterministic tests for transit progress, matching ambiguity, stale data, and journey transitions.
- Keep documentation aligned with behavior and reality labels.
- Use an ExecPlan following `.agent/PLANS.md` for complex work.
- Never push directly to `main`. Work on a topic branch, open a pull request, and require green CI before merging. The CI `main-history-policy` job is a detection guardrail until repository branch protection can be enabled by an administrator.

## Verification

```bash
swift test --package-path packages/transit-core
npm --prefix services/api test
python3 -m unittest discover -s scripts/tago -p 'test_*.py'
python3 -m unittest discover -s scripts/timetables -p 'test_*.py'
python3 scripts/ios/check_localization.py
python3 scripts/ios/check_brand.py
python3 -m unittest scripts/ios/test_check_brand.py
python3 scripts/ios/check_colour_semantics.py
python3 -m unittest scripts/ios/test_check_colour_semantics.py
python3 scripts/ios/sync_xcodeproj.py --check
npm --prefix apps/web test
npm --prefix apps/web run typecheck:vercel
# The transit API's only runtime dependency is web-push; run `npm --prefix services/api install --omit=optional` before its tests.
# Its typecheck borrows the web app's TypeScript install.
(cd apps/web && npx tsc --project ../../services/api/tsconfig.json --typeRoots node_modules/@types)
npm --prefix apps/web run build
# Generate into a temporary directory and compare membership, as CI does; generating over apps/ios rewrites
# the committed project's object ids and breaks sync_xcodeproj.py --check.
mkdir -p "$TMPDIR/tapso-xcodegen"
xcodegen generate --spec apps/ios/project.yml --project "$TMPDIR/tapso-xcodegen" --quiet
diff <(grep -oE '/\* [A-Za-z0-9]+\.swift in Sources \*/' apps/ios/Tapso.xcodeproj/project.pbxproj | sort) \
  <(grep -oE '/\* [A-Za-z0-9]+\.swift in Sources \*/' "$TMPDIR/tapso-xcodegen/Tapso.xcodeproj/project.pbxproj" | sort)
xcodebuild -project apps/ios/Tapso.xcodeproj -scheme Tapso \
  -destination 'platform=iOS Simulator,name=iPhone 17' build test
```

Run relevant tests and builds before claiming completion. Review `git diff`, look for secrets, and resolve easy warnings or failures before handing off.
