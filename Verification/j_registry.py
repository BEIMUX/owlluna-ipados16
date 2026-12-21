"""J01 按编号回归登记表：从规格书全文生成 A01–H05/J01–J12 登记表并校验。

完成定义（J01）：每个编号对应设计图或参考图、行为描述、实现约束、
一个同编号回归场景；登记系统/设备/构建/样本/结果/证据；
缺真机验证统一记「待测」，不得以界面已出现代替验收——校验器强制：
结果=通过 必须有设备+构建+证据，否则报错。
用法：python3 j_registry.py [--check]  生成 j-output/回归登记表.{json,md} 并校验。
"""
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SPEC = HERE.parent.parent / "规格书全文.txt"
OUT = HERE / "j-output"
RESULTS = ["通过", "失败", "受阻", "不适用", "待测"]

# J01 迭代顺序：M1 可写 / M2 可回看 / M3 扩展；J 为工程验收贯穿各期。
M1 = ([f"A0{i}" for i in range(1, 7)] + [f"B0{i}" for i in range(1, 7)]
      + [f"C0{i}" for i in range(1, 7)] + [f"D0{i}" for i in range(1, 7)]
      + ["E05", "H01", "H02", "H05"])
M2 = [f"F0{i}" for i in range(1, 10)] + ["G01", "G02", "H03"]


def milestone(item_id: str) -> str:
    if item_id.startswith("J"):
        return "工程验收"
    if item_id in M1:
        return "M1 可写"
    if item_id in M2:
        return "M2 可回看"
    return "M3 扩展"


def parse_spec_titles() -> dict:
    text = SPEC.read_text(encoding="utf-8", errors="replace")
    titles = {}
    # 目录行：J01     开发范围和交付顺序                     工程表
    for m in re.finditer(r"^([A-HJ]\d{2})\s{2,}(\S.*?)\s{2,}\S", text, re.M):
        titles.setdefault(m.group(1), m.group(2).strip())
    return titles


def build_registry(existing: dict | None = None) -> dict:
    titles = parse_spec_titles()
    old = {e["id"]: e for e in (existing or {}).get("items", [])}
    items = []
    for item_id in sorted(titles):
        prev = old.get(item_id, {})
        items.append({
            "id": item_id,
            "title": titles[item_id],
            "milestone": milestone(item_id),
            "design_ref": prev.get("design_ref", ""),
            "behavior": prev.get("behavior", ""),
            "constraint": prev.get("constraint", ""),
            # 同编号回归场景：默认指向验收记录载体中同编号用例。
            "regression_scenario": prev.get("regression_scenario", f"验收记录用例 {item_id}"),
            "records": prev.get("records", [{
                "system": "", "device": "", "build": "", "sample": "",
                "result": "待测", "evidence": "",
            }]),
        })
    return {
        "baseline": "iPadOS 16.6",
        "m0": {
            "note": "M0 验证：目标机最小样例测笔延迟/PDF链接导出/含字幕取帧/外链加载/签名能力，保留测量录像与失败记录",
            "records": (existing or {}).get("m0", {}).get("records", []),
        },
        "items": items,
    }


def validate(registry: dict) -> list:
    errors = []
    ids = [e["id"] for e in registry["items"]]
    if len(ids) != len(set(ids)):
        errors.append("编号重复")
    expected = {f"{g}{n:02d}" for g, count in
                [("A", 6), ("B", 6), ("C", 8), ("D", 7), ("E", 8),
                 ("F", 9), ("G", 6), ("H", 5), ("J", 12)]
                for n in range(1, count + 1)}
    missing = expected - set(ids)
    extra = set(ids) - expected
    if missing:
        errors.append(f"缺编号: {sorted(missing)}")
    if extra:
        errors.append(f"多余编号: {sorted(extra)}")
    for e in registry["items"]:
        if not e["regression_scenario"]:
            errors.append(f"{e['id']} 缺同编号回归场景")
        if not e["records"]:
            errors.append(f"{e['id']} 无登记记录")
        for r in e["records"]:
            if r["result"] not in RESULTS:
                errors.append(f"{e['id']} 结果非法: {r['result']}")
            if r["result"] == "通过" and not (r["device"] and r["build"] and r["evidence"]):
                errors.append(f"{e['id']} 记通过但缺设备/构建/证据（缺真机应记待测）")
    return errors


def render_md(registry: dict) -> str:
    lines = ["# OwlLuna 按编号回归登记表（J01）", "",
             f"基线：{registry['baseline']}。结果只选 通过/失败/受阻/不适用/待测；"
             "缺真机验证记待测，不得以界面已出现代替验收。", "",
             "| 编号 | 标题 | 期 | 回归场景 | 系统 | 设备 | 构建 | 样本 | 结果 | 证据 |",
             "|---|---|---|---|---|---|---|---|---|---|"]
    for e in registry["items"]:
        for r in e["records"]:
            lines.append(
                f"| {e['id']} | {e['title']} | {e['milestone']} | {e['regression_scenario']} "
                f"| {r['system']} | {r['device']} | {r['build']} | {r['sample']} "
                f"| {r['result']} | {r['evidence']} |")
    counts = {}
    for e in registry["items"]:
        result = e["records"][-1]["result"]
        counts[result] = counts.get(result, 0) + 1
    lines += ["", "## 汇总", ""] + [f"- {k}：{v}" for k, v in sorted(counts.items())]
    return "\n".join(lines) + "\n"


def main() -> int:
    OUT.mkdir(exist_ok=True)
    registry_path = OUT / "回归登记表.json"
    existing = None
    if registry_path.exists():
        existing = json.loads(registry_path.read_text(encoding="utf-8"))
    registry = build_registry(existing)
    errors = validate(registry)
    registry_path.write_text(json.dumps(registry, ensure_ascii=False, indent=2),
                             encoding="utf-8")
    (OUT / "回归登记表.md").write_text(render_md(registry), encoding="utf-8")
    print(f"J01 登记表：{len(registry['items'])} 项 "
          f"(M1 {sum(1 for e in registry['items'] if e['milestone'].startswith('M1'))} / "
          f"M2 {sum(1 for e in registry['items'] if e['milestone'].startswith('M2'))} / "
          f"M3 {sum(1 for e in registry['items'] if e['milestone'].startswith('M3'))} / "
          f"J {sum(1 for e in registry['items'] if e['milestone'] == '工程验收')})")
    if errors:
        print("校验失败：")
        for e in errors:
            print(" -", e)
        return 1
    print("J01 校验通过：67 编号齐全、每项有同编号回归场景、通过必有真机证据")
    return 0


if __name__ == "__main__":
    sys.exit(main())
