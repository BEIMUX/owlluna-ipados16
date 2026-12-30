# Build 61 实施与验收规格卡 · 阶段 Z2（书写/橡皮五项过滤 + 按图层名跨本路由 + 统一合集 Dock 条 `→N` + 选区吸附与仅底图抓图）

> **制定记录**：`[Antigravity · Gemini Carbon (档位 High / Effort 1.00)]` 于 `2026-12-30 12:45 UTC` 基于已独立二次验真的 `Build 60`（源码 `a214ddc` / 模拟器复验 `0b10419` / IPA `461cc51` / 报告 `cd89572` 17 张高清截图全绿）复核制定，并推送至主交接分支 `origin/codex/owlluna-handoff`。
> **基准分支**：从 `origin/codex/owlluna-handoff`（含 `a214ddc` 应用源码与 `0b10419` 模拟器套件）新建 `codex/ipad16-build61`。

---

## 一、Build 60 双 Agent 交叉复核结论与 2 处模拟器截图视觉微调（纳入 Build 61 第一步顺手清零）

### 1. Build 60 独立验真结论（通过）
- **IPA 二次验真通过**：独立检出 `origin/ipa-build-60` 的 `OwlLuna-Build60-iPadOS16.6-a214ddcab9db-unsigned.ipa`（`28,809,344` 字节，SHA-256 `acf1e26727b86284d96cd160840df0c210eac325646ff639eceafea8efdc5c06`），`sha256sum -c` 与 `verify_release_ipa.py` 校验主程序及小组件均为 `iOS 16.6 / ARM64 / build 60`。
- **源码防线复核通过**：`Verify-Build60.py` 已锁死五大 P0 契约（`P0-1` 锁定层不可为 `current` 且按页禁选、`P0-2` 双击默认常驻橡皮且 `canErase` 解耦与路径归一化、`P0-3` 全仓零 `color: .clear` 透明墨水与零抬笔矩阵替换、`P0-4` `OwlOutsideTouch` 外部点击与落笔收起未固定卡、`P0-5` 全仓零 SwiftUI `.alert`/`.confirmationDialog` 统一走 `OwlSystemAlertPresenter` 原生串行 `UIAlertController`）。**严禁在后续阶段破坏 `Verify-Build60.py` 的任何一条断言！**

### 2. 逐张审视 Build 60 模拟器 17 张高清真图发现的 2 处底栏重叠细节（必须在 Build 61 一并修复）
经逐张查看 `origin/ci-reports:visual-audit/build-60/*.png`：
- `03_editor_landscape.png`、`06b_pick_function_tree.png`、`07_pen_five_tab_style.png`、`07c_pen_advanced_options.png`、`08b_pinned_mini_layers.png` 排版与录屏真图高度一致，录音栏与首页右侧完整保持原状未动，左下页面竖条与回到纸面/常用按钮无遮挡。
- **待修视觉瑕疵（底栏重叠）**：
  1. 在 `08c_pencil_quick_panel.png`（`OwlLuna/Editor/ZNPencilQuickPanel.swift`）中，底部 `ZNPanelFooter`（`基本 | 一切` + `锁定`）直接叠压在了 `ScrollView` 最末行开关「在文本工具中使用触控笔定位」之上；
  2. 在 `06_tools_grid_popover.png`（`OwlLuna/Editor/ToolsCard.swift`）中，底部底栏上方「文本与公式工具」首行网格按钮被半截裁切紧贴底栏。
- **根因与修复方式**：内部 `ScrollView` 设置了 `.frame(idealHeight: ...)` 在受限容器高度下挤占了底栏空间，且 `ZNPanelFooter` 缺少 `.fixedSize(horizontal: false, vertical: true).layoutPriority(1)` 与不透明 `Color.board` 背景。请移除内部 `ScrollView` 的 `idealHeight` 强撑，给 `ScrollView` 内容底部增加 `.padding(.bottom, Space.x2)`，并为 `ZNPanelFooter` 固定垂直尺寸优先级与不透明底色，在 Build 61 的 `06` 与 `08c` 模拟器截图中验证彻底消除重叠。

---

## 二、阶段 Z2（Build 61）四大核心交付模块（对标录屏真图 `11`、`12`、`14`、`17`–`20`）

> **铁律提醒**：全程死守用户拍板边界——**① 录音栏保持现状不改；② 首页右侧书架/日历/打卡/闪卡/日记不改；③ 保留 Build 60 原生有色直出书写（禁 `color: .clear`）、常驻压感圆圈橡皮、锁定层不可选、点空白自动收起、所有确认/输入框走 `OwlSystemAlertPresenter` 原生串行 `UIAlertController`；④ 100% 自然地道中文，零英文/零机翻漏译。**

### 模块 Z2-1 · 橡皮擦 5 项精细过滤与可选擦除对象（对标图 `12` + 规格书第 11 段）
1. 将 `EraserOptions` 升级接入 `ZNPanelFooter`（`切换 | 基本/一切 | 锁定`）与 `?` 即时中文参数说明。
2. 在绝不破坏 Build 60 常驻橡皮与压感圆圈光标的前提下，完整落地并接通 5 项精细控制：
   - **局部像素擦除 / 整笔矢量擦除**切换；
   - **擦完一笔自动回上一支笔**（默认 `false`；仅用户显式开启且单次擦除真实命中修改了页面内容后才切回画笔）；
   - **仅擦除当前活动图层**（`onlyCurrentLayer`）；
   - **按画笔类型精细过滤擦除**（将原单一 `highlighterOnly` 扩展为可按笔刷类别过滤：`全部笔迹` / `仅荧光笔` / `仅铅笔草稿` / `仅钢笔与针管笔` 等，兼容旧 `highlighterOnly` 存档字段，`PressureEraser` 与矢量擦除按 `stroke.ink.inkType` 精准过滤）；
   - **允许擦除未锁定图层上的非笔迹对象**（`erasePageObjects`，默认 `false` 防误擦；开启时橡皮路径扫过当前页可擦未锁定图层上的形状/贴纸/文本框可一并移除并入同一撤销事务）。

### 模块 Z2-2 · 画笔与文本按「图层名称」跨页/跨本自动路由闭环（对标图 `12`、`18` + 规格书 3.3 / 6.4）
1. **按名称跨本绑定**：
   - 在 `ToolPreset` 与文本默认样式模型中新增 `assignedLayerName: String?`（向后兼容原 `assignedLayerID: UUID?`：优先在当前页 `effective` 图层中按去首尾空白的同名未母版层匹配，未设名称时才回退 `UUID`）。
   - 在画笔「图层」标签页与文本样式设置页展示清晰的「目标写入图层：跟随当前活动层 / 指定图层名称（支持从现有层点选或直接输入常用层名如『批注』『答案』『草稿』）」。
   - **锁定与隐藏规则**：若匹配到的同名层未锁定（即使处于隐藏态 `#22`），笔迹与新建文本直接路由写入该图层；若同名层处于**已锁定**状态，禁止写入该锁定层，回退当前未锁定活动层并以非阻塞横幅提示「目标图层『X』已锁定，已写入当前层」。
2. **缺失同名层时的零打断闭环（消灭模态打断）**：
   - 新增全局/画笔开关 `znAutoCreateAssignedLayer`（**目标图层不存在时自动静默创建同名图层**）：
     - 开启时：若当前页/当前笔记本尚无该名称图层，落笔/放字时自动在当前层组新建同名图层并写入（支持一键撤销）；
     - 关闭时（对标图 `18` 的现代非阻塞优化版）：先正常落入当前未锁定活动层绝不丢笔，同时在顶部弹出非阻塞轻提示条 `未找到图层「X」，已写入当前层` + **`[一键新建「X」并迁入]`** 按钮（严禁弹模态 Alert 打断连续书写！）。

### 模块 Z2-3 · 统一的「合集预设 → 命名分组 → 一键 `Dock` 停靠条 + `→N` 轮换」引擎（对标图 `11`、`14`、`17`、`19`）
1. **统一合集 `Dock` 底座（`ZNCollectionDockStrip`）**：
   - 将**钢笔盒组（Pen Collections）、文本样式组、几何形状组、符号/贴纸组、选区常用动作收藏组**纳入统一的命名分组停靠模型。
   - 在各工具弹窗的「收藏 / 合集」页提供 **`停靠到画布`** 开关；停靠后在编辑器画布边缘生成紧凑悬浮胶囊条（自动避让顶栏、主工具栏与左下页面竖条，支持拖拽换位与一键收起）。
   - **核心交互 `→ N` 免弹窗轮换**：每个停靠胶囊条末端固定显示 **`→ 2`（下一分组序号/简称）** 按钮，点按即在已保存的多个命名分组间循环切换（例如从「黑蓝正文笔组」一键切到「红绿批改笔组」，或从「基础批注符号组」切到「错题星标符号组」），全程无需打开任何弹窗！
2. **合集分组导入与导出复用**：
   - 支持将单个命名分组导出为独立 `.json` 预设包或从外部导入（复用 `OwlFilePresentation` / `OwlClampedSharePresenter` 同窗口串行机制）。

### 模块 Z2-4 · 套索选区对齐吸附虚线（Snapping）与局部抓图「仅截取底图」（对标图 `19` + 规格书第 12、18 段）
1. **选区选项面板渐进披露升级**：`OwlLassoOptions` 接入左上角高级选项与底部 `ZNPanelFooter`，保持 Build 55/60 的「完全框住 vs 触碰交叠」、双指缩放与锁定层绝对不可选。
2. **拖动智能对齐吸附参考线（`znSelectionSnapGuides`，默认开启、可关）**：
   - 拖动选区/页面对象时，自动检测与同页可见未锁定对象的左/中/右、上/中/下边缘以及页面中轴线的对齐关系（阈值 ~5pt），实时绘制纤细芥末黄/靛蓝辅助对齐虚线并轻微吸附。
3. **局部抓图 `仅截取底图（忽略手写与前景批注）` 开关**：
   - 在屏幕局部抓图（`Grab image` / 区域截屏工具条）上新增 **`仅底图`** 开关：开启后仅渲染该矩形区域内的纸张背景与 PDF/Word 原始底图，自动剔除所有手写 `PKStroke` 与后加的前景贴纸/图形对象，一键复制、分享或干净插回页面。

---

## 三、Build 61 门禁、测试与交付要求

1. **新增自动化测试（全部接入 `Verify-Portable.sh`）**：
   - `Verify-Build60.py` 全量断言必须继续 100% 通过；
   - 新增 `Verify-Build61-Z2.py` / Swift 逻辑单测覆盖：① 橡皮按 `inkType` 精细过滤与对象擦除开关；② 按图层名称跨本匹配、锁定同名层拦截、缺失层自动创建与一键迁入事务；③ 合集 `Dock` 分组 `→N` 循环轮换与 JSON 往返编解码；④ 选区对齐吸附坐标计算与局部抓图「仅底图」图层剔除逻辑。
2. **模拟器视觉走查增补核验**：
   - 核验 `06_tools_grid_popover.png` 与 `08c_pencil_quick_panel.png` 底栏 `ZNPanelFooter` 零遮挡；
   - 新增或覆盖采集「停靠在画布上的合集 `Dock` 条（带 `→N` 按钮）」与「画笔按图层名绑定 / 橡皮 5 项过滤面板」高清中文截图，确保 `headerClipped == false` 且全套模拟器用例全绿。
3. **单次集成编译与验真**：
   - 日常子步（Z2-0 底栏微调 → Z2-1 橡皮过滤 → Z2-2 按名归层 → Z2-3 统一 Dock → Z2-4 吸附与仅底图抓图）普通提交不带 `[ipa] `；
   - 整阶段完成、4 处 `CURRENT_PROJECT_VERSION` 升至 `61`、7 项本地门禁全过后，以 `[ipa] Build 61: 阶段 Z2 橡皮五项过滤、按名跨本归层、统一合集 Dock 与仅底图抓图` 原子推送 `codex/ipad16-build61` 与 `codex/owlluna-handoff`，待 Actions 发布 `ipa-build-61` 后完成直链二次验真与模拟器全套核验。
