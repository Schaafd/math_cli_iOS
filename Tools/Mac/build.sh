#!/bin/bash
# Build the local companion with Xcode's App Intents metadata processor.
set -euo pipefail
cd "$(dirname "$0")/../.."
out="${1:-$PWD/build/Quick}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
xcodebuild -quiet build -project Tools/Mac/MathCLIQuick.xcodeproj -scheme MathCLIQuick \
  -destination 'platform=macOS' -configuration Release -derivedDataPath "$out/DerivedData" \
  CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}"
app="$out/DerivedData/Build/Products/Release/Math Zen.app"
res="$app/Contents/Resources"
test -f "$res/Commands.json"
python3 Tools/check_actions.py "$res"
# The Mac and phone use the same artwork at all icon sizes.
icon="$out/AppIcon.iconset"
mkdir -p "$icon"
for side in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
        size=$((side * scale))
        sips -z "$size" "$size" MathCLI/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png \
          --out "$icon/icon_${side}x${side}${suffix}.png" >/dev/null
    done
done
iconutil -c icns "$icon" -o "$res/AppIcon.icns"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
"$app/Contents/MacOS/Math Zen" --check-integration
test -s "$res/SwiftMath-LICENSE.txt"
python3 - "$app/Contents/MacOS/Math Zen" <<'PY'
import json, subprocess, sys

def render(style, format, rows, expected=0):
    job = json.dumps(dict(rows=rows, style=style, format=format)).encode()
    output = subprocess.run([sys.argv[1], "--render-equations"], input=job, capture_output=True, timeout=45)
    assert output.returncode == expected, (format, output.returncode)
    return output.stdout

row = [{"expression": "(1 + sqrt(5))/2"}]
assert render("ivory", "tex", row).startswith(b"\\documentclass")
assert b"\\frac{1 + \\sqrt{5}}{2}" in render("ivory", "tex", row)
assert render("clear", "png", row).startswith(b"\x89PNG\r\n\x1a\n")
assert render("midnight", "pdf", row * 16).startswith(b"%PDF-")
assert not render("ivory", "png", row * 16, expected=3)
assert not render("ivory", "pdf", [], expected=2)
print("Math Zen • Mac TeX, transparent PNG and multipage PDF verified")
PY
ditto -c -k --keepParent "$app" "$out/Math-Zen-Mac.zip"
echo "Built $out/Math-Zen-Mac.zip"
