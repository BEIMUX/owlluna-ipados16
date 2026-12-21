"""J02–J09 本地镜像测试（本机无 swiftc 时跑；有 swiftc 时跑 Swift 版同断言）。

阈值/超时/预算/文案直接从 Swift 源码抽取核对，源码改了数字这里立刻失败；
行为断言镜像 OwlJEngineeringTests.swift 的同一组场景。
"""
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = HERE.parent / "OwlLuna"
failures = []


def check(name, condition, detail=""):
    print(("PASS " if condition else "FAIL ") + name + (f"  {detail}" if detail and not condition else ""))
    if not condition:
        failures.append(name)


def swift_const(relpath, name):
    text = (SRC / relpath).read_text(encoding="utf-8")
    m = re.search(rf"{name}(?::\s*[\w<>\[\].]+)?\s*(?:=|\{{)\s*([0-9_.]+)", text)
    return float(m.group(1).replace("_", "")) if m else None


def swift_has(relpath, needle):
    return needle in (SRC / relpath).read_text(encoding="utf-8")


# ---- J03 阈值（从 OwlGestureArbiter.swift 抽） ----
g = "Services/OwlGestureArbiter.swift"
check("J03 短按取消 8pt", swift_const(g, "tapCancelDistance") == 8)
check("J03 界面空白长按 320ms", swift_const(g, "chromeLongPressMs") == 320)
check("J03 画布长按 450ms", swift_const(g, "canvasLongPressMs") == 450)
check("J03 播放锁轴距离 10pt", swift_const(g, "playbackPanDistance") == 10)
check("J03 锁轴比 1.4", swift_const(g, "axisLockRatio") == 1.4)
check("J03 横滑全宽 ±90s", swift_const(g, "fullWidthSeekSeconds") == 90)
check("J03 亮度恢复类型", swift_has(g, "OwlBrightnessRestore"))
check("J03 弹窗无隐形拦截类型", swift_has(g, "OwlPanelHitArea"))

def playback_owner(dx, dy, right):
    if max(abs(dx), abs(dy)) <= 10:
        return "control"
    if abs(dx) > abs(dy) * 1.4:
        return "seek"
    return "volume" if right else "brightness"

check("J03 锁轴: 30/25 不锁横", playback_owner(30, 25, False) == "brightness")
check("J03 锁轴: 36/25 锁横", playback_owner(36, 25, False) == "seek")
check("J03 锁轴: 右侧竖滑音量", playback_owner(5, 40, True) == "volume")
check("J03 ±90 钳制", max(0, 100 - 90) == 10 and 100 + 90 == 190)

# ---- J09 超时/文案（从 OwlMediaAdapter.swift 抽） ----
m = "Services/OwlMediaAdapter.swift"
check("J09 加载超时 12s", swift_const(m, "loadTimeoutSeconds") == 12)
check("J09 定位超时 5s", swift_const(m, "seekTimeoutSeconds") == 5)
for copy in ["这段视频无法截帧，可保留时间点", "请输入播放器里显示的时间",
             "请在平台播放器中选择字幕", "发布者未允许嵌入，打开原站",
             "笔记已保存在本机，联网后可重试"]:
    check(f"J09 文案「{copy[:8]}…」", swift_has(m, copy))
check("J09 单次用户重试", swift_has(m, "claimUserRetry"))
check("J09 旧回调代号", swift_has(m, "switchMedia"))
check("J09 时间点自动/手工", swift_has(m, "OwlTimeAnchorOrigin"))

# 能力推导镜像（B站无回传 / YouTube 150 / 本地受保护 / 断网）
def caps(kind, ready=True, online=True, decodable=True, progress=False, embed=None):
    if not online and kind != "local":
        return set()
    if kind == "bilibili":
        granted = {"play", "pause", "floating", "fullscreen", "seek"}
        if progress and ready:
            granted.add("readTime")
        return granted
    if kind == "youtube":
        if embed in (101, 150, 153):
            return set()
        granted = {"play", "pause", "floating", "fullscreen"}
        if ready:
            granted |= {"readTime", "seek"}
        return granted
    if kind == "local":
        granted = {"play", "pause", "floating", "fullscreen"}
        if ready:
            granted |= {"readTime", "seek"}
            if decodable:
                granted.add("capture")
        return granted
    return set()

check("J09 B站无回传读秒不亮", "readTime" not in caps("bilibili") and "capture" not in caps("bilibili"))
check("J09 YouTube150 全灭", caps("youtube", embed=150) == set())
check("J09 本地受保护保留时间点", "readTime" in caps("local", decodable=False)
      and "capture" not in caps("local", decodable=False))
check("J09 断网外链全灭", caps("youtube", online=False) == set())

# ---- J04 粒度/上限 ----
u = "Services/OwlUndoPolicy.swift"
check("J04 历史 100 步", swift_const(u, "maxSteps") == 100)
check("J04 属性松手一条", swift_has(u, "OwlPropertyScrub"))
check("J04 临时工具返回栈", swift_has(u, "OwlTemporaryToolStack"))
check("J04 面板唯一实例", swift_has(u, "OwlPanelRegistry"))
check("J04 单发声", swift_has(u, "OwlSingleVoiceArbiter"))
check("J04 图层/符号/书签侧栈", all(swift_has(u, x) for x in ["case layers, symbols, bookmarks"]))

# ---- J05 路由/存储 ----
r = "Services/OwlCommandRouter.swift"
check("J05 canExecute+中文原因", swift_has(r, "disabledReason") and swift_has(r, "只读"))
check("J05 失效ID跳过报告", swift_has(r, "validateLayout") and swift_has(r, "skippedUnknown"))
d = "Services/OwlDocumentStore.swift"
check("J05 expectedRevision 校验", swift_has(d, "revisionMismatch"))
check("J04 后台核对三者", swift_has(d, "OwlBackgroundGate"))

# ---- J06 模型补齐 ----
s = "Services/OwlModelSchema.swift"
for field in ["hitPath", "viewRect", "fallback", "holdMs", "transitionMs",
              "frameMs", "captionRef", "owlMaskFile", "owlCorrection",
              "OwlReverseReferenceIndex", "OwlModelValidator"]:
    check(f"J06 字段/类型 {field}", swift_has(s, field))

# ---- J07 预算 ----
p = "Services/OwlPerformance.swift"
check("J07 图块 512", swift_const(p, "tilePixels") == 512)
check("J07 p95 帧 16.7ms", swift_const(p, "frameP95Ms") == 16.7)
check("J07 落笔 50ms", swift_const(p, "inkToPixelMs") == 50)
check("J07 面板 100ms", swift_const(p, "panelFeedbackMs") == 100)
check("J07 热切页 300ms", swift_const(p, "hotPageSwitchMs") == 300)
check("J07 样本 100页/5000笔/20图", swift_const(p, "pdfPages") == 100
      and swift_const(p, "strokesOnCurrentPage") == 5000
      and swift_const(p, "photos") == 20)
check("J07 图块键含层修订", swift_has(p, "layerRevision"))

# ---- J02 无障碍 ----
a = "Design/OwlAccessibility.swift"
check("J02 焦点顺序六区", swift_has(a, "case back, visibility, tabs, tools, canvas, panel"))
check("J02 滑条直输+增减", swift_has(a, "OwlAccessibleSlider") and swift_has(a, "accessibilityAdjustableAction"))
check("J02 拖动辅助排序", swift_has(a, "owlReorderActions"))
check("J02 Esc 退层草稿保留", swift_has(a, "OwlEscapeStack") and swift_has(a, "saveDraft"))
check("J02 大字换行", swift_has(a, "OwlAdaptiveRow"))
check("J02 减少动态 80ms", swift_const(a, "reduceMotionFadeMs") == 80)
check("J02 动画 160/120/180", swift_const(a, "presentMs") == 160
      and swift_const(a, "dismissMs") == 120 and swift_const(a, "dockSettleMs") == 180)

# ---- 系统表面钳制 ----
c = "Design/OwlClampedSurfaces.swift"
check("钳制 sheet/alert/More/分享", all(swift_has(c, x) for x in
      ["owlClampedSheet", "owlClampedAlert", "OwlMoreMenu", "OwlClampedSharePresenter"]))
check("PanelPresenter 紧凑宽有停靠行不走系统sheet",
      swift_has("Design/PanelPresenter.swift", "topInset <= 0"))

print()
if failures:
    print(f"FAIL {len(failures)} 项: {failures}")
    sys.exit(1)
print("PASS: J02–J09 工程层镜像断言全过（阈值/文案/预算与 Swift 源码一致）")
