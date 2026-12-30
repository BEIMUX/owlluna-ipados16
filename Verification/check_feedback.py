"""Check feedback routing and coverage, never app behavior."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
handoff = (ROOT / "OwlLuna-Codex-Handoff-ZH.md").read_text()
ledger = (ROOT / "Docs/ZoomNotesParity/Feedback.md").read_text()
issues = handoff.split("## 2026-12-23 Build 47 真机实测", 1)[1].split("## 最新排期", 1)[0]
plan = handoff.split("## 最新排期", 1)[1].split("## 双 Agent", 1)[0]
expected = {48: {13, *range(16, 22), 25, 27, 28, 29}, 49: {11, 12, 14, 15, 22, 23, 24, 30},
            50: set(range(1, 11)), 51: {26}}
found = {}
for row in issues.splitlines():
    if not re.match(r"^\| \d+ \|", row):
        continue
    cells = row.strip("|").split(" | ")
    number = int(cells[0])
    if number in found or not cells[-1].strip() or not cells[2].strip():
        raise SystemExit(f"缺失内容或重复编号 {number}")
    found[number] = cells[-2].strip()
if set(found) != set(range(1, 31)):
    raise SystemExit("原始反馈编号必须完整保留 1–30")
for build, numbers in expected.items():
    label = f"Build {build}"
    row, = [r for r in plan.splitlines() if r.startswith(f"| {label} |")]
    listed = set()
    for segment in row.strip("| ").split(" | ")[-1].split("、"):
        bounds = list(map(int, segment.split("–")))
        listed.update(range(bounds[0], bounds[-1]+1))
    if {n for n, b in found.items() if b == label} != numbers or listed != numbers:
        raise SystemExit(f"{label} 总账与确认顺序不符，请核对用户决议")
ids = re.findall(r"^\| ([A-Z]+-\d+) \|", ledger, re.M)
required = {f"IMP-{i:02}" for i in range(1, 9)} | {
    "EXP-01", "HOME-01", "HOME-02", "SET-01", "VID-01", "REG-01", "REG-02", "REG-03"}
if required.difference(ids) or len(ids) != len(set(ids)):
    raise SystemExit(f"专项编号重复或缺失 {required.difference(ids)}")
assert sorted(re.findall(r"^\| (W57-\d+) \|", ledger, re.M)) == [f"W57-{n}" for n in range(1,5)]
assert sorted(re.findall(r"^\| (B61-\d+) \|", ledger, re.M)) == [f"B61-{n}" for n in range(1,4)]
print("Build 57 四项及 Build 61 三项新增反馈均已登记。")
print(f"原始反馈 {len(found)} 项，专项及约束 {len(ids)} 条。仅核对台账。")
