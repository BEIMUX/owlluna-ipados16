#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
{
  printf 'import Foundation\n'
  if [[ "$(uname -s)" == Darwin ]]; then
    printf 'import Combine\n'
  fi
  awk '/^struct PenCollection:/{active=1} /^struct PenCollectionsPanel:/{active=0} active' OwlLuna/Editor/OwlExtras.swift |
    if [[ "$(uname -s)" == Darwin ]]; then cat; else sed -e 's/: ObservableObject {/{/' -e 's/@Published //g'; fi
} > "$scratch/PenCollections.swift"
swiftc -swift-version 5 "$scratch/PenCollections.swift" OwlLuna/Editor/OwlToolOrder.swift Verification/OwlPenCollectionsTests.swift -o "$scratch/pen-collections-tests"
"$scratch/pen-collections-tests"
swiftc -swift-version 5 OwlLuna/Editor/OwlPenPreferences.swift Verification/OwlPenPreferencesTests.swift -o "$scratch/pen-preferences-tests"
"$scratch/pen-preferences-tests"
