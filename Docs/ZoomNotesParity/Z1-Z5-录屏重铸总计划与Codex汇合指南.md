# OwlLuna × ZoomNotes 实机录屏重铸总计划（Z1–Z5）与双 Agent 无冲突汇合指南

> **制定与同步说明**：`[Antigravity · Gemini Carbon (档位 High / Effort 1.00)]` 于 `2026-12-29 UTC` 同步至独立分支 `origin/rebuild/zn-z1`。
> 由于上一轮 Antigravity 会话在提交阶段 Z1 前发生上下文压缩暂停，期间 Codex 基于 `8db332e` 高质量完成了 `Build 55`（统一选区与编辑菜单拆解）、`Build 56`（笔记内 PDF/图片/相册分流导入与分预算模拟器调度）并已完成至 `Build 59`（`e48563b`，含 Word/PDF 页码修正与原生同窗口文件选择器）（`W57-1` Word 导入、`W57-2` B 站截图下沿时间标、`W57-3` 播放续播、`W57-4` 分集名一键入标题目录）。
> **为确保与正在运行的 Codex 零冲突，Antigravity 不触碰 `codex/owlluna-handoff` 与 `codex/ipad16-build59`，而是将用户已批准的 Z1–Z5 完整规划、三项拍板边界、P0 五大真机阻塞 Bug 源码根因与 Z1 编辑器壳层代码完整保存在 `origin/rebuild/zn-z1`，供 Codex 在完成 Build 59 后于 Build 60 平滑汇合。**
>
> **【2026-12-29 18:32 UTC 最高优先级置顶调度 · 必先执行】**：用户最新实机紧急反馈了 **5 项严重阻塞日常使用的致命问题**（① 锁定的图层仍能被选中；② 橡皮擦擦不到东西且一碰就跳回画笔；③ 画笔写过的字凭空消失且写完抬笔瞬间粗细突然跳变；④ 弹出的功能框点击空白处不能自动消失；⑤ 弹出重命名、删除页面等提示框时整个界面彻底卡死冻结必须强杀重开）。Antigravity 已在 `Build 57` 最新源码中将这 5 项真凶全部定位到具体行号，详见 **[Build60-P0五大阻塞Bug根因与强制修复方案.md](cards/Build60-P0五大阻塞Bug根因与强制修复方案.md)**。**Build 60 必须以 100% 根治这 5 项 P0 阻塞 Bug 为第一铁律，先彻底修好这 5 项并写好防回归契约测试，再合入 Z1 壳层！**

---

## 一、用户已拍板的最高产品边界与红线（高于一切推测，必须严格执行）

1. **最高参考真值表**：
   - `docs/zoomnotes-reference/ZoomNotes_产品功能与交互参考规格书.md` 与 23 张用户实机横屏录屏截图 `docs/zoomnotes-reference/assets/zoomnotes_refs/01_documents_library.jpg` … `23_settings_doc_editing.jpg` 为全项目界面结构、层级与功能的**最高权威参考**。
   - **反机翻与视觉皮肤铁律**：保留 OwlLuna `OwlLuna/Design/Tokens.swift` 配色与纸纹质感；按规格书第 6.4 节「反向避坑指南」全面采用 100% 自然地道中文，严禁照搬原版 ZoomNotes 的生硬机翻或残留英文（如禁用“铂/汽车/只有固油墨/附上/Un-Pin”）。
2. **用户明确拍板的 3 项定制决策（2026-12-28 用户确认「1同意 2除录音栏保持现在的显示方式其他的按录屏 3批准」）**：
   - **拍板 ① · 首页（文档库主页）融合边界**：**保留右侧既有 OwlLuna 书架封面卡片、写作日历、打卡、闪卡与日记模块不删不改**；仅将**左侧边栏**对照图 `01_documents_library.jpg` 升级为支持多级无限嵌套文件夹树、彩色标签色块条、按标签筛选与四维排序（名称 / 修改时间 / 创建时间 / 大小）。
   - **拍板 ② · 录音栏保持现状不改（关键防踩雷红线！）**：**录音栏必须保持 OwlLuna 现在的显示与交互方式不变，严禁改成录屏图 `21_audio_timeline_and_text_options.jpg` 的顶部 Row 2 全宽录音时间轴横条！** 除录音栏外的其余顶栏、动态调色工具栏、合集 `Dock` 条、左下页面快捷竖条、弹窗渐进披露与各功能面板均按录屏真图落地，并支持磁吸折叠收纳以节省画布空间。
   - **拍板 ③ · 批准 `Z1 → Z5` 五阶段全架构重铸路线**，同时严守既有封板红线：
     - 原版 `fd0cf76` 顺滑笔刷与压感圆圈橡皮手感（零抬笔跳变、极细线支持）；
     - 隐藏图层只要未锁定即可设为当前层并正常书写与添加对象（#22）；
     - B 站 / YouTube / 本地视频课程悬浮窗闭环（未点入纯移窗、四角缩放不穿透、截图时间签与续播目录 `W57-1`–`W57-4`）；
     - iPadOS 16.6 SwiftUI 弹窗串行调度红线（严禁同帧一关一开导致系统静默吞弹窗）。

---

## 二、双线工作评估与 Build 60 汇合操作手册（面向 Codex）

### 1. Codex Build 55–59 成果评估（方向正确，100% 保留！）

经审查 `8db332e..origin/codex/owlluna-handoff`（至 `3b5a311`），Codex 在此期间推进的工作全部命中核心刚需且工程质量扎实，**汇合时必须完整保留，不得回退**：
- **Build 55（`e0c5fc6`）**：已提前完成原 Z2 计划第 4 项的硬骨头——新建 `OwlEditorSelection.swift` 统一套索与对象单一选区，将原 3783 行的 `OwlEditMenu.swift` 拆解为 `OwlEditMenuPanel` / `OwlEditPageActions` / `OwlEditSubPanel` / `OwlImageEditPanel` / `OwlMenuFlow` / `OwlEditorWiringHost`，并复核极细笔 `FineInk` 与橡皮宽度契约。
- **Build 56（`4152691`）**：新建 `OwlFilePresentation.swift` 解决笔记内 PDF、图片文件与相册独立路由与落页（#13）；验证确认公开免费队列必须使用 `macos-15-intel`（`macos-15` ARM64 队列无容量会被平台取消），并将 `Run-VisualAudit.py` 升级为“单次 `build-for-testing` + 按用例独立计时预算 `test-without-building`”。
- **Build 57（进行中）**：落实用户 2026-12-29 实机提出的 `W57-1`（Word DOC/DOCX 导入与正文降级分页 `OwlWordBody.swift`）、`W57-2`（B 站截图时间标紧贴图片下沿 2pt）、`W57-3`（播放列表已播/未播与续播）、`W57-4`（一键取当前分集名作笔记标题并入目录）。

### 2. `origin/rebuild/zn-z1` 分支已完成的阶段 Z1 成果清单

Antigravity 在 `origin/rebuild/zn-z1`（基于 `8db332e`）已完成以下录屏真图 UI 架构（已通过本地 7 项门禁：`git diff --check`、全仓 Swift 6.2 语法解析、`test_stage_ipa.py`、`check_feedback.py`、`check_chinese_ui.py`、`Verify-Portable.sh`、`run_all_j.py`，尚未上云端 Xcode 真编译）：

| 文件路径 | 类型 | 对标录屏真图与核心职责 | 与 Codex Build 55–59 冲突度 |
|---|---|---|---|
| `docs/zoomnotes-reference/**` | 新增资料 | 359 行规格书 + 23 张实机原比例截图 `01`–`23` | **零冲突**（等同 `29cc129`） |
| `OwlLuna/Design/ZNProgressiveChrome.swift` | **全新文件** | `ZNDisclosureKeys`、`ZNDisclosureModePicker`（基本\|一切）、`ZNPanelFooter`（切换 \| 基本/一切 \| 锁定）、`ZNHelpRow`（`?` 中文即时参数说明）、`ZNLiveStrokePreviewStrip`（真纸纹实时试划条 + 紧凑预览块） | **零冲突** |
| `OwlLuna/Editor/ZNPinnedLayersOverlay.swift` | **全新文件** | 图 `14`：`ZNTopBarLayerLabel`（顶栏实时显示当前活动层名）+ `ZNPinnedLayersOverlay`（点击钉住后坍缩为左上角 184pt 可拖拽常驻迷你图层窗，含 `+`/`≡`/`管理`/显隐圆/锁/当前层菱形/隐藏可写提示/`取消钉住`） | **零冲突** |
| `OwlLuna/Editor/ZNPencilQuickPanel.swift` | **全新文件** | 图 `10`、`15`：`ZNPencilQuickPanel`（手指触控模式四档映射 平移/橡皮/选择/激光笔 + 悬停预览颜色尺寸 + 按工具启用触控笔）+ `ZNTopBarQuickToolsStrip`（顶栏左中区可配置 0–9 个圆形快捷工具位，窄屏自动收敛） | **零冲突** |
| `OwlLuna/Editor/ZNLeftEdgePagesBar.swift` | **全新文件** | 图 `10`、`14`、`17`：左下边缘紧凑页面快捷竖条（上页 / 页码 `1/N` / 下页或末页加页 / 退子页或链接退回 / 大纲 / 单页纸张设置 / 属性 / 贴边折叠胶囊） | **零冲突** |
| `OwlLuna/Editor/ZNPickFunctionTreeView.swift` | **全新文件** | 图 `08`、`09`：全量可搜索折叠指令树（剪贴板/1px 微调排版/页面手账/自动索引/图像精修抠图扫描拉正 5 大组，含 `?` 说明与 `基本\|一切` 分级过滤） | **零冲突** |
| `OwlLuna/Design/PanelPresenter.swift` | 轻量扩展 | 开放 `panelPin` 环境键访问权限；`PanelChrome` 增加 `showsDefaultPinFooter: Bool = true` 参数以便接入 `ZNPanelFooter` | **零冲突** |
| `OwlLuna/Editor/OwlExtras.swift` | 局部增强 | `OwlLayersPanel` 底栏升级为「钉住迷你窗（左上常驻）」（关闭大面板并开启 `session.znLayersMiniPinned`），允许隐藏未锁定层直接点选设为当前层 | **零冲突** |
| `OwlLuna/Editor/OwlLinkGraph.swift` & `OwlInsertE.swift` | 轻量扩展 | `OwlSessionLinkStack` 补齐 `forwardPages` / `canForward` / `popForwardValid`，`owlLinkForward()` 支撑三栈撤销中的链接前进栈 | **零冲突** |
| `OwlLuna/Editor/PenOptions.swift` | 模块升级 | 图 `10`、`20`：`OwlPenOptionsCard` 左上角新增「选项」进入 `ZNPenAdvancedOptionsView`（10 项手写识别与落笔行为开关，含搜索与分组折叠）+ 底部 `ZNPanelFooter`；样式页顶部真纸纹试划条 + 内嵌已存笔组快选条（`→N` 轮换）+ `按照变焦自动缩放线宽` 开关 | **零冲突** |
| `OwlLuna/Editor/EditorSession.swift` | 1 行属性 | 新增 `@Published var znLayersMiniPinned = false` | 手动补入这 1 行即可 |
| `OwlLuna/Editor/ToolTray.swift` | 壳层增强 | 图 `10`：左侧 `×` 折叠为紧凑胶囊；展开态内嵌 `znInlinePalette`（真纸纹笔触预览块+线宽徽标、8 色块、7 档粗细圆点 `0.25..10`），保留全部 `editor.tools.*` ID | 需与 Codex 对 `ToolTray` 的微调合并 |
| `OwlLuna/Editor/ToolsCard.swift` | 模块升级 | 图 `06`、`07`：`ZNToolsGridPanel` 升级为 11 大类全量工具网格（含编辑/视口/链接三栈独立撤销重做）、左上「工作台」预设快切、右上锁定、底栏「自定义笔栏 \| 基本/一切 \| 全量指令库」直通 `ZNPickFunctionTreeView` | **重要**：合入时必须同时保留 Codex 在 Build 56–59 新增的**导入 PDF / 导入图片 / 导入 Word** 独立入口与 30 项契约！ |
| `OwlLuna/Editor/EditorView.swift` | 壳层挂载 | 挂载左上 `ZNPinnedLayersOverlay`、左下 `ZNLeftEdgePagesBar`、顶栏 `ZNTopBarQuickToolsStrip`、`ZNTopBarLayerLabel` 与 `pencilQuickButton`（**严守录音按钮原状未改**） | **重要**：以 Codex Build 57 的 `EditorView.swift` 为基底，把上述 5 处挂载点移植过去，保留 `OwlEditorWiringHost` / `OwlFilePresentation` |

### 3. Build 60 推荐汇合与 Z1 闭环步骤

1. **先完成 Build 57**：Codex 按既有节奏完成 Build 57（`W57-1`..`W57-4`）、跑通门禁并出包验真。
2. **开启 Build 60（Z1 汇合 + 真编译 + 内核接线）**：
   - 基于 `codex/ipad16-build59` 创建 `codex/ipad16-build60`，执行 `git fetch origin '+refs/heads/*:refs/remotes/origin/*'`。
   - 检出 `origin/rebuild/zn-z1` 中的 5 个 `ZN*.swift` 新文件、`docs/zoomnotes-reference`、本指南文档，以及无冲突的 `PanelPresenter.swift`、`OwlExtras.swift`、`OwlLinkGraph.swift`、`OwlInsertE.swift`、`PenOptions.swift`。
   - 将 `EditorSession.swift`、`EditorView.swift`、`ToolTray.swift`、`ToolsCard.swift`、`OwlVisualAuditTests.swift` 按上表规则融合（**保留 Codex 的 `build.yml` `macos-15-intel`、分预算 `Run-VisualAudit.py`、以及 PDF/图片/Word 独立导入入口**）。
3. **一次接通 Z1 面板中的待接线行为（消灭纯 UI 空开关）**：
   - **按变焦缩放线宽**（`znPenScaleWithZoom`）：接入 `ToolPreset` / 画布当前 `zoomScale` 落笔线宽计算（注意保持抬笔前后线宽严格一致，严禁抬笔跳变）；
   - **荧光笔沉底与高级画笔开关**（`ZNPenAdvancedOptionsView`）：将 `znHighlighterToBack` 接入画布落笔层级（荧光笔自动置于普通墨水下层，不发灰遮字），其余识别/拉直开关与现有识别器对齐；
   - **触控笔与单指四档分工**（`ZNPencilQuickPanel`）：将单指 `平移 / 橡皮 / 选择 / 激光笔`、悬停落点标记颜色与尺寸、按非画笔工具响应 Pencil 接入 `PageStack` 手势分发；
   - **顶栏快捷位修正**：将 `ZNTopBarQuickToolsStrip` 第 0 位 `cameraScan` 从临时 `.zoomWindow` 修正为真实拍照/文档扫描触发，并支持用户自定义槽位工具；
   - **渐进披露底栏推广与布局避让**：将 `ZNPanelFooter`（`切换 | 基本/一切 | 锁定`）推广到文本、形状、符号、选区等工具属性面板；核查 `ZNLeftEdgePagesBar` 在主工具栏置底停靠时的底部避让间距，防止遮挡。

---

## 三、`Z1 → Z5` 全阶段总体路线与当前核销进度

| 阶段 | 核心目标（对标 23 张录屏真图） | 当前进度与归属 |
|---|---|---|
| **Z1** | **多级编辑器壳层 + 渐进披露弹窗底座 + 图层迷你 `Pin` 窗 + 11 类工具总表直通 `Pick function` 全量指令树**（图 `06`–`10`、`14`、`15`、`20`；**注：录音栏按用户拍板保持现状不改**） | UI 组件与交互树已在 `origin/rebuild/zn-z1` 完成；待 **Build 60** 与 Codex 主线汇合、补齐上述内核接线并通过 Xcode 真编译与模拟器截图核验 |
| **Z2** | **书写/橡皮高阶内核 + 按「图层名称」跨本路由闭环 + 统一合集 `Dock` 条（`→N` 轮换）+ 套索单一选区高级选项**（图 `10`–`12`、`18`–`20`、`22`） | • **已在 Build 55 完成**：单一选区 `OwlEditorSelection`、`OwlEditMenu` 六文件拆解、极细笔与压感橡皮复核；<br>• **已在 Build 56–59 完成**：PDF/图片/相册/Word 独立导入闭环；<br>• **待在 Build 60–61 完成**：① 橡皮 5 项精细过滤（仅当前活动层 / 按笔样式过滤如只擦荧光笔 / 擦完回笔 / 整笔或局部 / 擦除非笔迹对象）；② 画笔与文本按**图层名称**跨页/跨本自动归层 + 缺失层自动静默创建或非阻塞 Toast 一键建层（图 `18` 升级版）；③ 统一「合集预设 → 命名分组 → 一键 `Dock` 停靠胶囊条 + 末端 `→N` 切组 + 整组导入导出」（贯通钢笔/文本/形状/符号/选区收藏）；④ 选区对齐吸附虚线（Snapping）与局部抓图 `仅截取底图忽略手写` |
| **Z3** | **五合一调色盘剪贴板聚类建色盘 + 单页弹性百分比留白/无限白板切分 + 拖拽父子嵌套多级大纲树**（图 `16`、`17`） | 待推进：① `RGB \| HSV \| 1.0 \| Mixer \| Palettes` + 最近用色 + **从剪贴板图片一键聚类生成命名主题色盘并支持停靠色盘条**；② 单页独立 `双倍宽`、`水平/垂直百分比外扩留白（Pad H/V % + 虚线边界开关）`、`单页无限白板 + 按网格拆分为标准多页`；③ 大纲长按拖拽叠放形成父子多级目录树（联动文本标题与 `W57-4` 视频分集标题） |
| **Z4** | **居中双栏 9 类别主设置大卡片 + 工作台 6 大区域逐按钮显隐引擎 + 9 项精细 PDF 导出 + 首页左侧多级文件夹与彩色标签树**（图 `01`–`05`、`22`、`23`） | 待推进：① 主设置升级为左 9 类固定（通用/手掌误触/触控笔/界面/文档编辑/手写识别/工作台/自动备份/关于）+ 右详情并排双栏 + 顶部搜索 + 底部 `基本 \| 一切`；② 工作台支持绑定文件夹、按工具功能开关、按 6 大界面区域逐按钮定制显隐 + 4 套场景预设；③ PDF 导出补齐 **排除指定图层（Layer exceptions）**、仅笔迹、含子页、可搜索 OCR 层，以及导入图片 **最大分辨率限制（默认 2048 防 OOM）**；④ **首页仅升级左侧边栏**（多级嵌套文件夹树 + 彩色标签色块条 + 标签筛选与四维排序），右侧书架/日历/打卡/闪卡/日记原样保留 |
| **Z5** | **高级形状（四角独立圆角 + 系统日历/提醒事项动态绑定）、符号库多级文件夹嵌套、视频课程浮窗 #1–#10 + `W57-1..4` 全场景总联调**（图 `13`、`22`） | 待推进：完成形状独立圆角九宫格、梯形/平行四边形变形、绑定系统日历/提醒事项（按标签与日期筛选）、符号多级文件夹与自动缩放适配形状，以及全量 30 项历史总账 + 新增项端到端回归收官 |
