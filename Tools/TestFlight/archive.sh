#!/bin/bash
set -euo pipefail
archive="${RUNNER_TEMP:?}/MathCLI.xcarchive"
build="${GITHUB_RUN_NUMBER:?}.${GITHUB_RUN_ATTEMPT:?}"
xcodebuild -version
xcodebuild -help > "$RUNNER_TEMP/xcode-help.txt" 2>&1
grep -Fq testFlightInternalTestingOnly "$RUNNER_TEMP/xcode-help.txt" || {
  echo "::error::This Xcode does not advertise internal-only distribution."
  exit 1
}
xcodebuild -quiet archive -project MathCLI.xcodeproj -scheme MathCLI \
  -destination 'generic/platform=iOS' -configuration Release \
  -derivedDataPath "$RUNNER_TEMP/DerivedData" -archivePath "$archive" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CURRENT_PROJECT_VERSION="$build"

app="$archive/Products/Applications/Math Zen.app"
test -x "$app/Math Zen"
test -f "$app/PrivacyInfo.xcprivacy"
plutil -lint "$app/PrivacyInfo.xcprivacy"
test -z "$(find "$app" \( -name '*.storekit' -o -name '*.p8' -o -name '*.xctest' \) -print)"
test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = com.codingzen.MathCLI
test "$(plutil -extract CFBundleVersion raw "$app/Info.plist")" = "$build"
test "$(plutil -extract DTPlatformName raw "$app/Info.plist")" = iphoneos
if LC_ALL=C grep -aqE 'SimulatorHinge|IOHIDVirtualServiceClient|hinge-slider-control|orientation-picker-control' "$app/Math Zen"; then
  echo "::error::Found the simulator-only hinge helper."
  exit 1
fi
bash Tools/prepare-entitlements.sh "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")
echo "Release archive verified for Math Zen $version ($build), commit $GITHUB_SHA." | tee -a "$GITHUB_STEP_SUMMARY"
