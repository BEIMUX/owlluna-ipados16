#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
xcodebuild -version
set +e
xcodebuild -project OwlLuna.xcodeproj -scheme OwlLuna -configuration Release \
    -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$scratch/build" \
    -resultBundlePath "$scratch/LegacyBuild.xcresult" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO ONLY_ACTIVE_ARCH=NO \
    IPHONEOS_DEPLOYMENT_TARGET=16.6 SWIFT_COMPILATION_MODE=incremental SWIFT_OPTIMIZATION_LEVEL=-Onone SWIFT_VERSION=5.0 build 2>&1 | tee "$PWD/legacy-build.log"
build_status=${PIPESTATUS[0]}
set -e
{
  echo "=== error summary (xcodebuild exit $build_status) ==="
  grep -E "error:|fatal error|Stack dump|While emitting|While compiling|Command .* failed|report_at_maximum" "$PWD/legacy-build.log" | head -80 || true
} >> "$PWD/legacy-build.log"
tail -90 "$PWD/legacy-build.log"
test "$build_status" -eq 0
app="$scratch/build/Build/Products/Release-iphoneos/OwlLuna.app"
p="$app/Info.plist"
minimum="$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$p")"
test "$minimum" = 16.6 || test "$minimum" = 16.6.0
xcrun lipo "$app/OwlLuna" -verify_arch arm64
mkdir -p "$scratch/package/Payload"
/usr/bin/ditto "$app" "$scratch/package/Payload/OwlLuna.app"
/usr/bin/ditto -c -k --keepParent "$scratch/package/Payload" "$PWD/OwlLuna-Video-iPadOS16.6-unsigned.ipa"
/usr/bin/unzip -tq "$PWD/OwlLuna-Video-iPadOS16.6-unsigned.ipa"
