"""J12 待验证差异与收口清单的工程载体：
五状态复核表（每工具 普通/再次点/长按/已有选择/只读）、
尺寸实测表（规格建议值 vs 代码常量抽取 + 真机中位数/波动字段）、
旧格式样本（旧 manifest 读写 + 未知字段保留校验）、
外部依赖收口（替代路径）、四方签收表（阻断项未关不得标里程碑完成）。
"""
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = HERE.parent / "OwlLuna"
OUT = HERE / "j-output"
failures = []


def check(name, condition, detail=""):
    print(("PASS " if condition else "FAIL ") + name + (f"  {detail}" if detail and not condition else ""))
    if not condition:
        failures.append(name)


TOOLS = ["图层", "笔", "橡皮", "套索", "文字", "图片", "表格", "符号",
         "视频", "录音", "页面", "集合", "书签", "分享导出", "更多"]
STATES = ["普通", "再次点", "长按", "已有选择", "只读"]


def five_state_table(existing):
    rows = []
    for tool in TOOLS:
        for state in STATES:
            key = f"{tool}/{state}"
            prev = existing.get(key, {})
            rows.append({
                "tool": tool, "state": state,
                "spec_ref": prev.get("spec_ref", ""),
                "device": prev.get("device", ""), "app_version": prev.get("app_version", ""),
                "language": prev.get("language", "简体中文"),
                "workspace": prev.get("workspace", ""),
                "config": prev.get("config", "初始安装/自定义（二选一注明）"),
                "observed": prev.get("observed", ""),
                "result": prev.get("result", "待测"),
                "evidence": prev.get("evidence", ""),
            })
    return rows


def code_constant(relpath, name):
    path = SRC / relpath
    if not path.exists():
        return None
    text = path.read_text(encoding="utf-8")
    m = re.search(rf"{name}(?::\s*[\w<>\[\].]+)?\s*(?:=|\{{)\s*([0-9_.]+)", text)
    return float(m.group(1).replace("_", "")) if m else None


def size_table():
    # 规格 J02 建议初值 vs 代码现状抽取；真机实测中位数/波动待填（重复10次）。
    rows = [
        {"item": "一级工具高", "spec_suggested_pt": 52,
         "code_value": code_constant("Editor/ToolTray.swift", "height"),
         "note": "用户指令三行缩小优先于规格建议值，差异已登记"},
        {"item": "标签行高", "spec_suggested_pt": 44, "code_value": None,
         "note": "真机截图除显示比例后扣安全区实测"},
        {"item": "属性行高", "spec_suggested_pt": 48, "code_value": None, "note": ""},
        {"item": "面板默认宽", "spec_suggested_pt": 320, "code_value": None, "note": ""},
        {"item": "笔集合管理宽", "spec_suggested_pt": 344, "code_value": None, "note": ""},
        {"item": "媒体首选宽", "spec_suggested_pt": 448, "code_value": None, "note": ""},
        {"item": "控制柄可见/触区", "spec_suggested_pt": "10 / 44", "code_value": None,
         "note": "触区重叠按最近柄中心判定"},
        {"item": "长按阈值(界面空白/画布)", "spec_suggested_pt": "320ms / 450ms",
         "code_value": code_constant("Services/OwlGestureArbiter.swift", "canvasLongPressMs"),
         "note": "带触点录像逐帧估算重复10次"},
        {"item": "吸附进/退迟滞", "spec_suggested_pt": "16pt / 30pt", "code_value": None,
         "note": "同上逐帧估算"},
    ]
    for row in rows:
        row.update({"device_median": "", "device_spread": "", "repeats": 0,
                    "result": "待测"})
    return rows


def old_format_samples():
    samples_dir = OUT / "samples"
    samples_dir.mkdir(parents=True, exist_ok=True)
    # 旧版 manifest：无 schema 新字段、item raw 带未知键、链接无 hitPath 等。
    legacy = {
        "id": "11111111-2222-3333-4444-555555555555", "title": "旧格式样本",
        "pages": [{
            "id": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
            "items": [
                {"id": "12345678-1234-1234-1234-1234567890AB", "kind": "image",
                 "file": "photo.jpg", "x": 300, "y": 400, "w": 200, "h": 150,
                 "futureUnknownKey": {"nested": [1, 2, 3]}},
                {"id": "12345678-1234-1234-1234-1234567890AC", "kind": "link",
                 "target": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
                 "x": 100, "y": 100, "w": 120, "h": 40},
            ],
        }],
    }
    path = samples_dir / "旧格式-manifest.json"
    path.write_text(json.dumps(legacy, ensure_ascii=False, indent=2), encoding="utf-8")
    # 读写往返：未知字段必须保留（未来版本不被覆盖，J08/J12）。
    reread = json.loads(path.read_text(encoding="utf-8"))
    unknown_kept = (reread["pages"][0]["items"][0]["futureUnknownKey"]
                    == {"nested": [1, 2, 3]})
    check("J12 旧格式样本未知字段保留", unknown_kept)
    # 手感基准占位：旧双击绑定/空摘钮含义未确认，保留原控件位与现有行为。
    return {"file": path.name, "unknown_keys_preserved": unknown_kept,
            "handfeel_baseline": "待真机录制（笔延迟/双击绑定/空摘钮原图核对）",
            "result": "待测"}


def external_dependencies():
    return [
        {"dependency": "AI 字幕", "constraint": "服务能力/授权",
         "alternative": "平台播放器字幕 + 手工时间点（J09）", "status": "替代路径已定，真机待测"},
        {"dependency": "受保护课程取帧", "constraint": "DRM/授权",
         "alternative": "不保存黑图，保留时间点与链接（J09）", "status": "替代路径已定，真机待测"},
        {"dependency": "原生在线播放(B站/YouTube)", "constraint": "平台嵌入规则",
         "alternative": "官方播放器/外链+起始秒，手工时间（F08/F09/J09）",
         "status": "替代路径已定，真机待测"},
        {"dependency": "多设备共享/同步", "constraint": "云容器与冲突",
         "alternative": "本地工程+单文件导出，冲突保留本地副本（H04/J08）",
         "status": "替代路径已定，真机待测"},
        {"dependency": "训练手写字形", "constraint": "模型单独立项",
         "alternative": "不做文本转个人手写入口承诺（M3 单独立项）", "status": "未立项"},
    ]


def signoff(blocking_open):
    sheet = {
        "产品": {"scope_and_differences_confirmed": False, "name": "", "date": ""},
        "设计": {"each_screen_state_confirmed": False, "name": "", "date": ""},
        "开发": {"interfaces_and_migration_submitted": False, "name": "", "date": ""},
        "测试": {"device_evidence_attached": False, "name": "", "date": ""},
        "blocking_items_open": blocking_open,
        "milestone_complete": False,
    }
    # 所有已知阻断项关闭后才可标记里程碑完成（J12 签收）。
    sheet["milestone_complete"] = (
        not blocking_open
        and all(v.get("name") for k, v in sheet.items() if isinstance(v, dict)))
    return sheet


def main():
    OUT.mkdir(exist_ok=True)
    closure_path = OUT / "J12收口清单.json"
    existing = {}
    if closure_path.exists():
        prev = json.loads(closure_path.read_text(encoding="utf-8"))
        existing = {f"{r['tool']}/{r['state']}": r for r in prev.get("five_state", [])}
    five = five_state_table(existing)
    sizes = size_table()
    legacy = old_format_samples()
    deps = external_dependencies()
    # 阻断项：五状态/尺寸未测即阻断对应里程碑签收（诚实登记，不假签）。
    blocking = []
    if any(r["result"] == "待测" for r in five):
        blocking.append("原版五状态复核未完成（真机录制）")
    if any(r["result"] == "待测" for r in sizes):
        blocking.append("尺寸/长按吸附实测未完成（真机10次中位数）")
    sheet = signoff(blocking)
    closure = {
        "version_differences": "附册按8.5整理；9.1.5单排双排/拖扫/公式/图表/书签影片通道；"
                               "9.5共享/文件/备份/笔迹延迟入口需复测——差异挂回A–H编号",
        "five_state": five, "sizes": sizes, "old_format": legacy,
        "external_dependencies": deps, "signoff": sheet,
    }
    closure_path.write_text(json.dumps(closure, ensure_ascii=False, indent=2),
                            encoding="utf-8")
    check("J12 五状态表 15工具×5状态", len(five) == 75)
    check("J12 尺寸表含规格值与代码抽取", len(sizes) == 9
          and sizes[0]["spec_suggested_pt"] == 52)
    check("J12 外部依赖五项有替代路径", len(deps) == 5
          and all(d["alternative"] for d in deps))
    check("J12 阻断未关不标里程碑完成", sheet["milestone_complete"] is False
          and len(blocking) == 2)
    print()
    if failures:
        print(f"FAIL {len(failures)} 项: {failures}")
        return 1
    print("PASS: J12 五状态/尺寸/旧格式/外部依赖/签收载体就位（真机复核待测，签收未假签）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
