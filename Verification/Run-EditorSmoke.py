"""Optional real touch test on a disposable CI iPad simulator, never on the user's device."""
import json
import os
import re
import signal
import subprocess
import time


def simulator():
    try:
        result = subprocess.run(["xcrun", "simctl", "list", "devices", "available", "-j"],
                                check=True, capture_output=True, text=True, timeout=15)
        devices = json.loads(result.stdout)["devices"]
    except (OSError, subprocess.SubprocessError, ValueError, KeyError) as error:
        print(f"SIM_EDITOR_SMOKE=SKIP (no simulator listing: {error})", flush=True)
        return None
    candidates = [
        device for runtime, models in devices.items() if ".iOS-" in runtime
        for device in models if device["name"].startswith("iPad") and device.get("isAvailable", False)
    ]
    if not candidates:
        print("SIM_EDITOR_SMOKE=SKIP (no available iPad simulator runtime)", flush=True)
        return None
    return next((item for item in candidates if item["state"] == "Booted"), candidates[0])


device = simulator()
if device is not None:
    print(f"SIM_EDITOR_SMOKE=RUN ({device['name']})", flush=True)
    if os.environ.get("CM_BUILD_ID") and device["state"] == "Shutdown":
        # Start boot concurrently with a cold compilation on the CI machine.
        subprocess.run(["xcrun", "simctl", "boot", device["udid"]], timeout=60, check=True)
    command = [
        "xcodebuild", "test", "-project", "OwlLuna.xcodeproj", "-scheme", "OwlLunaEditorSmoke",
        "-configuration", "Debug", "-destination", f"platform=iOS Simulator,id={device['udid']}",
        "-parallel-testing-enabled", "NO", "-only-testing:OwlLunaUITests/OwlEditorTouchSmokeTests",
        "-only-testing:OwlLunaTests/OwlSelectionEditingTests",
        "-only-testing:OwlLunaTests/OwlEraserTests",
        "-only-testing:OwlLunaTests/OwlDocumentImportTests/testCancellingOneFileDoesNotCancelFollowingFiles",
        "-only-testing:OwlLunaTests/OwlDocumentImportTests/testCancellingPasswordRequestResumesQueue",
        "-only-testing:OwlLunaTests/OwlDocumentImportTests/testIncomingCleanupProtectsOriginalsAndSiblingFolders",
        "-jobs", "4", "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO",
        "SWIFT_VERSION=5.0", "SWIFT_COMPILATION_MODE=incremental", "SWIFT_OPTIMIZATION_LEVEL=-Onone",
        "GCC_GENERATE_DEBUGGING_SYMBOLS=NO", "DEBUG_INFORMATION_FORMAT=",
        "COMPILER_INDEX_STORE_ENABLE=NO", "IPHONEOS_DEPLOYMENT_TARGET=16.6",
    ]
    # Keep time for artifact upload even when the device build runs slowly.
    budget = 1200 if os.environ.get("OWL_STAGE_IPA") == "1" else 810
    if os.environ.get("OWL_SMOKE_END"):
        budget = min(budget, int(os.environ["OWL_SMOKE_END"]) - time.time())
    if budget < 60:
        print("SIM_EDITOR_SMOKE=BLOCKED (insufficient time before artifact upload)", flush=True)
        raise SystemExit(0)
    job = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           text=True, start_new_session=True)
    start = time.monotonic()
    deadline = start + budget
    try:
        while True:
            try:
                output, _ = job.communicate(timeout=min(45, max(0, deadline - time.monotonic())))
                break
            except subprocess.TimeoutExpired as pending:
                if time.monotonic() >= deadline:
                    raise
                elapsed = int(time.monotonic() - start)
                progress = (pending.stdout or b"").decode(errors="replace")
                lines = [line for line in progress.splitlines() if line.startswith(
                    ("SwiftCompile ", "Test Case ", "Test Suite ", "Testing started", "Touch ", "Ld "))]
                last = lines[-1][:180] if lines else "Preparing simulator"
                print(f"Editor tests at {elapsed}s: {last}", flush=True)
    except subprocess.TimeoutExpired:
        # Only this disposable simulator test's new process group. Do not
        # leave a grandchild holding CI's log pipe open after a timeout.
        try:
            os.killpg(job.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        output, _ = job.communicate()
        print(output[-180000:], flush=True)
        if re.search(r"XCTAssert.*failed|Assertion Failure|Test Case .* failed", output):
            raise SystemExit("SIM_EDITOR_SMOKE=FAIL (test assertion before timeout)")
        print("SIM_EDITOR_SMOKE=BLOCKED (simulator run timed out; no touch pass)", flush=True)
    else:
        print(output[-180000:], flush=True)
        required = ("testBookmarkAfterTextEditing", "testDockedEditorKeepsNormalTapTargets", "testEditMenuCanOpenAndScroll",
                    "testTemporaryRubAndManualChoice",
                    "testTemporaryEraserRemembersSavedCollectionPenAcrossRestart",
                    "testLayerCopiesKeepTheRightVideoAndSeparateTheGroup",
                    "testIndependentLayerUndoAndMasterVisibility",
                    "testSubdocumentPreviewAndDeleteUndo",
                    "testSubdocumentTransferAndPDFCopyRoundTrip",
                    "testExportSubdocumentPreviewExpandAndInkPreservation",
                    "testZoomWindowContinuationAndMargins",
                    "testHeaderReservesBothControlGroups",
                    "testMediaScopeAndSharedPayload",
                    "testVisibleVideoTimesInExport",
                    "testManualPlaylistLessonSurvivesExport",
                    "testVideoPanelCopiesAndSingleAnchorUndo",
                    "testEditorFilePlacementAndScreenshotPair",
                    "testClipKeepsInkPairsAndIndependentCopies",
                    "testSymbolThreeIndependentArrowsAndMixedUndo",
                    "testSymbolMovieRequiresConsentAndSafeAssetNames",
                    "testMixedReplacementUndoAndRedo",
                    "testInterruptedRecordingRetainsPartsWhenMergeFails",
                    "testExpandedPaperExportAndSparseRefresh",
                    "testPDFSelectionOrderAndRepeatedBackground",
                    "testNonDestructiveImageAttributesRoundTrip",
                    "testClonedStrokeRetainsGeometryButHasIndependentLayerKey",
                    "testProtectedLayerRetainsEntireScreenshotAndGroup",
                    "testCancellingOneFileDoesNotCancelFollowingFiles",
                    "testCancellingPasswordRequestResumesQueue",
                    "testIncomingCleanupProtectsOriginalsAndSiblingFolders")
        ran_and_passed = all(re.search(name + r".*\bpassed\b", output) for name in required)
        if job.returncode == 0 and ran_and_passed:
            print("SIM_EDITOR_SMOKE=PASS", flush=True)
        elif job.returncode == 0:
            print("SIM_EDITOR_SMOKE=BLOCKED (missing required passing editor test case in the output)", flush=True)
        elif "produced no further output" in output and not re.search(r"XCTAssert.*failed|Assertion Failure|Test Case .* failed", output):
            print("SIM_EDITOR_SMOKE=BLOCKED (simulator compiler stopped before UI tests; no touch pass)", flush=True)
        elif ("Failed to get background assertion" in output and not os.environ.get("OWL_SMOKE_RETRIED")
              and time.monotonic() - start < 115 and not re.search(r"XCTAssert.*failed|Test Case .* failed", output)):
            # Simulator flake: app process never got a background assertion.
            # Retry the whole smoke run once before calling it a failure.
            print("SIM_EDITOR_SMOKE=RETRY (background assertion flake)", flush=True)
            env = dict(os.environ, OWL_SMOKE_RETRIED="1")
            raise SystemExit(subprocess.run(
                ["python3", "-u", os.path.abspath(__file__)], env=env).returncode)
        else:
            print(f"SIM_EDITOR_SMOKE=FAIL (xcodebuild exit {job.returncode})", flush=True)
            raise SystemExit(job.returncode)
