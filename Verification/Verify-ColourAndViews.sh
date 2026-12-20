#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 OwlLuna/Editor/OwlPenPreferences.swift Verification/OwlPenPreferencesTests.swift -o "$scratch/pen-preferences-tests"
"$scratch/pen-preferences-tests"
swiftc -swift-version 5 OwlLuna/Editor/EditorPlace.swift Verification/OwlViewHistoryTests.swift -o "$scratch/view-history-tests"
"$scratch/view-history-tests"
