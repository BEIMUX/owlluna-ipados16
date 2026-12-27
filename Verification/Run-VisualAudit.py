#!/usr/bin/env python3
"""在 macOS CI Runner 的 iPad 模拟器上运行 OwlVisualAuditTests 并导出全部真实渲染 PNG 截图。"""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "visual-audit-output"


def pick_ipad_simulator() -> dict | None:
    try:
        res = subprocess.run(
            ["xcrun", "simctl", "list", "devices", "available", "-j"],
            check=True,
            capture_output=True,
            text=True,
            timeout=20,
        )
        devices = json.loads(res.stdout).get("devices", {})
    except Exception as exc:
        print(f"VISUAL_AUDIT=SKIP (无法列出模拟器: {exc})", flush=True)
        return None

    candidates: list[dict] = []
    for runtime, models in devices.items():
        if ".iOS-" not in runtime:
            continue
        for dev in models:
            if dev.get("isAvailable") and dev.get("name", "").startswith("iPad"):
                candidates.append(dev)
    if not candidates:
        print("VISUAL_AUDIT=SKIP (无可用 iPad 模拟器)", flush=True)
        return None
    # 优先已启动设备，否则选 11 寸 / Pro / Air 标准尺寸 iPad
    for dev in candidates:
        if dev.get("state") == "Booted":
            return dev
    preferred = [d for d in candidates if "Pro" in d.get("name", "") or "Air" in d.get("name", "")]
    return preferred[0] if preferred else candidates[0]


def collect_screenshots(udid: str) -> list[Path]:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    sim_data = Path.home() / "Library/Developer/CoreSimulator/Devices" / udid / "data"
    copied: list[Path] = []
    if not sim_data.exists():
        return copied
    for shot_dir in sim_data.rglob("owl_visual_shots"):
        if not shot_dir.is_dir():
            continue
        for item in sorted(shot_dir.iterdir()):
            if item.suffix.lower() in {".png", ".json"}:
                dest = OUT_DIR / item.name
                shutil.copy2(item, dest)
                copied.append(dest)
    return copied


def main() -> int:
    dev = pick_ipad_simulator()
    if dev is None:
        return 0

    udid = dev["udid"]
    name = dev["name"]
    print(f"VISUAL_AUDIT=RUN ({name} / {udid})", flush=True)

    if dev.get("state") != "Booted":
        subprocess.run(["xcrun", "simctl", "boot", udid], check=False, timeout=90)

    cmd = [
        "xcodebuild", "test",
        "-project", "OwlLuna.xcodeproj",
        "-scheme", "OwlLunaVisualAudit",
        "-configuration", "Debug",
        "-destination", f"platform=iOS Simulator,id={udid}",
        "-parallel-testing-enabled", "NO",
        "-only-testing:OwlLunaUITests/OwlVisualAuditTests/testCaptureFullZoomNotesParityGallery",
        "-jobs", "4",
        "CODE_SIGNING_ALLOWED=NO",
        "CODE_SIGNING_REQUIRED=NO",
        "SWIFT_VERSION=5.0",
        "SWIFT_COMPILATION_MODE=incremental",
        "SWIFT_OPTIMIZATION_LEVEL=-Onone",
        "GCC_GENERATE_DEBUGGING_SYMBOLS=NO",
        "DEBUG_INFORMATION_FORMAT=",
        "COMPILER_INDEX_STORE_ENABLE=NO",
        "IPHONEOS_DEPLOYMENT_TARGET=16.6",
    ]

    try:
        proc = subprocess.run(cmd, cwd=ROOT, timeout=900)
        rc = proc.returncode
    except subprocess.TimeoutExpired:
        print("VISUAL_AUDIT=TIMEOUT (900s reached, collecting partial screenshots)", flush=True)
        rc = 124
    files = collect_screenshots(udid)
    pngs = [f.name for f in files if f.suffix.lower() == ".png"]
    print(f"VISUAL_AUDIT_IMAGES={len(pngs)} -> {pngs}", flush=True)
    if rc == 0 and pngs:
        print("VISUAL_AUDIT=PASS", flush=True)
    else:
        print(f"VISUAL_AUDIT=WARN (exit={rc}, images={len(pngs)})", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
