#!/usr/bin/env python3
"""静态中文化完整性门禁：禁止新增未配备简体中文翻译的英文 UI 字面量。"""

import glob
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent.parent
XCSTRINGS = ROOT / "OwlLuna/Resources/Localizable.xcstrings"

ALLOWED_TECH_TOKENS = {
    "PDF", "PNG", "JPEG", "JPG", "SVG", "HTML", "DOCX", "PPTX", "XLSX",
    "DOC", "PPT", "XLS", "CSV", "TSV", "Markdown", "JSON", "ZND", "ZNDPZ",
    "OwlLuna", "ZoomNotes", "iCloud", "iCloud Drive", "YouTube", "Bilibili",
    "Safari", "LaTeX", "OCR", "AI", "RGB", "HEX", "HSB", "Apple Pencil",
    "URL", "MP4", "MOV", "M4V", "iPad", "iPadOS", "Mac",
}

UI_CALL_PATTERN = re.compile(
    r'(?:Text|Label|Button|Section|SettingsSection|Toggle|Picker|TextField|Menu|'
    r'\.navigationTitle|\.notice|\.alert|\.confirmationDialog|\.owlClampedAlert)'
    r'\(\s*"([A-Za-z][^"]{1,80})"'
)


def main() -> int:
    data = json.loads(XCSTRINGS.read_text(encoding="utf-8"))
    strings = data.get("strings", {})

    failures: list[str] = []
    for path_str in sorted(glob.glob(str(ROOT / "OwlLuna/**/*.swift"), recursive=True)):
        rel = Path(path_str).relative_to(ROOT)
        content = Path(path_str).read_text(encoding="utf-8")
        for idx, line in enumerate(content.splitlines(), start=1):
            for match in UI_CALL_PATTERN.finditer(line):
                literal = match.group(1).strip()
                if (
                    literal in ALLOWED_TECH_TOKENS
                    or "\\(" in literal
                    or re.search(r"[\u4e00-\u9fff]", literal)
                    or literal.startswith(("chevron.", "arrow.", "square.", "plus.", "xmark.", "doc.", "line."))
                ):
                    continue
                zh = (
                    strings.get(literal, {})
                    .get("localizations", {})
                    .get("zh-Hans", {})
                    .get("stringUnit", {})
                    .get("value")
                )
                if not zh:
                    failures.append(f"{rel}:{idx}: 未汉化英文 UI 字面量 {literal!r}")

    if failures:
        print("FAIL: 检测到未配备 zh-Hans 翻译的英文 UI 字面量：", file=sys.stderr)
        for item in failures:
            print("  " + item, file=sys.stderr)
        return 1

    print(f"PASS: UI 中文化门禁通过（共核验 {len(strings)} 条本地化词条，0 处英文漏译）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
