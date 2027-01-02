# Build 64 → Build 66 后续全阶段详细实施与收官总计划（Z4/Z5 编译出包 · 深水区空开关清零 · 全景真图终验）

> **制定记录**：`[Antigravity · 具体模型名未注入环境 (档位 High / Effort 1.00)]` 于 `2027-01-02 11:45 UTC` 对 `origin/codex/owlluna-handoff`（`224ecbe`）及 `Build 61–64` 全量代码、门禁与模拟器截图完成深度交叉审计后制定，并推送至 GitHub 主交接分支 `origin/codex/owlluna-handoff`。
> **目标**：让后续开发无需猜测、不走弯路，按 **`Build 64`（当务之急：打通 Z4+Z5 真编译出包与 B62-1/Z4/Z5 模拟器首验）→ `Build 65`（深水区清零：接通全部残余空开关 + GoodNotes `.events` 真实页序还原 + PDF 导出 9 项完备化 + Z2–Z5 八张新模拟器截图审计）→ `Build 66`（全场景压测、大视图减重与 30 项历史总账 + 视频课程终验封板）** 三棒有序收官！

---

## 一、截至 `224ecbe` 的全局代码审计结论（哪些已完成、哪些未闭环）

### 1. 已验证通过的扎实成果（后续严禁退化）
- **`Build 61`（已出包 `c58b7ad` + 模拟器全绿）**：8 倍超采样原生画布坐标（`PageCanvasView.inkScale = 8`，`0.15..1.5pt` 连续原生变细且零透明墨水）、全仓清零 SwiftUI `.fileImporter` 统一走 `OwlSystemDocumentPickerCoordinator(asCopy: true)`、新增 `OwlGoodNotesImport`、彻底消除了 `08_layers_popover.png` 上方大片空白与 `08c`/`06` 底栏叠压（已在 Build 62 截图中视觉确认），并落地了 Z2 橡皮 5 项按笔型过滤、按图层名跨本路由、合集 `ZNCollectionDock` `→N` 切组、对齐吸附与仅底图抓图。
- **`Build 62`（已出包 `19b4b47`，当前最新可用 IPA）**：落地了 Z3 五合一调色盘 + 剪贴板图片聚类建色盘、单页百分比外扩留白 / 双倍宽 / 原位白板与非破坏性网格拆页、多级拖拽嵌套目录；随后在 `a653dc0` 用原子 `installExtent` 修复了 `B62-1` 冷加载 `inkHash` 判等与撤销栈分组问题。
- **`Build 63`（Z4）与 `Build 64`（Z5）源码已就位**：
  - `Z4`（`40b092e`）：9 类双栏主设置 + 搜索 + `基本|一切`、工作台 6 大区域逐按钮显隐与文件夹绑定、首页左侧多级文件夹树搜索与彩色标签条（**严格保留了首页右侧书架/日历/打卡/闪卡/日记与编辑器录音栏未动**）、9 项 PDF 导出与自动备份按笔记隔离、已拆分 `LibrarySidebar` 解决类型检查超时并修复了 `OwlDocumentImport` WebKit 回调。
  - `Z5`（`224ecbe`）：形状四角独立圆角九宫格与平行四边形/梯形倾斜（`OwlShapeProfile`）、动态绑定系统日历与提醒事项（`OwlScheduleReader` + `Info.plist` 4 项隐私权限描述齐全）、符号库多级文件夹嵌套防环与拖入旋转形状自动缩放适配，并已修复 `OwlInsertTools.swift:1138` 重复 `@ViewBuilder` 编译错误；本地 `Verify-Build60..64.py`、Swift 6.2 全仓语法解析与 1622 条中文门禁全部通过。

### 2. 审计抓出的 5 大未闭环缺口（必须在 Build 64–66 逐一彻底解决）
1. **缺口 A（无包可用）**：`a653dc0`（B62-1 修复）、`Build 63`（Z4）与 `Build 64`（Z5）**均尚未产出成功编译的 IPA，也尚未跑过一次云端 iPad 模拟器实测**（最新 IPA 仍停留在 Build 62 `19b4b47`）。
2. **缺口 B（模拟器截图盲区）**：`OwlVisualAuditTests.swift` 仍只截取 Build 60（Z1）时期的 17 张图，**Z2、Z3、Z4、Z5 新增的 8 个核心界面完全没有模拟器截图回传核验**。
3. **缺口 C（残余纯 UI 空开关未接线）**：
   - `ZNPencilQuickPanel.swift` 中的 **5 个非画笔工具触控笔开关**（`znPencilInTextTool` / `znPencilInShapeTool` / `znPencilInTableTool` / `znPencilInSelectTool` / `znPencilInSymbolTool`）及 **悬停光标颜色与尺寸**（`znHoverMarkerColorHex` / `znHoverMarkerSize`）目前仅写入 `UserDefaults`，画布 `PageStack` 尚未读取生效；
   - `PenOptions.swift`（画笔左上角选项页，图 `20`）中的 **`znPenAutoConnectShapes`（自动连接形状）、`znPenAutoStraightenLines`（自动拉直直线）、`znPenAutoArrowLines`（自动识别箭头线）** 尚未与 `ShapeSnap` / `OwlShapeConnector` 落笔识别链路打通；
   - 顶栏 0–9 圆形快捷工具条 `ZNTopBarQuickToolsStrip` 目前只能改数量，**尚不支持逐槽位自定义更换绑定的具体工具/功能**（对标图 `04`）；
   - 渐进披露底栏 `ZNPanelFooter`（`切换 | 基本/一切 | 锁定`）与左上角高级选项尚未完整覆盖 **文本样式面板、形状选项面板、符号库面板、图像精修面板**。
4. **缺口 D（GoodNotes 5/6 真实 `.events` 页序与无底图页兼容）**：`OwlGoodNotesImport.swift` 目前仅从 `manifest.json`/`document.json`/`pages.json` 读取页序；而真实 GoodNotes 5/6 `.goodnotes` 包并无 JSON 清单，页序记录在 `index.events` / `notes/*.events` 二进制流中，多附件笔记按随机 UUID 文件名字典序排列会乱序，且纯白纸（无 PDF/图片附件）的 `.goodnotes` 会抛错中断。
5. **缺口 E（PDF 导出可搜索识别文本层与大视图编译稳健性）**：图 `05` PDF 导出的「手写识别（内嵌隐藏可搜索 OCR 文本层）」与形状动态日程静态渲染需核实闭环；`OwlExtras.swift:1243`（326 行单 `body`）等超大 SwiftUI 视图需拆分子视图防止后续 Xcode 优化编译超时。

---

## 二、后续三阶段详细执行计划（按顺序逐棒推进）

### 第一棒：`Build 64` —— 立即打通 Z4+Z5 云端真编译出包与 B62-1/Z4/Z5 模拟器首验

1. **适用基准**：直接基于当前 `codex/owlluna-handoff`（含 `224ecbe` 全部修复，4 处版本号已为 `64`）更新 `codex/ipad16-build64`。
2. **执行动作**：
   - 先对 `OwlLunaSettingsView.swift`（976 行）、`OwlPenPaletteViews.swift`（1105 行）、`OwlInsertTools.swift`（1357 行）快速复查一遍是否存在超长复杂泛型表达式，确保不会像 Build 63 那样触发 Xcode 26.3 类型检查超时；
   - 运行完整 7 项本地门禁（`git diff --check`、全仓 `swiftc -frontend -parse`、`test_stage_ipa.py`、`check_feedback.py`、`check_chinese_ui.py`、`Verify-Portable.sh` 含 `Verify-Build60..64.py`、隔离副本 `run_all_j.py`）；
   - **正式授权触发 Build 64 云端编译**：以 `[ipa] Build 64: 集成 Z4 双栏设置工作台侧栏与 Z5 形状日程多级符号库并复验页面留白` 推送 `codex/ipad16-build64`（同步 `codex/owlluna-handoff`），等待 GitHub Actions 完成设备打包与模拟器分项验证。
   - **若云端编译报错**：精准定位报错行串行修复后重推完成 Build 64 出包。
3. **Build 64 出包必验项（严禁未验过关）**：
   - 独立拉取 `origin/ipa-build-64` 执行 `sha256sum -c SHA256.txt`、`verify_release_ipa.py "$IPA" 64` 与 GitHub 公开直链逐字节核对；
   - 逐项核查 `ci-reports` 中的模拟器日志：确认此前崩溃的 **`testPageExtentAndInkRoundTrip`（`B62-1`）与 `testExtentWithUpdatedInkHashAndText` 100% 通过**，确认 `testZ4WebKitReaderReturnsCSVPages`、Word/PDF/GoodNotes 选择器导入落盘、编辑菜单三轮及核心图集全部通过！

---

### 第二棒：`Build 65` —— 深水区清零（残余空开关 100% 接线 + GoodNotes 真实页序 + PDF 9 项完备 + 25 张全景真图审计）

在 `Build 64` 成功出包并模拟器全绿后，新建 `codex/ipad16-build65`，分 3 个子步（日常提交不带 `[ipa]`）彻底扫清所有功能盲区：

#### 子步 `65-A`：全仓残余空开关 100% 接入画布与工具面板
1. **触控笔与悬停完整接线**（对标图 `15`）：
   - 在 `PageStack` / `PageCanvasView` 的 `UIHoverGestureRecognizer` 悬停指示层中真实读取 `znHoverMarkerColorHex` 与 `znHoverMarkerSize`，实时渲染用户所选颜色与直径的悬停落点圆点；
   - 在文本、形状、表格、套索选择、符号盖章 5 种非画笔工具模式下，真实读取 `znPencilInTextTool` / `znPencilInShapeTool` / `znPencilInTableTool` / `znPencilInSelectTool` / `znPencilInSymbolTool`（当某工具关闭该开关时，Apple Pencil 触碰不触发该工具动作或回退手势，手指与触控笔分工严格按开关执行）。
2. **画笔高级几何识别接线**（对标图 `20`）：
   - 将 `znPenAutoStraightenLines`（一笔画直线自动拉直）、`znPenAutoArrowLines`（末端带折角自动生成带箭头形状/连接线）、`znPenAutoConnectShapes`（起止点落在已有两个形状上时自动生成 `OwlShapeConnector` 连接线）与 `ShapeSnap` / `PageStack` 落笔后识别逻辑接通（注意：普通自由手写未触发几何停顿/开关关闭时绝不篡改原生 `PKStroke`，严守 `P0-3` 零跳变红线！）。
3. **顶栏 0–9 圆形快捷工具位支持逐槽位自定义**（对标图 `04`）：
   - 为 `ZNTopBarQuickToolsStrip` 增加槽位配置存储（并入 `OwlWorkspaces.Profile` 快照）：长按顶栏快捷条或在「设置 → 工作台 → 顶栏」中，允许用户为第 `1..9` 个圆形快捷位自由挑选绑定的 `ToolExtra` / 常用指令（如一键扫描、插入图片、1:1 缩放、视图书签、新建子页、全量指令等）。
4. **渐进披露底栏全覆盖**：
   - 为文本样式弹窗（`ZNTextStyle` / `TypeStrip` 详情卡）、形状选项面板（`OwlShapeOptions`）、符号面板（`OwlSymbolShelf` / `OwlInsertTools`）、图像编辑面板（`OwlImageEditPanel`）补齐统一的 `ZNPanelFooter`（`切换 | 基本/一切 | 锁定`）与关键参数左侧 `?` 中文说明气泡。

#### 子步 `65-B`：GoodNotes 5/6 真实二进制归档页序还原 + PDF 导出 9 项逐项实测闭环
1. **升级 `OwlGoodNotesImport.swift`**：
   - 当 `.goodnotes` 解包目录中无 JSON 清单、但存在 `index.events` 或 `notes/*.events` 时，扫描 `.events` 二进制字节流中各 `attachments/` 文件名（UUID）首次出现的字节偏移位置并以此排序，精准还原多附件/多单页 PDF 的真实页序；
   - 若 `.goodnotes` 为纯手写白板/空白纸笔记（无独立 PDF/图片附件，仅含页面定义），自动按检测到的页面数创建对应空白纸张页并在首段附带友好中文说明（保留随附原件），不再直接报错中断导入。
2. **核查并补齐 PDF 导出 9 项精细能力**（对标图 `05`）：
   - 逐一复核 `NotebookExporter` 对以下 9 项的真实输出：① 适应页面/裁剪；② 仅导出笔迹（不含原底图）；③ 包含子页面递归展开；④ 纸张横线/网格底纹开关；⑤ 页面标签角标绘制；⑥ **手写识别隐藏可搜索文本层**（利用笔记已识别的手写 OCR 文本缓存或按需识别，在 PDF 对应坐标写入透明可搜索文字层，使导出的 PDF 可在系统预览/文件中 `⌘F` 搜手写字！）；⑦ 形状绑定的日程/提醒静态文本绘制入 PDF；⑧ 无限网格白板按网格切分独立 PDF 页；⑨ 按图层名称排除指定图层（如排除“草稿/答案”层）。

#### 子步 `65-C`：模拟器视觉审计扩充至 25 张高清图（覆盖 Z2–Z5 全部新界面）
- 在 `OwlVisualAuditTests.swift`（分预算独立测试或扩展图集步骤，防止单用例超时）新增 8 张必验中文高清截图：
  - `13_collection_dock_strip.png`：画布停靠的统一合集 `Dock` 胶囊条（含 `→N` 切组钮）；
  - `14_eraser_five_filters.png`：橡皮擦 5 项按笔型精细过滤面板；
  - `15_five_mode_color_palette.png`：五合一调色盘（`RGB | HSV | 1.0 | Mixer | Palettes`）；
  - `16_page_extent_padding.png`：单页设置（双倍宽 + `Pad H/V %` 百分比留白 + 无限白板开关）；
  - `17_settings_split_workspace.png`：居中双栏 9 类主设置 — 工作台 6 大区域逐按钮显隐页；
  - `18_settings_split_backup_pdf.png`：居中双栏 9 类主设置 — 自动备份与 9 项 PDF 导出图层排除页；
  - `19_home_nested_folders_tags.png`：首页左侧多级嵌套文件夹树展开态 + 彩色标签色块条与排序菜单（同时验证右侧原书架卡片未变）；
  - `20_shape_corners_calendar.png`：形状四角独立圆角九宫格、倾斜变形与系统日历/提醒绑定面板。
- 整阶段完成升版本号至 `65`，跑通全套门禁后 `[ipa] Build 65` 出包、二次验真并逐张检查 25 张截图零裁切、零叠压、零大空白！

---

### 第三棒：`Build 66` —— 全场景压测、大视图减重与全量总账终验封板

在 `Build 65` 全部功能与 25 张真图达标后，开启收官棒 `codex/ipad16-build66`：
1. **视频课程浮窗 `#1–#10` + `W57-1..4` 在新架构下的端到端联调回归**：
   - 在 8 倍超采样画布、停靠合集 `Dock`、左上常驻迷你图层窗与工作台不同栏位显隐组合下，全面复验：视频未点入纯移窗、点入调进度音量、四角缩放不穿透切集、B 站/本地/YouTube 截图下沿 2pt 时间标与重开跳播、播放列表已播/未播续播、一键取分集名作标题并从 Z3 多级嵌套大纲点击精准跳回该笔记位置。
2. **大视图减重与性能/内存加固**：
   - 将 `OwlExtras.swift`（`OwlLayersPanel` 326 行 `body`）、`OwlLunaSettingsView.swift`、`OwlPenPaletteViews.swift` 中超过 120 行的 `var body` 拆分为职责清晰的独立小 `View` 结构体，彻底根除 Xcode 编译类型推导耗时风险；
   - 压测单页含 10+ 张高清图（验证 `owlImageLongSide = 2048` 降采样防 OOM）、50+ 页 PDF/Word/GoodNotes 导入后连续快速书写 100 笔与缩放翻页流畅度。
3. **总账核销与真机终验清单交付**：
   - 对照 `OwlLuna-Codex-Handoff-ZH.md` 的 30 项历史总账、`Feedback.md` 的 16 条专项、`W57-1..4`、`P0-1..5`、`B61-1..3`、`B62-1` 及录屏 23 张真图逐项出具自动化验证矩阵与精简清晰的《用户 iPad 真机最终验收清单》（记住铁律：未经用户亲手真机确认的条目一律保持 `已修待真机验`，绝不越权标为 `真机已通过`），以 `[ipa] Build 66` 产出最终候选封板安装包！

---

## 三、全程死守的七条最高工程与产品铁律

1. **录音栏绝对不改**：全程保持 OwlLuna 现有录音按钮与浮动录音条的显示和交互方式，严禁改成录屏图 `21` 的顶部全宽录音时间轴。
2. **首页右侧绝对不改**：首页右侧书架封面卡片、写作日历、打卡、闪卡、日记保持原样，仅左侧边栏维持升级后的多级文件夹树、彩色标签条与排序筛选。
3. **原生书写与常驻橡皮红线**：保持 `Verify-Build60.py` 与 `Verify-Build61.py` 全部契约（8 倍超采样原生有色 `PKInkingTool` 直出、禁 `color: .clear`、禁抬笔替换普通笔迹、双击默认常驻橡皮、锁定层不可选）。
4. **原生串行模态红线**：全仓禁止回退 SwiftUI `.fileImporter`、`.alert`、`.confirmationDialog` 或自造全屏透明 `.notice`；文件选择统一走 `OwlSystemDocumentPickerCoordinator(asCopy: true)`，提示/重命名/删除确认统一走 `OwlSystemAlertPresenter` 原生 `UIAlertController`，未固定浮动面板点击空白或落笔即自动收起。
5. **100% 自然地道中文**：按规格书 6.4 节杜绝机翻词与英文残留，`check_chinese_ui.py` 必须 0 漏译。
6. **编译节奏纪律**：日常子步普通提交不带 `[ipa] `；每个 Build（64、65、66）整棒完成且本地 7 项门禁全过才以 `[ipa] Build XX` 触发一次云端编译，出包必做直链字节级二次验真。
7. **诚实汇报纪律**：严格区分「本地测试通过」「模拟器通过」与「用户真机已通过」，模拟器任何单项超时或失败必须查原始日志修透，绝不掩盖。
