#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 OwlLuna/Editor/OwlPenPreferences.swift Verification/OwlPenPreferencesTests.swift -o "$scratch/pen-preferences-tests"
"$scratch/pen-preferences-tests"
for source in OwlLuna/Editor/EditorPlace.swift Verification/OwlViewHistoryTests.swift; do
    if [[ "$(uname -s)" == Linux ]]; then
        sed 's/^import CoreGraphics$/import Foundation/' "$source" > "$scratch/$(basename "$source")"
    else
        cp "$source" "$scratch/"
    fi
done
swiftc -swift-version 5 "$scratch/EditorPlace.swift" "$scratch/OwlViewHistoryTests.swift" -o "$scratch/view-history-tests"
"$scratch/view-history-tests"
