#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
exec > >(tee legacy-build.log) 2>&1
set -x
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
build="$(python3 -B Verification/build_version.py)"
xcodebuild -version
# The distributed source snapshot stores fonts and artwork in this archive.
# Preserve any newer artwork already present in the working tree.
/usr/bin/unzip -nq owlluna-video16-cn-source.zip '*.png' '*.ttf'
# Only the explicit time-limited device workflow uses preflight results
# from the same checkout. Keep regular release and simulator jobs intact.
compiler_flags=(SWIFT_OPTIMIZATION_LEVEL=-O)
if [[ "${OWL_QUICK_DEVICE:-0}" == 1 && "${OWL_DEVICE_ONLY:-0}" == 1 ]]; then
    echo 'DEVICE_REVIEW=unoptimized; run Verification/Verify-Portable.sh before triggering'
    compiler_flags=(SWIFT_OPTIMIZATION_LEVEL=-Onone DEBUG_INFORMATION_FORMAT=dwarf GCC_GENERATE_DEBUGGING_SYMBOLS=NO)
else
bash Verification/Verify-PenCollections.sh
python3 Verification/Verify-VideoExport.py
python3 Verification/Verify-PDFNavigation.py
swiftc OwlLuna/Canvas/OwlPressureProfile.swift Verification/OwlPressureProfileTests.swift -o "$scratch/pressure"
"$scratch/pressure"
swiftc OwlLuna/Editor/OwlSelectionGeometry.swift Verification/OwlSelectionGeometryTests.swift -o "$scratch/selection-geometry"
"$scratch/selection-geometry"
swiftc OwlLuna/Canvas/FineInkSample.swift Verification/FineInkSampleTests.swift -o "$scratch/fine-tests"
"$scratch/fine-tests"
swiftc OwlLuna/Editor/OwlVideoModels.swift Verification/OwlVideoModelsTests.swift -o "$scratch/video-tests"
(cd "$scratch" && ./video-tests)
swiftc OwlLuna/Editor/OwlTrayPlacement.swift Verification/OwlTrayPlacementTests.swift \
  -o "$scratch/owl-tray-placement-tests"
"$scratch/owl-tray-placement-tests"
swiftc OwlLuna/Canvas/LassoObjects.swift OwlLuna/Canvas/OwlPressureProfile.swift \
  OwlLuna/Models/OwlVideoItemPairs.swift Verification/OwlLassoObjectsTests.swift \
  -o "$scratch/owl-lasso-tests"
"$scratch/owl-lasso-tests"
swiftc OwlLuna/Editor/OwlLayerLogic.swift Verification/OwlLayerLogicTests.swift \
  -o "$scratch/owl-layer-logic-tests"
"$scratch/owl-layer-logic-tests"
swiftc OwlLuna/Canvas/PageStackLayout.swift Verification/OwlWorkspaceTests.swift -o "$scratch/owl-workspace-tests"
"$scratch/owl-workspace-tests"
swiftc OwlLuna/Editor/OwlVideoGestureRules.swift Verification/OwlVideoGestureTests.swift \
  -o "$scratch/owl-video-gesture-tests"
"$scratch/owl-video-gesture-tests"
swiftc OwlLuna/Editor/TextPlacement.swift OwlLuna/Editor/PhotoRun.swift Verification/OwlTextAndPhotoGeometryTests.swift \
  -o "$scratch/owl-text-photo-tests"
"$scratch/owl-text-photo-tests"
swiftc OwlLuna/Editor/OwlVideoModels.swift OwlLuna/Editor/OwlYouTubeEmbed.swift \
  Verification/OwlYouTubeEmbedTests.swift -o "$scratch/owl-youtube-tests"
"$scratch/owl-youtube-tests" --write-html "$scratch/youtube.html"
if command -v node >/dev/null; then
    node Verification/OwlYouTubeIFrameTests.cjs "$scratch/youtube.html"
    node Verification/OwlBilibiliPlayerTests.cjs
    node Verification/OwlHTMLPlayerTests.cjs
fi
fi
set +e
xcodebuild -project OwlLuna.xcodeproj -scheme OwlLuna -configuration Release \
    -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$scratch/build" \
    -resultBundlePath "$scratch/LegacyBuild.xcresult" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO ONLY_ACTIVE_ARCH=NO \
    IPHONEOS_DEPLOYMENT_TARGET=16.6 SWIFT_COMPILATION_MODE=incremental "${compiler_flags[@]}" SWIFT_VERSION=5.0 build 2>&1
build_status=$?
set -e
{
  echo "=== error summary (xcodebuild exit $build_status) ==="
  grep -E "error:|fatal error|Stack dump|While emitting|While compiling|Command .* failed|report_at_maximum" "$PWD/legacy-build.log" | head -80 || true
}
test "$build_status" -eq 0
app="$scratch/build/Build/Products/Release-iphoneos/OwlLuna.app"
p="$app/Info.plist"
minimum="$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$p")"
test "$minimum" = 16.6 || test "$minimum" = 16.6.0
xcrun lipo "$app/OwlLuna" -verify_arch arm64
mkdir -p "$scratch/package/Payload"
/usr/bin/ditto "$app" "$scratch/package/Payload/OwlLuna.app"
/usr/bin/ditto -c -k --keepParent "$scratch/package/Payload" "$PWD/OwlLuna-original16-unsigned.ipa"
/usr/bin/unzip -tq "$PWD/OwlLuna-original16-unsigned.ipa"
if [[ "${OWL_STAGE_IPA:-0}" == 1 || "${GITHUB_ACTIONS:-}" == true ]]; then
    python3 Verification/stage_ipa.py "$PWD/OwlLuna-original16-unsigned.ipa" "$build"
else
    python3 Verification/verify_release_ipa.py "$PWD/OwlLuna-original16-unsigned.ipa" "$build"
fi
if [[ "${OWL_DEVICE_ONLY:-0}" == 1 ]]; then
    echo 'SIM_EDITOR_SMOKE=SKIP (device-only workflow)'
elif [[ "${CI:-false}" == true || "${OWL_RUN_EDITOR_SMOKE:-0}" == 1 ]]; then
    python3 -u Verification/Run-EditorSmoke.py 2>&1
fi
