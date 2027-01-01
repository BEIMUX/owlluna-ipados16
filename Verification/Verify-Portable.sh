#!/usr/bin/env bash
# Runs Foundation-only tests on Linux or macOS. No files in the source tree are rewritten.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
run_suite() {
    local suite=$1
    shift
    local input sources=()
    for input in "$@" "Verification/${suite}Tests.swift"; do
        local copy="$scratch/$(basename "$input")"
        # Swift Foundation exposes CGRect, CGPoint, etc. on Linux.
        if [[ "$(uname -s)" == Darwin ]]; then
            cp "$input" "$copy"
        else
            sed 's/^import CoreGraphics$/import Foundation/' "$input" > "$copy"
        fi
        sources+=("$copy")
    done
    swiftc "${sources[@]}" -o "$scratch/$suite"
    (cd "$scratch" && "./$suite")
}
run_suite OwlFilePresentation OwlLuna/Editor/OwlFilePresentation.swift
run_suite OwlMenuFlow OwlLuna/Editor/OwlMenuFlow.swift
run_suite OwlEditorSelection OwlLuna/Editor/OwlEditorSelection.swift
run_suite OwlChromeMetrics OwlLuna/Design/OwlChromeMetrics.swift
mkdir "$scratch/taps"
{
    printf 'import Foundation\n'
    sed -n '/^struct OwlTapSequence {/,/^}/p; /^struct OwlPrimaryToolTaps</,/^}/p' OwlLuna/Editor/OwlTripleTap.swift
} > "$scratch/taps/OwlPrimaryToolTaps.swift"
run_suite OwlPrimaryToolTaps "$scratch/taps/OwlPrimaryToolTaps.swift"
run_suite OwlSubdocumentTree OwlLuna/Editor/OwlSubdocumentTree.swift
python3 Verification/Verify-SubdocumentNavigation.py
python3 Verification/Verify-SubdocumentTransferCopy.py
python3 Verification/Verify-ExportSubdocumentExpansion.py
python3 Verification/Verify-LinksAndDirectory.py
python3 Verification/Verify-GapAndPageOps.py
python3 Verification/Verify-FormulaAndStability.py
run_suite OwlSelectionGeometry OwlLuna/Editor/OwlSelectionGeometry.swift
python3 -B Verification/Verify-StrokeWidths.py
python3 -B Verification/Verify-Build60.py
python3 -B Verification/Verify-Build61.py
python3 -B Verification/Verify-Build62.py
python3 -B Verification/Verify-Build63.py
python3 -B Verification/Verify-Build64.py
run_suite FineInkSample OwlLuna/Canvas/FineInkSample.swift
# Compile the production geometry without the UIKit views or NotebookPage adapter.
mkdir -p "$scratch/zoom"
{
    printf 'import Foundation\n#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\n'
    sed -n '/^struct ZoomWindow: Equatable {/,/^}/p' OwlLuna/Canvas/ZoomWindow.swift
} > "$scratch/zoom/ZoomWindow.swift"
run_suite OwlZoomWindow "$scratch/zoom/ZoomWindow.swift"
run_suite OwlVideoModels OwlLuna/Editor/OwlVideoModels.swift
run_suite OwlYouTubeEmbed OwlLuna/Editor/OwlVideoModels.swift OwlLuna/Editor/OwlYouTubeEmbed.swift
"$scratch/OwlYouTubeEmbed" --write-html "$scratch/youtube.html"
node Verification/OwlYouTubeIFrameTests.cjs "$scratch/youtube.html"
for test in OwlBilibiliPlayer OwlHTMLPlayer OwlVideoTimePrecision OwlYouTubeRoutes; do
    node "Verification/${test}Tests.cjs"
done
run_suite OwlPageSelection OwlLuna/Editor/PageSelection.swift
run_suite OwlExportPlan OwlLuna/Services/OwlExportPlan.swift OwlLuna/Editor/PageSelection.swift
python3 Verification/Verify-PDFNavigation.py
python3 Verification/Verify-EditorImport.py
python3 Verification/check_word.py
python3 Verification/check_feedback.py
run_suite OwlJEngineering OwlLuna/Services/{OwlMediaAdapter,OwlCommandRouter,OwlDocumentStore,OwlUndoPolicy,OwlGestureArbiter,OwlOperationLog,OwlPerformance}.swift
run_suite OwlVideoGesture OwlLuna/Editor/OwlVideoGestureRules.swift
run_suite OwlClipStore OwlLuna/Editor/OwlClipStore.swift
run_suite OwlSymbolArchive OwlLuna/Editor/OwlClipStore.swift OwlLuna/Editor/OwlSymbolArchive.swift
python3 Verification/Verify-ClipPaste.py
run_suite OwlLayerLogic OwlLuna/Editor/OwlLayerLogic.swift
python3 Verification/Verify-LayerTransactions.py
run_suite OwlTrayPlacement OwlLuna/Editor/OwlTrayPlacement.swift
run_suite OwlWorkspace OwlLuna/Canvas/PageStackLayout.swift
run_suite OwlViewHistory OwlLuna/Editor/EditorPlace.swift
run_suite OwlTextAndPhotoGeometry OwlLuna/Editor/TextPlacement.swift OwlLuna/Editor/PhotoRun.swift
bash Verification/Verify-PenCollections.sh
python3 Verification/Verify-VideoExport.py
python3 Verification/Verify-VideoPanel.py
python3 Verification/Verify-HTMLBudget.py
python3 Verification/Verify-Recording.py
python3 Verification/Verify-BookmarkPlayback.py
run_suite OwlPressureProfile OwlLuna/Canvas/OwlPressureProfile.swift
# Exclude only the PageItem adaptor. This suite tests cell geometry and numbers.
mkdir "$scratch/input"
sed '/^extension PageItem/,$d' OwlLuna/Models/OwlTableE.swift > "$scratch/input/TableGeometry.swift"
run_suite OwlTable OwlLuna/Models/OwlTable.swift "$scratch/input/TableGeometry.swift"
python3 Verification/check_interaction.py
python3 Verification/check_chinese_ui.py
python3 Verification/check_document_reader.py --model
