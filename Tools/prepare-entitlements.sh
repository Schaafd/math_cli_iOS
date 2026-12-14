#!/bin/bash
# Xcode exports from the archived app, with no access to project settings.
# Carry the one capability through the otherwise unsigned CI archive. This
# temporary local signature is replaced by Apple's distribution signing step.
set -euo pipefail
app="${1:?Pass the archived Math Zen.app}"
plist=MathCLI/Resources/MathCLI.entitlements
test -x "$app/Math Zen"
test "$(plutil -extract CFBundleExecutable raw "$app/Info.plist")" = "Math Zen"
test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = com.codingzen.MathCLI
test "$(plutil -extract CFBundleName raw "$app/Info.plist")" = "Math Zen"
test "$(plutil -extract CFBundleDisplayName raw "$app/Info.plist")" = "Math Zen"
python3 Tools/check_actions.py "$app"
python3 - "$plist" <<'PY'
import plistlib, sys
from pathlib import Path
requested = plistlib.loads(Path(sys.argv[1]).read_bytes())
if requested != {"com.apple.developer.applesignin": ["Default"]}:
    raise SystemExit("Unexpected app entitlement request. Check the release scope.")
PY
codesign --force --sign - --timestamp=none --generate-entitlement-der --entitlements "$plist" "$app"
codesign --verify --strict "$app"
codesign -d --entitlements - --xml "$app" | python3 -c '
import plistlib, sys
actual = plistlib.loads(sys.stdin.buffer.read())
if actual != {"com.apple.developer.applesignin": ["Default"]}:
    raise SystemExit("Missing Sign in with Apple entitlement on the archive.")
print("Verified the archived Sign in with Apple request.")
'
