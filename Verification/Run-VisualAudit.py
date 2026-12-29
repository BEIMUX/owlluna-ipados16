#!/usr/bin/env python3
"""在 macOS CI Runner 的 iPad 模拟器上运行 OwlVisualAuditTests 并导出全部真实渲染 PNG 截图。"""

import json
import time
import os
import signal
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


REQUIRED = {
    "01_home_library", "02_main_settings", "03_editor_landscape",
    "04_favorites_strip_bottom", "05_editor_portrait", "06_tools_grid_popover",
    "07_pen_five_tab_style", "08_layers_popover", "09_symbols_two_col_popover",
    "10_share_export_popover", "11_edit_menu_popover", "12_system_import_picker_open",
}
ALLOWED = REQUIRED | {"07b_pen_five_tab_layer", "06b_pick_function_tree", "07c_pen_advanced_options", "08b_pinned_mini_layers", "08c_pencil_quick_panel"}
SUMMARY = "visual_audit_summary.json"


def collect_screenshots(sim_data: Path, started: float, output: Path) -> bool:
    # Use just one runner container. Do not combine partial results across tests.
    summaries = [p for p in sim_data.glob("Containers/Data/Application/*/tmp/owl_visual_shots/" + SUMMARY)
                 if p.is_file() and p.stat().st_mtime >= started]
    if not summaries:
        print("VISUAL_AUDIT_MISSING=no fresh summary", flush=True)
        return False
    report = max(summaries, key=lambda p: p.stat().st_mtime)
    try:
        records = json.loads(report.read_text())
    except (ValueError, OSError) as exc:
        print(f"VISUAL_AUDIT_INVALID={exc}", flush=True)
        return False
    if not isinstance(records, list):
        return False
    output.mkdir(parents=True, exist_ok=True)
    diagnostic = report.with_name("diagnostic_editor_entry.png")
    if diagnostic.is_file() and diagnostic.stat().st_mtime >= started:
        shutil.copy2(diagnostic, output / diagnostic.name)
    seen, clipped = set(), set()
    for row in records:
        step = row.get("step") if isinstance(row, dict) else None
        if not isinstance(step, str) or step not in ALLOWED or step in seen or row.get("file") != step + ".png":
            return False
        item = report.with_name(row["file"])
        if not item.is_file() or item.stat().st_mtime < started:
            continue
        with item.open("rb") as png:
            if png.read(8) != b"\x89PNG\r\n\x1a\n":
                continue
        shutil.copy2(item, output / item.name)
        seen.add(step)
        if row.get("headerClipped") is not False:
            clipped.add(step)
    shutil.copy2(report, output / SUMMARY)
    missing = REQUIRED - seen
    print(f"VISUAL_AUDIT_IMAGES={len(seen & REQUIRED)}/12 missing={sorted(missing)} clipped={sorted(clipped)}", flush=True)
    return not missing and not clipped


def main() -> int:
    dev = pick_ipad_simulator()
    if dev is None:
        return 1

    udid = dev["udid"]
    name = dev["name"]
    print(f"VISUAL_AUDIT=RUN ({name} / {udid})", flush=True)

    if dev.get("state") != "Booted":
        subprocess.run(["xcrun", "simctl", "boot", udid], check=False, timeout=90)

    options = [
        "-project", "OwlLuna.xcodeproj",
        "-scheme", "OwlLunaEditorSmoke",
        "-configuration", "Debug",
        "-destination", f"platform=iOS Simulator,id={udid}",
        "-parallel-testing-enabled", "NO",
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

    # Building the simulator app took 42 minutes on the Build 56 Intel runner.
    # Use one build, then give each independent check its own time budget.
    def phase(name: str, minutes: int, test: str | None = None) -> int:
        print(f"VISUAL_AUDIT_CHECK={name}", flush=True)
        action = "test-without-building" if test else "build-for-testing"
        selection = [f"-only-testing:{test}"] if test else []
        status = run_phase(action, options, selection, time.monotonic() + 60 * minutes)
        print(f"VISUAL_AUDIT_RESULT={name} code={status}", flush=True)
        return status

    build = phase("compile", 50)
    if build:
        print(f"VISUAL_AUDIT=INCOMPLETE (compile={build})", flush=True)
        return build
    p0 = phase("p0", 3, "OwlLunaTests/OwlEraserTests")
    storage = phase("storage", 4, "OwlLunaTests/OwlFileImportTests")
    editor = "OwlLunaUITests/OwlEditorTouchSmokeTests/"
    picker_start = time.time()
    picker = phase("picker", 8, editor + "testImportPickerFromMoreAndInsertCanReopenAfterCancel")
    sim_data = Path.home() / "Library/Developer/CoreSimulator/Devices" / udid / "data"
    # Separate evidence from the isolated seeded test. Never count diagnostic
    # screenshots as a passing UI assertion or a gallery frame.
    for entry in ("word", "more", "insert", "importWord", "importPDF", "importImage"):
        for image in sim_data.glob(f"Containers/Data/Application/*/tmp/picker_{entry}.png"):
            if image.is_file() and image.stat().st_mtime >= picker_start:
                OUT_DIR.mkdir(parents=True, exist_ok=True)
                shutil.copy2(image, OUT_DIR / image.name)
    started = time.time()
    gallery = phase("gallery", 10, "OwlLunaUITests/OwlVisualAuditTests/testCaptureFullZoomNotesParityGallery")
    complete = collect_screenshots(sim_data, started, OUT_DIR)
    menu = phase("menu", 5, editor + "testEditMenuCanOpenAndScroll")
    if p0 or storage or picker or gallery or menu or not complete:
        print(f"VISUAL_AUDIT=INCOMPLETE (p0={p0}, storage={storage}, picker={picker}, gallery={gallery}, menu={menu})", flush=True)
        return p0 or storage or picker or gallery or menu or 1
    print("VISUAL_AUDIT=PASS", flush=True)
    return 0


def run_phase(action: str, options: list[str], tests: list[str], deadline: float) -> int:
    remaining = deadline - time.monotonic()
    if remaining <= 0:
        return 124
    print(f"VISUAL_AUDIT_PHASE={action} budget={remaining:.0f}s", flush=True)
    with subprocess.Popen(["xcodebuild", action, *options, *tests], cwd=ROOT, start_new_session=True) as proc:
        try:
            return proc.wait(timeout=remaining)
        except subprocess.TimeoutExpired:
            print(f"VISUAL_AUDIT=TIMEOUT ({action})", flush=True)
            try:
                os.killpg(proc.pid, signal.SIGTERM)
                proc.wait(timeout=8)
            except ProcessLookupError:
                pass
            except subprocess.TimeoutExpired:
                proc.kill()
            return 124


if __name__ == "__main__":
    raise SystemExit(main())
