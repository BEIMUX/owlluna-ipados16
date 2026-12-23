# OwlLuna × ZoomNotes 全量对标 · 多 Agent 协作指导文档

[ZoomNotes 调研与开发规格书原件（153 页）](iPadOS16.6-ZoomNotes-Development-Spec-ZH.pdf) · [直接下载已核验的 PDF](https://raw.githubusercontent.com/BEIMUX/owlluna-ipados16/03b0f11f68777c0257eb89997dc9a7400dc37521/iPadOS16.6-ZoomNotes-Development-Spec-ZH.pdf) · [交接与操作日志](OwlLuna-Codex-Handoff-ZH.md)

**Antigravity 与 Codex 共用的资料入口**

开工前同步 `codex/owlluna-handoff`，查交接首页和最新日志。先登记负责人、问题编号、拟改文件和参考页码，核对第 5 节的文件分工，避免同时修改同一文件。交接时写明分支、提交、验证结果、未验证项和下一步。推送前再次核对远端，保留对方更新。

| 查找内容 | PDF 阅读器页码 | 对照要点 |
|---|---|---|
| 总览和索引 | 2–6 | 按功能编号查正文及附册 |
| 编辑器与工具布局 | 7–12 | A02 第 8 页是设计图，A04 第 10 页有设置和自定义工具截图 |
| 资料库、导入、插图与导出 | 13、15、42、57 | B01、B03、F01、H01。另验已打开笔记中的工具栏和插入菜单 |
| 笔、橡皮、符号库与图层 | 19–24、37–38 | C01–C06、E04、E05。隐藏层仍可写，锁定层禁写 |
| 视频浮窗、截图及网页播放 | 46–50 | F05–F09。第 47–48 页查截图与取帧，第 49 页查 B 站，第 50 页查 YouTube。按用户反馈验先拖动浮窗、点入后才调进度和音量亮度，截图须核实图片已保存 |
| 工程、资料来源与操作附册 | 62–74、75–153 | 附册目录在 77–79 页，英文菜单索引在 151–152 页。附册 A–01 对应 PDF 第 75 页 |

GitHub 预览不完整时，点击 Download raw file 下载。记录参考时写 PDF 页码和图号，区分 PDF 页码、附册页码及图注里的官方手册页码。

> 版本：2026-12-23（Build 47 之后）。本文件是 `AGENTS.md` 与 `OwlLuna-Codex-Handoff-ZH.md` 的上位补充：
> 凡是"谁改什么文件、按什么顺序、怎么验收、怎么合并"，以本文件为准；
> 凡是"某个功能 ZoomNotes 到底怎么做"，以**用户最新反馈/用户提供的 ZoomNotes 截图或录屏**为准。
> 全程中文输出。

---

## 0. 先回答：旧排期（Build 48→51 四舱）够不够？

| 你关心的内容 | 旧四舱是否覆盖 | 结论 |
|---|---|---|
| 你已发现的 30 个真机问题 | 覆盖（#1–#30 全部分配了舱位） | ✅ 够，但只是"修已知问题" |
| 导入文件打不开 / 插入图片无反应 / 导出无反应 | 分散在 #13、#27、#28，按"各改各的"处理 | ⚠️ **根因是同一个**（iPadOS 16.6 上菜单刚关就弹 `fileImporter/photosPicker/sheet` 被系统吞掉），必须先做统一"串行呈现器"，否则三处各修一遍仍会复发 |
| **外层设置界面**对标 ZoomNotes | ❌ 没有 | 必须新增（车道 E） |
| **所有弹窗**的尺寸/排版/操作逻辑逐个对标 | ❌ 只有 #26 符号库 + 模糊的"其它弹窗" | 必须先做**弹窗清单**，再逐个出规格卡（车道 D） |
| 首页/书架/资料库界面对标 | ❌ 没有 | 必须新增（车道 F） |
| ZoomNotes 里我们**还没有**的功能 | ❌ 没有系统性核对 | 靠"功能对标清单"（阶段 0）补齐 |
| 多个 Agent 如何不互相踩文件 | ❌ 没有 | 本文第 5–8 节 |

**结论**：旧排期只解决"已知 bug"，不足以达成"布局、逻辑、功能全部同 ZoomNotes、皮肤保持你的"。
下面是新的总方案：**阶段 0 基线 → G0 地基 → 7 条车道并行 → 集成验证**，并把旧四舱并入其中。

---

## 1. 最终目标与不可变原则

**目标**：布局、操作逻辑、全部功能 = ZoomNotes；皮肤（配色、背景色、图标色、字体风格）= OwlLuna；
OwlLuna 额外加的功能保留；ZoomNotes 有而我们没有的功能补上。

**七条铁律（所有 Agent 必须遵守，违者回滚）**
1. **结构归 ZoomNotes，皮肤归 OwlLuna**：弹窗里有什么、怎么排、多大、点了发生什么 = ZoomNotes；颜色/底色/图标色/标题皮肤 = OwlLuna（`Tokens.swift` 的 `Color.board/paper/well/ink/hairline` 等）。
2. **一次到位**：碰一个界面/模块，就在这一轮把它整体对标到 ZoomNotes，禁止"先补旧壳、以后再重做"。
3. **不确定就问**：不清楚 ZoomNotes 某处怎么做，**不许猜**；在台账里标"待用户确认"，批量向用户要截图/录屏。
4. **原笔/原橡皮手感不动**：只能在其外围加功能（如"抬笔回上一支笔"），不能改书写与擦除的核心路径。
5. **不做假测试**：UI 类修复必须有（a）状态机/布局契约测试，（b）Xcode 真编译，（c）用户真机确认，三层分别汇报。
6. **优先级**：用户最新反馈 > 交接文档 > 旧 153 页规格书 > 旧代码。
7. **只有用户能把状态改成"真机已通过"**。

---

## 2. 现状诊断：为什么"改起来繁杂、越改越差"

- 代码约 12.5 万行，起点是 OwlLuna 原生笔记应用（Build 19 基线 `fd0cf76`），之后在其上叠加 ZoomNotes 规格，**两套 UI 逻辑并存**。
- 弹窗入口分散：`EditorView.swift` 23 处、`ShelfView` 12 处、`OwlEditMenu` 9 处、`OwlExtras` 6 处，加上 `PanelPresenter / PanelStage` 浮动面板体系，**呈现机制不止一种**。
- `EditorView.swift`（3944 行）、`PageStack.swift`（6345 行）、`OwlVideoPlayer.swift`（4429 行）是"巨型文件"：多人同时改必冲突。
- 设置界面 `Settings/OwlLunaSettingsView.swift` 目前是 OwlLuna 原有分区（App Icon / Appearance / Input / 工作区 / Pen Tray / Recordings / Recently Deleted / Apple Pencil / Finger Gestures / New Notebooks / Daily Journal / Writing History / Search / iCloud / Backup / About），**不是** ZoomNotes 的设置结构。
- 仓库已有[ZoomNotes 调研与开发规格书原件（153 页）](iPadOS16.6-ZoomNotes-Development-Spec-ZH.pdf)。封面列出 85 张参考截图和 14 张项目设计示意图。以页内图注区分两类资料，项目示意图不能证明 ZoomNotes 的实际行为。
- Linux 上只能做语法检查，**真编译只有 GitHub Actions（`macos-15-intel`）**，反馈周期约 17 分钟 ⇒ 每个批次必须多做静态契约测试，减少 CI 往返。

---

## 3. 总流程（五个阶段）

```
阶段0 基线采集 ─→ 阶段1 G0 地基 ─→ 阶段2 七车道并行 ─→ 阶段3 集成验证(IPA) ─→ 阶段4 真机回归与台账关闭
 (只读/文档)       (单人，先合并)     (互不碰文件)         (集成员，唯一能改版本号)     (用户)
```

### 阶段 0：ZoomNotes 基线采集（不写功能代码，可立刻并行）
产出三份文档，放 `Docs/ZoomNotesParity/`：

1. **`REF-ZoomNotes功能清单.md`**：ZoomNotes 的全部界面、面板、菜单、设置项、手势、快捷键、导出/导入选项。来源优先级：用户截图/录屏 > ZoomNotes 官方手册/官网/App Store 说明 > 规格书 PDF。
2. **`INV-OwlLuna现状清单.md`**：用脚本枚举当前所有入口：
   - `rg '\.sheet\(|\.popover\(|\.fullScreenCover\(|\.fileImporter\(|\.photosPicker\(|\.confirmationDialog\(|PanelStage|PanelPresenter' OwlLuna`
   - 设置分区、顶栏按钮、工具托盘、收藏栏、资料库/书架的每个菜单。
   - 每项记录：入口位置、容器类型（sheet/popover/浮动面板）、尺寸、内容、所属文件、负责车道。
3. **`GAP-差异矩阵.csv`**：逐行 `界面/弹窗 | ZoomNotes 结构 | OwlLuna 现状 | 差异类型(缺失/结构不同/尺寸不同/逻辑不同/皮肤) | 车道 | 规格卡链接 | 状态`。

> **需要用户配合（一次性集中提供，避免反复打扰）**：见第 11 节"待用户决定/提供"。
> 先查仓库内的 PDF 与用户最新反馈。已有明确依据的项目可按分工推进，仅对仍有歧义的交互集中补问。

### 阶段 1：G0 地基（单人负责，先合并，其余车道依赖它）
| 编号 | 内容 | 解决的问题 |
|---|---|---|
| G0-1 | **`OwlPresenter` 串行呈现器**：所有顶层呈现（`fileImporter / photosPicker / sheet / fullScreenCover / 导出分享`）统一入队；"上一个菜单/面板完全关闭（含动画完成回调）后，下一帧再呈现"；同一时刻只允许一个顶层呈现 | #13 导入、#27 插图、#28 导出"点了没反应" |
| G0-2 | **面板注册表 `OwlPanelRegistry`**：`enum OwlPanelKind` + 每个面板的"尺寸规格（宽/高/最大高）+ 容器类型 + 入口锚点"。各车道在**自己的文件**里用 `extension` 注册自己的面板，**不再往 `EditorView.swift` 里加 `.sheet`** | 消灭巨型文件冲突、统一弹窗大小 |
| G0-3 | **皮肤 Kit**：`OwlSkin`（唯一取色入口，禁止新代码直接写 `Color(...)` 字面量）、`PanelChrome`（标题栏/背景/圆角/分隔线）、`CompactGrid`（紧凑网格，供收藏/自定义工具/符号库共用）、`IconOnlyButton`（≥44pt 点击区） | #19 #21 #23 #25 + 所有"尺寸不一致" |
| G0-4 | **测试基建**：`Verification/Contract/` 下三类通用测试模板：①呈现器状态机；②布局契约（命中区≥44pt、面板不超出安全区、顶部不被裁）；③笔迹"实时 PKInkingTool vs 已存 PKStroke 宽度一致" | 防假测试 |
| G0-5 | **台账升级**：30 项台账增加"车道/负责人/规格卡/测试名/状态"列 | 多 Agent 追踪 |

**G0 验收**：只改 `Design/*`、新增文件、少量 `EditorView.swift` 接线；跑通门禁；出 **Build 48-pre**（可选，用于用户先验证"导入/插图/导出能响应了"）。

### 阶段 2：七条车道（见第 5 节），G0 合并后同时开工
### 阶段 3：集成验证（第 8 节）
### 阶段 4：用户真机回归（每个里程碑一份"真机测试清单"，用户逐条勾选）

---

## 4. 规格卡（每个界面/弹窗一张，车道开工前必须先写）

存放：`Docs/ZoomNotesParity/cards/<编号>-<名称>.md`。模板：

```markdown
# 规格卡 <编号> <界面/弹窗名>
- 车道 / 负责 Agent / 日期
- ZoomNotes 参考（填写 PDF 页码、功能编号、图号与图示类型，或用户截图、录屏时间点、手册章节。证据不足的细节标为「待确认」）
- 入口：从哪个按钮/手势进入（位置同 ZoomNotes）
- 容器与尺寸：popover/浮动面板/sheet；宽×高；横竖屏差异；最大高度；是否可拖动/吸附
- 内容结构：自上而下每一区块、每个控件、顺序、默认值、禁用态
- 操作逻辑：每个控件点了发生什么；联动关系；关闭方式
- OwlLuna 皮肤映射：每个区块用哪些 Token（底色/文字/分隔线/图标色）
- 必须保留的 OwlLuna 额外功能（列出，放在 ZoomNotes 结构的哪里）
- 验收清单：①布局契约测试名 ②逻辑测试名 ③真机步骤（给用户的）
- 与其它车道/共享文件的接口（只通过注册表/协议，不直接改别人的文件）
```

**规格卡先行规则**：没有卡 ⇒ 不许改该界面。卡由本车道 Agent 起草，**集成员审卡**（检查有没有越界、有没有和别的卡冲突）。

---

## 5. 七条车道（文件互斥）

> 所有权规则：每个文件在同一时间**只有一个车道有写权限**。其它车道需要改它时，向 Owner 车道提"变更请求"（见第 7 节），或通过 `OwlPanelRegistry`/协议接入，**不得直接改**。

### 车道 A：书写核心 · 图层 · 调色板 · 橡皮 · 画布手势
- **台账**：#11 恢复原笔去多余笔/降最小宽度、#12 各宽度效果一致且抬笔不跳变、#14 图层面板顶部大空白、#15 笔设置"指定图层"、#22 隐藏层可设为当前层且可写（仅锁定禁写）、#23 取色提取不全+按钮文字换行→仅图标、#24 恢复橡皮（压感/大小控制/圆圈光标）+非侵入式"抬笔回上一支笔"、#30 双击回内容区/双指双击设置/不误弹键盘。
- **写权限文件**：`Models/ToolPreset.swift`、`Canvas/*`（`PageStack.swift` 的**绘制与手势区段**）、`Editor/OwlPen*`、`OwlLayerLogic.swift`、`OwlLayersPanel`（`OwlExtras.swift` 的 `OwlLayers`/`OwlLayersPanel` 段）、`OwlEyedropper.swift`、`PressureEraser`、`FineInkSample`、`PencilGestures.swift`。
- **接口**：对外只暴露 `OwlToolState`/`OwlLayerAPI`；图层面板的**容器与位置（右侧）**由车道 B 通过注册表放置。
- **特别要求**：先用 `git diff fd0cf76 -- <笔/橡皮文件>` 找出"原版"行为，对照恢复；写"实时 vs 已存"宽度一致性测试后再改。

### 车道 B：顶栏 · 工具托盘 · 收藏 · 自定义工具 · 导入/插图/导出
- **台账**：#13 导入、#16 功能位置按 ZoomNotes（图层放右）、#17 竖屏先隐藏居中标题、#18 右侧 `...` 不灵敏、#19 收藏列表紧凑、#20 收藏放底部工具区、#21 自定义工具"固定工具"紧凑网格、#25 自定义工具弹窗顶部被裁、#27 插图、#28 导出面板全量对标、#29 去"缩放"指示条。
- **写权限文件**：`Editor/EditorView.swift`（**唯一允许大改者**）、`ToolTray.swift`、`OwlFavoritesBar`、`ShortcutOptions.swift`、`Services/Export*`、`Design/PanelPresenter.swift`、`OwlPresenter`（G0）。
- **注意**：导出面板必须按 ZoomNotes 的完整设置项实现（范围/格式/页面尺寸/分辨率/背景/图层/注释/批注/链接等，以规格卡为准）；现有"当前页/整本"只是其中一个选项。

### 车道 C：视频悬浮窗 · B站/YouTube · 截图
- **台账**：#1–#10。
- **写权限文件**：`OwlVideoItemPairs`、`OwlVideoPlayer`、`OwlVideoCorners`、`OwlVideoGrab`、`OwlVideoIntegration`、`OwlVideoModels`、`OwlYouTubeEmbed`。
- **边界**：与 A/B 完全无交集，**可最早并行**。YouTube 受平台限制（嵌入被禁/登录/机器人验证）只能如实说明并给"在 YouTube 中打开"，**不得绕过验证码或机器人检测**。

### 车道 D：编辑内弹窗对标（符号库及其它所有编辑相关弹窗）
- **范围**（由阶段 0 清单最终确定，至少包括）：符号库（#26）、插入菜单、页面管理/导航（`PageNavigator`）、纸张/模板（`PaperDrawer`）、贴纸（`StickerDrawer`）、表格、形状/连线、书签、子文档、查找（`NotebookFind`）、录音列表（`RecordingList`）、编辑菜单（`OwlEditMenu`，含文字/对象菜单）、剪贴板库。
- **写权限文件**：`OwlInsertTools/OwlInsertE`、`OwlSymbolShelf`、`OwlEditMenu`、`PaperDrawer`、`PageNavigator`、`StickerDrawer`、`NotebookFind`、`RecordingList`、`OwlClipboardLibrary`、`TypeStrip`。
- **做法**：一个弹窗一张规格卡、一个 PR；每个都通过 `OwlPanelRegistry` 注册，**不直接改 `EditorView.swift`**。

### 车道 E（新增）：外层设置界面
- **范围**：`Settings/*`。把设置的**分区结构、条目、顺序、控件类型、说明文字、跳转逻辑**对标 ZoomNotes；OwlLuna 皮肤；OwlLuna 额外设置（工作区、备份/iCloud、日记、写作历史、手势灵敏度…）**保留并放进 ZoomNotes 结构的合适分区**（规格卡里写明放哪里）。
- **必含项**：首页"双指双击回首页"的设置项（#30 关联）、手势设置、笔/橡皮默认、导出默认、语言等。
- **前置** 先对照 PDF 第 10 页及对应的设置项，再列出缺少依据的页面和交互，集中向用户确认。

### 车道 F（新增）：首页 / 书架 / 资料库
- **范围**：`Library/*`（`LibraryRootView`、`ShelfView`、`LibraryHeader`、`LibrarySidebar`、新建笔记本、PDF 导入卡、封面编辑、搜索…）。
- **目标**：首页布局、文件夹/笔记本操作逻辑、新建/导入/移动/回收站流程、长按菜单 = ZoomNotes；皮肤=OwlLuna；保留封面、智能书架、写作日历、iCloud 等额外功能。
- **注意**：**导入文件（#13）的呈现链路**属 G0/车道 B，但导入后的"解析与入库"（`OwlDocumentImport / OwlZNDImport / PDFImportRun`）属本车道；联调时两边共同验收。

### 车道 G（集成/QA/CI，唯一可改版本号）
- **写权限文件**：`.github/workflows/*`、`Verification/*`、`OwlLuna.xcodeproj/project.pbxproj`、`Build-Legacy.sh`、`AGENTS.md`、交接文档、台账、本文件。
- **职责**：合并顺序把关、版本号递增、跑全部门禁、触发 Actions、下载并复验 IPA、更新台账、给用户出真机测试清单。

---

## 6. 共享文件与冲突预防

| 共享/巨型文件 | 默认 Owner | 其它车道怎么办 |
|---|---|---|
| `EditorView.swift` | 车道 B | 用 `OwlPanelRegistry` 注册；确需改动→提"变更请求"，B 在下一次合并窗口一并做 |
| `PageStack.swift` | 车道 A（绘制/手势）；C 的视频层挂载点只读 | 视频相关改动放 `OwlVideo*` 内，通过已有挂载点；新增挂载点走变更请求 |
| `ToolPreset.swift` | 车道 A | B 的工具托盘只读取 |
| `Tokens.swift`/`Design/*` | G0（之后归 B） | 新 Token 走变更请求，**禁止各车道各加颜色字面量** |
| `OwlExtras.swift` | 拆分：图层段→A，其余→D | 先由 G0 做一次**纯移动**拆分提交（不改逻辑），之后各归各 |
| `project.pbxproj` | 车道 G | 新 `.swift` 文件放 `OwlLuna/` 下自动纳入（`PBXFileSystemSynchronizedRootGroup`），**无需也不许**改 pbxproj |
| `Verify-Portable.sh` | 车道 G | 各车道把测试放 `Verification/Lane<X>/`，G 负责在脚本里追加一行 `include` |

**变更请求格式**（写在 `Docs/ZoomNotesParity/CR/`，一个文件一个请求）：
`请求方车道 | 目标文件/符号 | 需要的改动（最小 diff 描述） | 原因/台账号 | 紧急度`

---

## 7. 分支、合并、版本号、交接

**分支**
- 基线：`codex/ipad16-build47`（保持不动，对应已发布 IPA）。
- 集成分支：`codex/ipad16-integration`（由 G 维护，所有车道向它合并）。
- 车道分支：`lane/<X>-<主题>`，从集成分支最新点切出，例如 `lane/A-writing-core`。
- 文档分支：`codex/owlluna-handoff`（只放文档；不 force push）。
- 严禁：push 到 `main`/`build19-zoomnotes-fix`；force push 源码或文档分支（仅 CI 可覆盖 `ipa-build-XX`）。

**合并节奏**（"合并窗口"制，避免永远追赶）
1. 每个车道 PR 小而全：**一个规格卡 = 一个 PR**，附测试与门禁输出。
2. 合并顺序：**G0 → A → C →（B、E、F 任意）→ D**。理由：A/C 文件独立；B 持有 `EditorView.swift`，D 依赖 B 的注册表；E/F 独立。
3. 同一窗口内有多个 PR：先 rebase 到集成分支最新，再跑门禁，再合并；冲突由**后到者**解决。
4. 版本号只在 G 做"里程碑提交"时递增（4 处 `CURRENT_PROJECT_VERSION` + `Build-Legacy.sh`），车道 PR 里**不许改版本号**。

**交接日志**（每个 Agent 开工/收工必须在 `OwlLuna-Codex-Handoff-ZH.md` 追加，UTC 时间）
```
[UTC 时间] [车道X/Agent名] 目标：… 台账：#.. 规格卡：.. 方法：…
[UTC 时间] [车道X/Agent名] 结果：…（源码检查/契约测试/CI编译/真机，各自状态）；改动文件：…；下一步：…
```

**台账状态机**：`待修 → 规格卡已审 → 开发中 → 已合并待构建 → 已出包待真机验 → 真机已通过`（最后一步仅用户可设置）；可回退到"待修"并记录原因。

---

## 8. 质量门禁（每个 PR 与每个里程碑）

**PR 门禁（车道自己跑）**
1. `git diff --check`
2. `find OwlLuna OwlLunaTests OwlLunaUITests -name '*.swift' -print0 | xargs -0 swiftc -frontend -parse`
3. 本车道的契约/逻辑测试（放 `Verification/Lane<X>/`）
4. 规格卡里"验收清单 ①②"全部有对应测试名且通过
5. 自检：没有新增颜色字面量、没有直接在 `EditorView.swift` 新增 `.sheet`、没有改版本号

**里程碑门禁（车道 G）**
1. `python3 -B Verification/test_stage_ipa.py`、`bash Verification/Verify-Portable.sh`、`python3 Verification/run_all_j.py`
2. 只在大阶段合并并通过本地检查后，在对应构建分支推送标题以 `[ipa] ` 开头的提交。普通推送不编译，旧版本不补编。GitHub Actions（`macos-15-intel`）真编译；失败则把**真实编译错误**分派给对应车道修复（如 Build 45 的 `OwlSymbolShelf.swift:280`）
3. 取 `ipa-build-XX`：`sha256sum -c SHA256.txt` + `python3 Verification/verify_release_ipa.py "$ipa" <build>`
4. 更新台账、给用户：**中文总结 + IPA 链接 + 真机测试清单**；源码/契约测试/CI/真机**分层汇报**，不混说"已验证"。

**反假测试条款**：凡"点击无反应/呈现失败/布局被裁"一类问题，**不得只用字符串匹配源码做测试**；必须是状态机/布局计算的可执行测试，并在测试中构造"菜单刚关闭立即呈现"的时序。

---

## 9. 里程碑与排期

| 里程碑 | 内容 | 并行车道 | 出包 |
|---|---|---|---|
| **M0 基线** | 阶段 0 三份文档；向用户收集 ZoomNotes 参考资料；起草各规格卡 | 研究型 Agent 并行只读（R1 弹窗清单、R2 设置清单、R3 ZoomNotes 功能清单、R4 书架清单） | 无 |
| **M1 = Build 48** | G0 全部 + 车道 A（#11 #12 #14 #15 #22 #23 #24 #30） + 车道 C（#1–#10，独立）；导入/插图/导出的"能响应"修复随 G0-1 一起 | G0 → A ∥ C | ✅ |
| **M2 = Build 49** | 车道 B 全部（#13 #16–#21 #25 #27 #28 #29，导出完整面板） + 车道 E 设置界面 | B ∥ E | ✅ |
| **M3 = Build 50** | 车道 D 符号库（#26）及编辑弹窗第一批 + 车道 F 首页/书架 | D ∥ F | ✅ |
| **M4 = Build 51** | 车道 D 余下弹窗 + 差异矩阵清零 + 全量回归（笔/橡皮/视频/导入导出/手势） | D、G | ✅ |
| **M5 收尾** | 只修用户真机复测发现的问题；不再加新范围 | 按需 | ✅ |

> 说明：旧四舱的 48/49 可对调（B 在前，用户最急的"导入/导出/插图"即 G0+B）；若你想先看到导入导出，M1 里 G0-1 已经含"能响应"最小修复，完整导出面板在 M2。
> **差异矩阵出来后若发现新增条目**，按"新车道条目"追加，不挤占已承诺的里程碑，由用户决定放进 M3/M4 还是 M5。

---

## 10. 给每个 Agent 的启动指令模板（复制即用）

```
你是 OwlLuna 项目的【车道 X】Agent。先读：AGENTS.md、OwlLuna-Codex-Handoff-ZH.md、OwlLuna-MultiAgent-Guide-ZH.md。
目标：<台账编号与描述>。
你的写权限文件仅限：<列表>。其它文件只读；需要改动走"变更请求"。
流程：①读台账与现状 ②写/更新规格卡（没有 ZoomNotes 参考就停下并在交接日志里标"待用户提供"）
③写测试（先红）④实现 ⑤跑 PR 门禁 ⑥在交接日志追加 UTC 记录 ⑦开 PR 到 codex/ipad16-integration。
铁律：结构按 ZoomNotes、皮肤用 OwlSkin；不改原笔/原橡皮核心手感；不改版本号；不加颜色字面量；
不直接往 EditorView.swift 加弹窗；输出一律中文；不确定就问，不许猜。
完成定义：规格卡验收清单全部有测试且通过；台账状态改为"已合并待构建"；不要标"真机已通过"。
```

**研究型 Agent（阶段 0，只读）**：只输出文档，不改源码；产出物为 `INV-*.md` / `REF-*.md` / `GAP-*.csv`。

**执行方式**：可用 Antigravity 子 Agent 或 Codex 多会话并行；也可用 `/teamwork` 让总控 Agent 管理车道。无论哪种，**文件所有权表（第 5、6 节）都是硬约束**。

---

## 11. 待用户决定 / 提供（一次性集中，避免反复打扰）

1. **仅补充原件未覆盖或与实机不一致的资料**。先核对上述页码，按缺口列出需要补充的具体位置。
   - 设置界面：全部页面的截图；
   - 首页/资料库：主界面、新建、导入、长按菜单、文件夹、回收站；
   - 编辑界面：顶栏、底部工具区、各工具弹窗（符号库、插入、导出、图层、页面管理、收藏…）的截图或录屏。
2. **优先级**：设置界面、首页、编辑弹窗，哪个最让你难受？（决定 M2/M3 里 E、F、D 的先后。）
3. **是否同意**把旧 Build 48→51 四舱并入本文件的 M1–M4（含 G0 地基先行）？
4. **导入/插图/导出**：是否同意 Build 48 先带"能响应"的最小修复（G0-1），完整导出面板放 Build 49？
5. **OwlLuna 额外功能清单**：你想**一定保留**的额外功能有哪些？（我们会在规格卡里逐个标注，避免被对标时误删。）

---

## 12. 风险与对策

| 风险 | 对策 |
|---|---|
| 没有 ZoomNotes 参考图，返工 | 规格卡"无参考不开工"；阶段 0 集中向用户要资料 |
| 多 Agent 同改 `EditorView.swift` | 只有车道 B 能改；其余走注册表/变更请求 |
| iPadOS 16.6 呈现被吞再次出现 | 所有顶层呈现必须经 `OwlPresenter`；新增 lint：禁止在车道文件里直接用 `.fileImporter/.photosPicker/.sheet` |
| Linux 无法真编译，CI 往返 17 分钟 | 里程碑才出包；PR 靠契约测试 + `swiftc -parse`；真编译错误当天内修 |
| 对标过程误删用户额外功能 | 规格卡必须列"保留的额外功能"；集成员审卡把关 |
| 范围无限膨胀 | 差异矩阵冻结后新增项需用户确认进哪个里程碑 |
