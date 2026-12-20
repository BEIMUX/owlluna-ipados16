#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
{
  printf 'import Foundation\nimport Combine\n'
  awk '/^struct PenCollection:/{active=1} /^struct PenCollectionsPanel:/{active=0} active' OwlLuna/Editor/OwlExtras.swift
} > "$scratch/PenCollections.swift"
swiftc -swift-version 5 "$scratch/PenCollections.swift" OwlLuna/Editor/OwlToolOrder.swift Verification/OwlPenCollectionsTests.swift -o "$scratch/pen-collections-tests"
"$scratch/pen-collections-tests"
swiftc -swift-version 5 OwlLuna/Editor/OwlPenPreferences.swift Verification/OwlPenPreferencesTests.swift -o "$scratch/pen-preferences-tests"
"$scratch/pen-preferences-tests"
