#!/usr/bin/env bash
# J 工程层 Swift 测试（需 swiftc，mac/CI 跑；本机无 swiftc 时跑 python 镜像）。
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 \
  OwlLuna/Services/OwlMediaAdapter.swift \
  OwlLuna/Services/OwlCommandRouter.swift \
  OwlLuna/Services/OwlDocumentStore.swift \
  OwlLuna/Services/OwlUndoPolicy.swift \
  OwlLuna/Services/OwlGestureArbiter.swift \
  OwlLuna/Services/OwlOperationLog.swift \
  OwlLuna/Services/OwlPerformance.swift \
  Verification/OwlJEngineeringTests.swift \
  -o "$scratch/owl-j-tests"
"$scratch/owl-j-tests"
python3 Verification/run_all_j.py
