# OwlLuna × ZoomNotes 全量对标 · 多 Agent「单主线接力」指导文档

> 2026-12-28 补录。接手时一并查阅 [20:24 实机录屏拆解与 23 张图](Docs/ZoomNotesParity/录屏对照与计划核查.md)。区分实机行为、开发建议与用户确认的排期。

> 2026-12-28 同步。现行阶段以[最新排期](OwlLuna-Codex-Handoff-ZH.md#最新排期)为准。R1 已发布 Build 54，R2 已发布 [Build 55](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-55/OwlLuna-Build55-iPadOS16.6-e0c5fc61fdc4-unsigned.ipa)。笔记内文件导入已发布 [Build 56](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-56/OwlLuna-Build56-iPadOS16.6-4152691f2719-unsigned.ipa)。后续三阶段原始细目待补。当前接手见 [工作顺序与验收依据](Docs/ZoomNotesParity/Build55之后的接力安排.md)、[Build 56 导入验收卡](Docs/ZoomNotesParity/cards/Build56-笔记内文件导入.md)。下方原 0–6 棒为历史映射，单主线交接和验证流程继续执行。


**用户已确认新顺序。保留 OwlLuna 现有首页、书架布局、原有卡片与入口。首页仅新增类似 ZoomNotes 的侧栏分类，设置功能按 ZoomNotes 对标。** 不重排首页，不删除或隐藏日历、打卡、闪卡或日记。修复现有导入入口不改变首页外观。

[文件导入验收与反馈索引](Docs/ZoomNotesParity/Feedback.md)。请从 #13 和 IMP-01 开始核对文件导入。[第 0 阶段盘点](Docs/ZoomNotesParity/INV-OwlLuna弹窗与设置盘点.md)已提交，Build 48 执行修复。

[ZoomNotes 调研与开发规格书原件（153 页）](iPadOS16.6-ZoomNotes-Development-Spec-ZH.pdf) · [资料库与 153 页去伪存真硬规范（必读）](Docs/ZoomNotesParity/README-资料与去伪存真规范.md) · [交接与操作日志](OwlLuna-Codex-Handoff-ZH.md)

**Antigravity、Codex 与 Muse（Muse Code）共用的权威资料与查证入口（三方单主线接力共享）**

每一棒开工前先 `git fetch origin` 同步 `codex/owlluna-handoff`，依次读：
1. [OwlLuna-Codex-Handoff-ZH.md](OwlLuna-Codex-Handoff-ZH.md) 首页的 **「当前接力棒交接卡」** 与文末最新 UTC 日志；
2. [Docs/ZoomNotesParity/README-资料与去伪存真规范.md](Docs/ZoomNotesParity/README-资料与去伪存真规范.md)（含 **ZoomNotes 9.5.0 官方 134 页手册 232 张真实原图页码速查**、**153 页手册自创约定剥离表**、**YouTube 教程字幕合法检索法**、**ZoomNotes 标准四段式弹窗骨架**）。

| 查找内容 | 153 页 PDF 页码（仅看真图与附册） | ZoomNotes 9.5.0 官方手册页码（232 张真图） | 强制防踩坑要点 |
|---|---|---|---|
| 总览、索引与去伪存真 | 2–6、75–79、151–153 | 2–6（目录） | **严禁执行 153 页手册中的“14 张项目设计图”及与之配套的自创文字约定**（见下方铁律 4） |
| 首页文档库与外层主设置 | 13–15、80–89 | **7–21**（首页）、**125–129**（主设置齿轮弹窗与工作区） | 153 页 PDF 缺外层主设置真图，**必须查 9.5.0 手册 p.126 原图**（8 大分类弹窗） |
| 编辑器顶栏、工具栏与底部收藏 | 7、9–11（**禁用 p.8 A02 设计图**） | **35–39**（顶栏/工具栏四边停靠）、**55–57**（收藏条） | 真图中**图层在顶栏右侧**，撤销/重做/删除/工具表在左侧；常用收藏是下方横向紧凑条 |
| 笔、调色板、橡皮与画布双击手势 | 19–26（**禁用 C01/C06 破坏原手感的设计约定**） | **42–60**、**128**（双击回内容区 p.43，画笔五合一 p.46） | 还原 `fd0cf76` 原版笔与压感圆圈橡皮；画笔含 `Layer` 指定图层；空白双击回内容区绝不弹键盘 |
| 符号库、图层与编辑内各类弹窗 | 27–45（**禁用 p.38 隐藏层禁写约定**）、109、121 | **61–118**（符号库 p.82，图层 p.93，编辑菜单 p.64） | 隐藏层允许设为当前层并正常书写，仅锁定禁写；所有弹窗复用标准四段式尺寸外壳 |
| 完整导出与分享面板 | 57、139–140 | **119–123**（Target + Format + 文件名 + 细分开关 + 四段页范围） | 废除两行简陋菜单，一步做成完整 ZoomNotes Share 面板 |
| 视频浮窗、B 站与 YouTube | 46–50（以用户最新 1–10 条实机反馈覆盖旧设计图） | —（属 OwlLuna 保留增值能力） | 左上单网页图标、右下换切换播放器、未点入拖动只移窗、截图时间签置图外左上、YouTube 直进官方播放器 |

> 版本：2026-12-24 三方接力修订版（纳入 Muse / Muse Code，合并 153 页规格书 + 官方 9.5.0 手册 + YouTube 教程渠道核查结论）。全程中文输出。

---

## 0. 为什么采用「单主线接力制」+ 本次流程审查修掉了哪些隐患

1. **三方单主线接力制（不并发改代码、不并发烧额度）**：
   你的协作方式是 **Antigravity ↔ Codex ↔ Muse（Muse Code）跨会话轮流接棒**，同一时刻只有 **1 个 Agent** 修改仓库（日志前缀分别标记 `[Antigravity]` / `[Codex]` / `[Muse]`）。因此砍掉一切多余的并行分支锁、集成分支与跨车道审批单，也严禁同一会话并发拉起多个重型子 Agent 撞上额度上限。**推荐分工**：Muse（尤其 Muse Wonder Full + Muse Code）适合按规格卡推进长时程多文件模块重构（如 Build 51 符号库与 4A–4D 编辑弹窗、Build 52 设置对标）；Antigravity 与 Codex 适合跨模块联调、Xcode 编译报错速修、门禁与二次验真。
2. **结合 153 页手册 + 9.5.0 官方手册 + YouTube 教程审查出的 7 处关键修正（已全部落入下文流程）**：
   - **修正 1（揪出历史偏离总病根）**：核实发现 153 页 PDF 第 7–61 页正文中混有“项目设计图与自创约定”（如把图层放最左、禁写隐藏层、重做 8 笔尖与橡皮），与同页上方的 ZoomNotes 真图直接相反！现已建立 [去伪存真强制剥离表](Docs/ZoomNotesParity/README-资料与去伪存真规范.md)，只认**真实参考截图 + 9.5.0 官方手册 + 附册 + 用户要求**。
   - **修正 2（补齐最新 9.5.0 官方原图库）**：153 页 PDF 仅含 85 张局部截图且缺外层主设置原图；现已接入官方 **ZoomNotes 9.5.0 手册（134 页、232 张完整原图）** 页码索引。
   - **修正 3（YouTube 教程写实可用化）**：实测机房直抓 YouTube 字幕流会被平台拦截，但通过 `site:youtube.com "ZoomNotes" "<功能词>"` 搜索视频字幕索引 + 官网 `zoom-notes.com/help/` 24 个演示视频 + `beingpaperless.com` 图文教程可稳定获取博主实操细节，已固化为标准查证步骤。
   - **修正 4（消除弹窗外壳先后倒置）**：把 **「iPadOS 16.6 串行弹窗底座 `OwlPresenter` + ZoomNotes 标准四段式弹窗外壳 `PanelChrome` + 顶栏/底部收藏/自定义工具 + 导入/插图/完整导出面板」提前到第 1 棒（Build 48）**！先定型标准弹窗外壳并修通最急用的导入/插图/导出，第 2 棒改图层/画笔弹窗、第 4 棒改符号库与全部弹窗、第 5 棒改外层设置弹窗时直接套用同一外壳，**彻底消除跨棒返工**。
   - **修正 5（内外导入一次修通）**：第 1 棒的 `OwlPresenter` 同时接管**编辑器内导入/插图/导出**与**首页书架外层「导入文件」按钮**，避免首页导入拖到第 6 棒才修。
   - **修正 6（打通 #30 手势与外层设置的跨棒契约）**：查明 9.5.0 手册 p.43/46 原版双击逻辑（空白/视图双击 = 回到有内容区域，绝不弹键盘；双指双击 = 执行设置动作）。在第 2 棒修手势时同步冻结 `SettingsKeys.swift` 手势键值，第 5 棒重做外层设置 UI 时直接绑定同一键值，防止改设置弄坏手势。
   - **修正 7（多弹窗大棒增设子组 Checkpoint）**：第 4 棒涵盖 10+ 个编辑内弹窗，拆为 `4A → 4B → 4C → 4D` 四个子组，每改完一组就跑语法检查并做一次普通 Git 提交更新交接卡，任何时刻额度用尽换人都能零损失续接。

---

## 1. 最终目标与七条接力铁律（每一棒 Agent 强制遵守）

**最终目标**：**布局、操作逻辑、全部功能、弹窗尺寸与内部排布 = ZoomNotes**；**底色、背景色、文字配色、图标颜色 = OwlLuna 现有皮肤**；**你额外增加的功能（视频浮窗截图联动、抬笔回上一支笔等）与原版笔/橡皮顺滑手感 = 完整保留**。

1. **结构归 ZoomNotes，皮肤归 OwlLuna**：弹窗四段式骨架、宽高档位（窄卡 `280–330pt` / 网格卡 `340–440pt`）、全部设置开关与底部 `Switch / Pin` 逻辑严格按 ZoomNotes 真图实现；配色统一走 `OwlLuna/Design/Tokens.swift`，不硬编码灰白字面量，也不借“保留皮肤”阉割功能。
2. **一棒一模块，一次改透封板**：摸到一个界面或弹窗，当棒直接对齐 ZoomNotes 终态并封板，严禁“先糊弄修通旧壳、留到后面推翻重做”。
3. **已封板模块只读保护**：列入交接卡「已封板勿动模块」的代码，后继 Agent 严禁顺手重构或推翻。
4. **严格去伪存真，拿不准先问用户**：查资料只认 **ZoomNotes 9.5.0 / 9.1.5 真图、153 页手册中的 85 张参考截图与附册、YouTube 实操字幕**；**严禁采用 153 页手册中的 14 张“项目设计图”及违背真图的自创约定**。仍有歧义处列为`【待用户确认】`提问，绝不瞎猜。
5. **原笔与原橡皮核心手感不动**：对照 `fd0cf76`（Build 19 基线）恢复自带笔刷和压感圆圈橡皮；抬笔回上一支笔、画笔指定图层只在外围状态层非侵入式挂载。
6. **严禁假测试，四层分开汇报**：UI 唤起与布局修复必须有可执行的状态机/几何契约测试（禁纯字符串 `grep` 假测试）；每次交棒将「源码语法解析 / 本地契约测试 / GitHub Actions 真 Xcode 编译 / 用户真机实测」四层分开汇报，**仅用户可标`真机已通过`**。
7. **单线程小步保存 + 大阶段 `[ipa] ` 单次编译**：日常每完成一个子项做普通提交（**标题不带 `[ipa] `**，不触发云端 macOS 编译）；整棒完成并通过全部本地门禁后，才用 **`[ipa] Build XX: ...`** 提交触发一次 GitHub Actions 编译。

---

## 2. 单主线分棒总排期（第 0 棒 → 第 6 棒，底座先行·零返工封板）

### 第 0 棒：全量弹窗/设置盘点与 ZoomNotes 真图逐一映射（纯文档棒，不改源码，不编译 IPA）
- **目标**：
  1. 扫描当前 OwlLuna 全部约 70 处 `.sheet / .popover / .fullScreenCover / .fileImporter / .photosPicker / PanelStage` 入口及 `OwlLunaSettingsView.swift` 16 个分区，输出 `Docs/ZoomNotesParity/INV-OwlLuna弹窗与设置盘点.md`；
  2. 将每个弹窗/界面逐一映射到 **ZoomNotes 9.5.0 官方手册真图页码 + 153 页手册参考图页码 + YouTube 教程补充要点**，输出 `REF-A（首页与编辑器壳层）`、`REF-B（工具与全部编辑弹窗）`、`REF-C（导出、工作区与外层主设置）`；
  3. 列出所有存在版本差异或需你取舍的短问题清单，一次性向你确认。

### 第 1 棒（Build 48）：串行弹窗与标准外壳底座 + 编辑器主布局 + 内外导入/插图修复 + ZoomNotes 完整导出面板
- **为什么必须排第一棒**：先建好统一弹窗调度器 `OwlPresenter` 和 ZoomNotes 标准四段式弹窗外壳 `PanelChrome`，不仅能**第一时间救活目前彻底失灵的导入、插图、导出**，还能让第 2、4、5 棒的所有弹窗直接套用标准外壳，零二次返工。
- **本棒一次改透封板（覆盖 11 项已知问题 + 首页导入唤起）**：
  - **系统底座 `OwlPresenter` + `PanelChrome`**：在 iPadOS 16.6 下严格串行执行「先收起 Menu/Popover → 下一帧再弹 `fileImporter`/`photosPicker`/`sheet`」（配时序状态机单测）；固化窄卡 `280–330pt` / 网格卡 `340–440pt`、顶栏 44pt 永不裁切、点击热区 ≥44pt、底部支持 `Pin` 钉住的 OwlLuna 皮肤标准弹窗外壳（配防裁顶与热区几何单测）；
  - **#13 & #27** 基于 `OwlPresenter` 同步修通 **编辑器内导入/插图** 与 **首页书架外层导入文件按钮** 全链路；
  - **#28** 对照 9.5.0 手册 p.119–123 与 153 页手册 p.57 真图，**一步重做完整 ZoomNotes 导出/分享面板**（Target 目的地、PDF/图片/ZND/SVG/视频/单文件 HTML 格式、文件名输入、适配纸张/按纸裁切/子页/实边墨迹/纸张格线/图层等完整开关、`Current | All Pages | Selected | Annotated` 页范围分段栏）；
  - **#16 & #17 & #18** 对照 9.5.0 手册 p.37 真图重排编辑器顶栏（左返回/撤销/重做/删除/工具设置/工具表，中标题且**竖屏优先隐藏标题绝不藏左侧按钮**，**右侧页码/页面/图层/录音/分享/更多**；修复右侧 `...` 热区不灵敏）；
  - **#19 & #20 & #29** 对照 9.5.0 手册 p.37/56 真图将常用收藏移至**下方工具区域并改为横向紧凑样式条**；彻底移除缩放时顶部的「缩放」提示条；
  - **#21 & #25** 对照 p.10 真图修复数字自定义工具弹窗顶栏裁切，将「固定工具」改为紧凑多列图标网格。
- **文件边界**：`OwlLuna/Design/*`（新增 `OwlPresenter`、升级 `PanelPresenter/PanelChrome`）、`EditorView.swift`、`ToolTray.swift`、`OwlFavoritesBar*`、`ShortcutOptions.swift`、`ExportSheet.swift` 及导出服务、`LibraryRootView.swift`/`ShelfView.swift`（仅接管外层导入按钮唤起，不动书架网格布局）。
- **里程碑产物**：`[ipa] Build 48: ...` 交付已验真 **Build 48 未签名 IPA**。

### 第 2 棒（Build 49）：书写核心 · 原版笔与橡皮恢复 · 图层底座与标准图层面板 · 调色板 · 双击/双指双击手势
- **本棒一次改透封板（覆盖 8 项已知问题，直接套用第 1 棒标准弹窗外壳）**：
  - **#11 & #12** 对照 `fd0cf76` 删掉多余新增笔刷、恢复原版自带笔刷并下调最小线宽；统一实时 `PKInkingTool` 与落盘 `PKStroke` 线宽算法，彻底消除抬笔跳变（配同源线宽单测）；
  - **#24** 对照 `fd0cf76` 完整恢复原版橡皮擦（压感大小变化、大小滑条可控、擦除圆圈光标实时显示），将“抬笔回到上一支笔”改为外围非侵入式工具状态回切；
  - **#22** 修正 `OwlLayerLogic.isProtected`：**隐藏图层允许设为当前层并正常书写/插入对象，仅锁定才阻止修改**；
  - **#14** 套用标准 `PanelChrome` 外壳，对照 9.5.0 手册 p.93 / 153 页手册 p.38 真图一步重做**无顶部空白的 ZoomNotes 图层面板**（`Done | Master layers`、`+ | ≡ ... Manage`、常驻搜索框、每层 `Current/Visible/Lock` + 独立透明度条、`Background opacity`、`Pin`）；
  - **#15 & #23** 对照 p.10 图 2 在画笔设置弹窗对齐 `Style | Customise | Layer | Rulers | Saved` 的 **「指定图层（Layer）」绑定**；修复调色板「从图像提取」完整取色并将按钮改为不换行纯图标；
  - **#30** 对照 9.5.0 手册 p.43/46 重构画布双击与双指双击分发：空白/视图双击 = 回到页面或有内容区域（**彻底禁止空白双击呼出文字键盘**）；双指双击 = 严格读取并冻结 `SettingsKeys.swift` 执行用户在首页设置中指定的动作（如回首页）。
- **文件边界**：`ToolPreset.swift`、`OwlPen*`、`FineInkSample*`、`PressureEraser*`、`OwlLayerLogic.swift`、`OwlLayersPanel`、`OwlEyedropper.swift`、`PageStack.swift`、`PencilGestures.swift`、`SettingsKeys.swift`（仅手势键冻结读取）。
- **里程碑产物**：`[ipa] Build 49: ...` 交付已验真 **Build 49 未签名 IPA**。

### 第 3 棒（Build 50）：视频悬浮窗专项收口
- **本棒一次改透封板（覆盖 #1～#10 共 10 项，与 ZoomNotes 其余界面完全物理隔离）**：
  - **#1 & #6** 视频截图时间标签移至**图片外部左上角**并保持吸附跟随，记忆用户上次调好的截图默认尺寸；
  - **#2, #3, #4, #5, #7** B站小窗左上角仅留 1 个网页打开图标、右下角「字幕」换「切换播放器」、小窗按钮完整可点、未点入前拖动只移窗（不触发音量/亮度/进度且不显示底部进度条）、原播放器去重双进度条/双音量提示、四角缩放独占手势不穿透切集；
  - **#8, #9, #10** YouTube 默认直接进 YouTube 官方播放器、干净全铺显示、遇到版权禁嵌或人机校验时合规如实提示并给出一键外部打开、修复 YouTube 截图保存真实画面而非仅记时间。
- **文件边界**：`OwlVideo*`、`OwlYouTubeEmbed.swift`。
- **里程碑产物**：`[ipa] Build 50: ...` 交付已验真 **Build 50 未签名 IPA**。

### 第 4 棒（Build 51，含 4A–4D 子组 Checkpoint）：符号库（#26）及编辑内全部弹窗逐组对标 ZoomNotes
- **全部套用第 1 棒 `OwlPresenter` + `PanelChrome` 标准四段式外壳，按 4 个子组顺序推进（每完成 1 组立刻做普通提交并更新交接卡，防额度中断）**：
  - **子组 4A（符号库 #26 + 工具总表弹窗）**：对照 9.5.0 手册 p.82 / 153 页手册 p.37 真图重做符号库（`Symbols | Saved` 分段、常驻搜索与目录分组、双列预览方卡+名称+时间、底部 `+ | ≡ | Select` 与 `Switch | Pin`、新建/盖章/解耦编辑）；核对 `Tools` 分类紧凑图标总表；
  - **子组 4B（页面管理器 + 文档属性 + 纸张/手账日历属性）**：对照 9.5.0 手册 p.22–26、p.95–105 真图对标 `PageNavigator`、`PaperDrawer`、文档/页面属性弹窗；
  - **子组 4C（选中对象编辑菜单 + 文字/直线连线/多边形形状/填色/表格弹窗）**：对照 9.5.0 手册 p.61–64、p.74–90 真图对标 `OwlEditMenu`、`TypeStrip`、`OwlInsertTools`、表格与图形属性面板；
  - **子组 4D（抓图/图片透明蒙版纠偏 + 放大书写窗 + 书签演示 + 录音列表 + 文档内搜索）**：对照 9.5.0 手册 p.58–60、p.66–74、p.106–118 真图完成剩余编辑弹窗收口。
- **里程碑产物**：`[ipa] Build 51: ...` 交付已验真 **Build 51 未签名 IPA**（4A–4D 汇总后只打包一次）。

### 第 5 棒（Build 52）：外层主设置界面全量对标 ZoomNotes
- **目标**：对照 **9.5.0 官方手册 p.126–129 主设置真图** 一次改透 `OwlLuna/Settings/*`：
  - 重构为 ZoomNotes 齿轮设置弹窗结构（顶部 `Done` + `CATEGORIES`：`General` / `Palm Rejection` / `Stylus & Apple Pencil` / `Interface` / `Drawing` / `Workspaces` / `Auto-backup` + 底部 `About`，全中文清晰命名，套 OwlLuna 皮肤）；
  - 直接绑定第 2 棒已冻结的手势 `SettingsKeys`（确保双指双击回首页等手势配置严丝合缝）；
  - 将你确认保留的 OwlLuna 额外设置（如平滑度试写板、全库本地备份恢复、工作区快捷切换等）合理归入上述分类，消灭中英混杂的 16 分区旧长表。
- **里程碑产物**：`[ipa] Build 52: ...` 交付已验真 **Build 52 未签名 IPA**。

### 第 6 棒（Build 53）仅增加侧栏分类并完成全局回归

- 仅在现有侧栏补充分类、筛选与返回全部笔记。先核对已有目录、标签和筛选逻辑，避免重复入口或变更原文件归属。
- 9.5.0 第 7–21 页仅供分类交互参考。保留原首页、书架、卡片、配色、排序、新建及所有现有入口。不得整体替换首页。设置功能归 Build 52。
- 核对全部原始编号、文件导入各路径与新增反馈。无真机证据继续保留待验状态。
- **里程碑产物**：`[ipa] Build 53: ...` 交付已验真 **Build 53 未签名 IPA**。

---

## 3. 每一棒的标准接力 SOP（单 Agent 五步闭环）

1. **接棒自检（5 分钟）**：
   `git fetch origin` → 读 `AGENTS.md`、`OwlLuna-Codex-Handoff-ZH.md` 首页 **「当前接力棒交接卡」** 与末尾日志、`Docs/ZoomNotesParity/README-资料与去伪存真规范.md`。若上一棒标了 `WIP`（如停在子组 4B），必须先接着把上一棒剩余子组做完，严禁另起炉灶。开工前在交接文档末尾记一行 UTC 开工日志。
2. **查真图写轻量规格卡（动源码前必做）**：
   在 `Docs/ZoomNotesParity/cards/<棒号>-<模块>.md` 写 ≤1 页规格卡：注明依据的 **9.5.0 官方手册真图页码 + 153 页手册参考图页码**（严禁引用 14 张项目设计图！）、弹窗宽高档位、四段式控件顺序与点击逻辑、OwlLuna `Tokens.swift` 配色映射、保留的额外功能。凡有拿不准之处立刻停下问用户。
3. **先写防退化测试，再单线程小步 Checkpoint**：
   在 `Verification/` 写可执行状态机/几何/数据测试并接入 `Verify-Portable.sh`；只改本棒文件边界，绝不碰「已封板勿动模块」；每完成一个子项跑一次 `swiftc -frontend -parse` 并做**普通 Git 提交（标题绝不加 `[ipa] `）** + 同步更新交接卡进度。
4. **整棒门禁 + `[ipa] ` 单次真编译复验**：
   - 本地必跑五件套：
     ```bash
     git diff --check
     export PATH="/home/antigravity/.local/swift62/usr/bin:$PATH"
     find OwlLuna OwlLunaTests OwlLunaUITests -name '*.swift' -print0 | xargs -0 swiftc -frontend -parse
     python3 -B Verification/test_stage_ipa.py
     bash Verification/Verify-Portable.sh
     python3 Verification/run_all_j.py
     ```
   - 递增构建号（`project.pbxproj` 主程序与小组件 4 处 `CURRENT_PROJECT_VERSION`，不动测试 target 的 `= 1;`。从 Build 48 起 `Build-Legacy.sh` 通过 `Verification/build_version.py` 自动读取，推送前用 `GITHUB_REF_NAME=codex/ipad16-buildXX python3 -B Verification/build_version.py` 校验分支与四处版本一致，XX 替换为实际编号）；
   - 从最新基线切/推 `codex/ipad16-buildXX`，以 **`[ipa] Build XX: ...`** 提交标题触发 公开仓库 GitHub Actions（默认标准 `macos-15`，Build 55、56 因排队超时回退标准 `macos-15-intel`）真 Xcode 编译；轮询等待编译成功（若编译报错，当棒修掉重验），随后 `git fetch origin ipa-build-XX` 在本地跑 `sha256sum -c SHA256.txt` 与 `python3 Verification/verify_release_ipa.py "$ipa" <build>` 复验通过。
   - 单独读 `ci-reports` 里的 `ci-report-<run>.md` 和 `visual-audit/build-<版本>/`。核对本轮 `VISUAL_AUDIT` 状态、12 张核心 PNG、清单与裁顶标记、笔记包回读、两个交互用例及实际画面。07b 为额外附图。设备包成功不代表界面通过，缺图或超时记入断点，禁止为补图重复打包。56 之后的测试脚本使用一次模拟器编译，分别留出 4、8、10、5 分钟给回读、文件浏览器、截图和菜单。总作业时限 110 分钟。
5. **覆盖更新交接卡并交付**：
   先 `git fetch origin` 确认交接分支无他人新提交，更新 `OwlLuna-Codex-Handoff-ZH.md` 首页状态表、「当前接力棒交接卡」、台账状态（`已修待真机验`）与末尾 UTC 日志，快进推送 `codex/owlluna-handoff`。向用户输出中文摘要（四层验证分开报告）+ IPA 下载直链 + 3–8 步真机核对表。

---

## 4. 换 Agent / 新开会话时的「接棒口令」（直接复制发送）

```text
请按【单主线接力模式】接手 OwlLuna（iPadOS 16.6 对标 ZoomNotes + 保留 OwlLuna 皮肤）。不要并发开多个子 Agent。
先执行 git fetch origin 同步最新远端，依次阅读：
1. AGENTS.md
2. Docs/ZoomNotesParity/README-资料与去伪存真规范.md（严禁采用 153 页手册里的 14 张“项目设计图”及违背真图的自创约定，以 ZoomNotes 9.5.0 官方手册 232 张真图、153 页手册参考截图与用户要求为准）
3. OwlLuna-MultiAgent-Guide-ZH.md
4. OwlLuna-Codex-Handoff-ZH.md（先看首页「当前接力棒交接卡」与文末最新 UTC 日志）
5. Docs/ZoomNotesParity/录屏对照与计划核查.md、Docs/ZoomNotesParity/Build55之后的接力安排.md 和 Feedback.md
读完后先用中文向我汇报当前所处棒次与本棒目标；有拿不准的 ZoomNotes 细节先问我，确认后严格按 5 步接力 SOP 执行（日常小步提交不带 [ipa]，整棒完成后才用 [ipa] 前缀提交触发一次编译，收工更新交接卡）。
```

---
