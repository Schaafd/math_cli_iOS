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
app="$out/DerivedData/Build/Products/Release/Math CLI.app"
res="$app/Contents/Resources"
test -f "$res/Commands.json"
test -s "$res/Metadata.appintents/extract.actionsdata"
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
"$app/Contents/MacOS/Math CLI" --check-integration
ditto -c -k --keepParent "$app" "$out/Math-CLI-Mac.zip"
echo "Built $out/Math-CLI-Mac.zip"
