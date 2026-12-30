# Build 61 实施与验收规格卡 · 三项 Build 60 真机实测修复（最高优）+ 阶段 Z2

> **制定与更新记录**：`[Antigravity · Gemini Carbon (档位 High / Effort 1.00)]` 于 `2026-12-30 13:06 UTC` 根据用户对 `Build 60`（`a214ddc`）的**第一手 iPad 真机实测反馈**紧急升级，并推送至主交接分支 `origin/codex/owlluna-handoff`。
> **最高优先级纪律**：用户真机确认 Build 60 常规书写大问题已解决，但实测暴露出 **3 项严重阻塞使用的真机问题（`B61-1` 极细笔触底不再变细、`B61-2` 首页导入点击无反应且笔记内点选文件后无反应 + 需支持 GoodNotes 导入、`B61-3` 图层弹窗上方一大片空白）**。**Build 61 必须将彻底根治这 3 项真机问题作为第一优先级（先于 Z2 新特性完成并做端到端选文件落地测试），随后在同一版本完成阶段 Z2！**

---

## 一、【最高优先级 P0 真机修复】用户实测 Build 60 暴露的 3 项问题源码真凶与强制根治方案

### 1. `B61-1` · 极细笔小于原生下限后调节粗细不再起作用（严禁退回透明墨水双轨制！）

- **用户真机现象**：「现在的笔确实没有大问题，但是切换到极细的时候没有适配好。当画笔变细以后，书写的宽度就不再变化了，依旧是它能够适配的最小尺寸，小于这个尺寸后调整粗细就不再起作用。」
- **源码真凶**（`OwlLuna/Models/ToolPreset.swift:339-348`）：
  - `ToolPreset.tool(zoom:)` 直接将 `requested`（如 `0.15`、`0.25`、`0.5`、`0.8`）传给 `PKInkingTool(native, color: visible, width: requested)`。
  - 系统 PencilKit 的 `PKInkingTool` 内部对所有笔刷强制执行 `ink.validWidthRange.lowerBound` 钳制（即使回退到 `.pen` / `.monoline` 也有 `~1.0–1.5pt` 的原生下限，`.marker` 更高），导致 `< 1.0pt` 的所有档位在真机上写出来粗细完全一样！
- **强制根治方案（画布固定超采样原生坐标系，100% 原生直出、0 透明墨水、0 抬笔替换）**：
  - **绝对红线**：严禁恢复 `color: .clear`、`FineInk` 假丝带或 `canvas.hold` 抬笔替换（`Verify-Build60.py` 契约必须保持全绿）！
  - **物理级原生解法**：让 `PageCanvasView`（`PKCanvasView`）内部工作在固定 **`K = 8` 倍（或 `4` 倍）高精度绘制坐标系**中：
    1. `PKCanvasView` 的绘制空间尺寸按页面逻辑点的 `K` 倍布局，同时对 `PKCanvasView` 施加 `1 / K` 的显示比例（或通过 `PKCanvasView` 的缩放层级呈现），传给 `PKInkingTool` 的原生宽度为 `requested * K`；
    2. 当 `K = 8` 时：用户选 `0.15pt` → `PKInkingTool` 实际运行在 `1.2pt`（高于系统 `lowerBound`）；选 `0.25pt` → `2.0pt`；选 `0.5pt` → `4.0pt`；选 `0.8pt` → `6.4pt`！甚至 `.fountainPen` / `.pencil` 等纹理笔在 `0.4pt` 时（`0.4 * 8 = 3.2pt`）也能保留原汁原味的自身笔锋纹理而无需被迫退化成 `.pen`！
    3. 内存与磁盘中的 `NotebookDocument` / `PKDrawing` 存档坐标仍保持标准 `1x` 页面点坐标（仅在 `PKDrawing` 进出 `PageCanvasView` 边界时做恒等线性 `×K` / `÷K` 变换；**用户在画布书写落笔与抬笔全程都在同一个 `K` 倍 `PKCanvasView` 内完成，落笔后绝不重刷当前 `canvas.drawing`**，因此**书写中与抬笔后 100.00% 像素级完全一致，0 丢字、0 跳变，且 `0.15pt ~ 80pt` 全程丝滑连续变细**！同时同步适配 `PressureEraser` / 套索在画布上的坐标系数）。

---

### 2. `B61-2` · 首页点击各种导入毫无反应 + 笔记本内点选要导入的文件后毫无反应（含 GoodNotes 导入）

- **用户真机现象**：
  1. 「在首页里面点击导入文件，各种导入 PDF、导入 Word、PPT、Excel、Markdown 还有导入 Goodnotes，这些按钮点了都没有任何的反应（连文件框都不弹）。」
  2. 「在笔记本内部点击右上角的三个点，再点导入文件，它可以弹出这个文件框，可是我点了我要导入的文件以后，依旧没有任何的反应。」
- **已查明的源码真凶（模拟器只测了“打开后点取消”，漏掉了真机最致命的两个环节！）**：
  - **真凶 A（首页为何连框都不弹）**：
    1. Build 59/60 只把编辑器改成了 UIKit `UIDocumentPickerViewController`，**完全没改首页**！首页 `ShelfView.swift:285, 286, 291` 与 `LibraryRootView.swift:217` 在同一 `NavigationSplitView` 层级上**同时挂载了 4 个 `Color.clear.fileImporter(...)`**——在 iPadOS 16.6 上多个 SwiftUI `.fileImporter` 同树共存会直接导致系统导入桥接器静默失灵！
    2. 首页右上角 `+` 新建菜单使用的是 `OwlLunaMenu`（底层是 `PanelHost` 弹出的 `.overFullScreen` `UIHostingController`），而 `OwlPresenter.swift:122` `dismissBlockingPopoverIfNeeded()` 只清理 `.popover`，当 `.overFullScreen` 退场衔接或存在多个 `.fileImporter` 时直接静默失败！
  - **真凶 B（笔记本内为何弹出文件框后，点选了文件却毫无反应！）**：
    1. **后台误拔 `picker.delegate`（头号杀手，`OwlFilePresentation.swift:137-141` & `EditorView.swift:1709-1725`）**：
       - `OwlFilePresentation.swift:137` 在 `host.present(picker, animated: true)` 完成闭包里写了 `guard let window = anchor?.window, picker.viewIfLoaded?.window === window else { Self.dismissIfPresented(picker); self.complete(picker, url: nil); return }`！
       - 在 iPadOS 16.6 真机上，系统 `DocumentManager` 跨进程远程宿主接管期间（或用户在文件框里浏览找文件触发了超时/状态更新），一旦 `self.complete(picker, url: nil)` 或 `filePresentation.cancel(id)` 被调用，`EditorView` 会把 `filePresentation.request` 置为 `nil` → **SwiftUI 立即卸载 0×0 的 `OwlEditorDocumentPicker` 视图** → 触发 `dismantleUIView` → `coordinator.stop()` → **`picker.delegate = nil`**！而此时 `Self.dismissIfPresented` 因 `presentingViewController` 远程过渡态并未能关掉屏幕上的文件框！**结果文件框还开在用户眼前，但它的 `delegate` 已经被拔成了 `nil`——用户点选任何文件，系统收起文件框后根本不会回调 App，100% 零反应、零报错！**
    2. **`asCopy: false` 在真机云盘/第三方文件源下的跨沙盒权限失效（`OwlFilePresentation.swift:127`）**：
       - 现行代码使用 `UIDocumentPickerViewController(..., asCopy: false)`，拿到外部安全作用域 URL 后丢进异步 `Task`（`document.perform { run.add ... }`）才调用 `startAccessingSecurityScopedResource()`。在真机 iCloud Drive / 第三方文件 Provider 下，`didPickDocumentsAt` 同步栈返回、远程 picker 进程退出后临时权限令牌可能立即失效，或未下载云端文件协调失败。
    3. **缺少 GoodNotes（`.goodnotes`）导入支持**：首页菜单与解析器目前仅有「导入 ZoomNotes 笔记」，缺少用户刚需的 **「导入 GoodNotes 笔记…」** 入口与 `.goodnotes` 包解析器。
- **强制根治方案（全 App 统一长生命周期控制器级 `UIDocumentPicker(asCopy: true)` + `.goodnotes` 导入）**：
  1. **新建全 App 统一的 `@MainActor final class OwlSystemDocumentPickerCoordinator`（长生命周期对象，绝不依托 0×0 `UIViewRepresentable.dismantleUIView` 存活！）**：
     - **首页（`ShelfView` + `LibraryRootView` + 侧栏）与编辑器（`EditorView` 更多菜单/添加菜单/工具总表）全部共用这一套原生 UIKit 选择器**，**彻底删除 `ShelfView.swift` 和 `LibraryRootView.swift` 中全部 4 处 SwiftUI `.fileImporter(...)`！**
     - 统一使用 **`UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)`**（系统 `DocumentManager` 进程自动完成云端下载并将所选文件安全拷贝进 App 沙盒 `tmp-Inbox`，交给 App 的直接是 100% 本地可读沙盒文件，读完入库后清理临时副本）！
     - **彻底删除 `picker.viewIfLoaded?.window === window` 自杀校验，严禁任何后台定时器在文件框仍展示在屏幕上时清空 `picker.delegate`！** `Coordinator` 强持有当前 `picker` 与 `delegate` 直至 `didPickDocumentsAt`、`documentPickerWasCancelled` 或 `presentationControllerDidDismiss` 真正由系统触发为止！
     - 从 `OwlLunaMenu` / `PanelPresenter` 菜单点击导入项时，必须通过菜单的 `panelClose(then: { ... })`（与 Build 60 修好的图层钉住关闭链一致）确保菜单 `.overFullScreen` 宿主**彻底 dismiss 完成后**再直接从当前活跃窗口顶层稳定 `UIViewController` 调用 `present(picker, animated: true)`！
     - 若文件解析失败，必须通过 `OwlSystemAlertPresenter` 弹出清晰中文错误提示，绝不允许静默吞错！
  2. **新增「导入 GoodNotes 笔记（`.goodnotes`）」支持**：
     - 在首页 `+` 新建/导入菜单及通用笔记本导入中显式提供 **`导入 GoodNotes 笔记…`**（放行 `.goodnotes` / `com.goodnotesapp.notebook` / `.zip` / `.data`）；
     - 实现 `OwlGoodNotesImport.swift`：解包 `.goodnotes`（标准 ZIP 归档），提取 `attachments/` 内的内嵌 PDF 底图与页面资源（及可解析的页面顺序/图像），自动生成带完整底图的可编辑 OwlLuna 笔记本（并在笔记本内导入入口选到 `.goodnotes` / `.znd` 时也能友好导入或提示转为整本/插页，绝不无反应）。
  3. **模拟器测试升级（禁止只测“点取消”假绿灯！）**：
     - 除验证打开选择器外，必须在 XCTest 中实测从首页与编辑器完整走通 `OwlSystemDocumentPickerCoordinator` 的 `didPickDocumentsAt` 真实回调链路（覆盖 PDF、DOCX、图片、`.goodnotes` 样本包）直至新笔记出现在书架 / 新页面插入当前笔记！

---

### 3. `B61-3` · 图层弹窗上方有一大片空白（外加 `08c` / `06` 底栏叠压一并清零）

- **用户真机现象**：「另外在这个图层上方有一大片的空白，这个 UI 有一点问题。」
- **源码与截图真凶**（已在 `visual-audit/build-60/08_layers_popover.png` 亲眼核实，源码位于 `OwlLuna/Editor/OwlExtras.swift:1213-1405`）：
  - 在 `08_layers_popover.png` 中，图层弹窗顶部蓝色标题栏下方的 `+ | ≡ | 管理` 工具行与 `🔍 搜索图层` 之间被硬生生撑开了 **~110pt 高的纯空白区**！
  - 根因：`PanelPlacement` 赋予面板较大可用高度时，`OwlLayersPanel` 内部 `List` 被限制了 `maxHeight: 380`（且仅 1–2 个图层时内容很短），而顶部的 `+ | ≡ | 管理` `HStack` 内部按钮含 `.contentShape(Rectangle())` 却**未加 `.fixedSize(horizontal: false, vertical: true)`**，导致 `VStack` 把多余高度全部分配给了顶部工具行！
- **强制根治方案**：
  1. 在 `OwlLayersPanel` 中：给顶部工具行 `HStack`（固定 `height: 40`）、搜索栏、状态提示文本、底部「页面背景不透明度」区与「钉住迷你窗」底栏全部加上 `.fixedSize(horizontal: false, vertical: true)`；将图层列表改为按实际图层行数紧凑自适应高度（例如按行数计算 `min(max(CGFloat(visibleLayers.count) * 66 + 28, 96), 340)` 或紧凑 `ScrollView + LazyVStack`），**图层少时整个图层卡片自动收短紧贴内容，上方与下方 0 多余空白**！
  2. 一并修复此前截图审出的 `08c_pencil_quick_panel.png`（`ZNPencilQuickPanel.swift`）与 `06_tools_grid_popover.png`（`ToolsCard.swift`）中 `ZNPanelFooter` 底栏叠压内部 `ScrollView` 末行的问题（给 `ZNPanelFooter` 统一加 `.fixedSize(horizontal: false, vertical: true).layoutPriority(1)` 与不透明 `Color.board` 背景，移除内部 `ScrollView` 的 `idealHeight` 强撑），并在 Build 61 的 `08`、`08c`、`06` 三张模拟器截图中逐张验证版面紧凑、零空白、零叠压！

---

## 二、阶段 Z2（Build 61 同版推进）四大核心模块（对标录屏真图 `11`、`12`、`14`、`17`–`20`）

> 在率先完成并自测通过第一节 `B61-1`、`B61-2`、`B61-3` 三项真机修复后，于同一 `Build 61` 继续完成以下阶段 Z2 模块（全程死守：**录音栏保持现状不改；首页右侧书架/日历/打卡/闪卡/日记不改；`Verify-Build60.py` 五大契约不退化；100% 自然中文**）：

### 模块 Z2-1 · 橡皮擦 5 项精细过滤与可选擦除对象（对标图 `12`）
- `EraserOptions` 接入 `ZNPanelFooter` 与 `?` 中文说明；
- 完整接通：① 局部/整笔切换；② 命中后可选自动回笔（默认关）；③ 仅擦当前活动层；④ **按画笔类型精细过滤擦除**（`全部笔迹` / `仅荧光笔` / `仅铅笔草稿` / `仅钢笔与针管笔` 等，兼容 `highlighterOnly`）；⑤ **可选擦除未锁定层非笔迹对象**（默认关防误擦）。

### 模块 Z2-2 · 画笔与文本按「图层名称」跨页/跨本自动路由闭环（对标图 `12`、`18`）
- `ToolPreset` 与文本默认样式新增 `assignedLayerName: String?`（按同名未母版层跨页/跨本优先匹配，兼容 `assignedLayerID`；隐藏未锁层正常写入，锁定同名层禁止写入并回退当前未锁层轻提示）；
- 新增 `znAutoCreateAssignedLayer`（目标层不存在时自动静默创建同名层）；未开启自动建层时采用顶部**非阻塞轻提示条 + `[一键新建「X」并迁入]`**（严禁弹模态框打断书写）。

### 模块 Z2-3 · 统一合集 `Dock` 停靠胶囊条 + `→N` 免弹窗轮换（对标图 `11`、`14`、`17`、`19`）
- 贯通钢笔盒组、文本样式组、几何形状组、符号组、选区常用动作组的统一命名分组与画布 `Dock` 停靠胶囊条（自动避让现有栏位，末端带 **`→N`** 按钮一键循环切换下一分组，无需开弹窗），支持分组 `.json` 导入导出（复用第一节新 `OwlSystemDocumentPickerCoordinator`）。

### 模块 Z2-4 · 套索选区对齐吸附虚线与局部抓图「仅截取底图」（对标图 `19`）
- `OwlLassoOptions` 接入渐进披露底栏；拖动选区/对象支持智能对齐吸附参考虚线（可开关）；
- 屏幕局部抓图工具条新增 **`仅底图（忽略手写与前景批注）`** 开关。

---

## 三、Build 61 门禁、测试与单次集成出包要求

1. **自动化门禁（全部接入 `Verify-Portable.sh`）**：
   - `Verify-Build60.py` 全量通过；
   - 新增 `Verify-Build61.py` / Swift 测试强制校验：① 极细笔 `0.15pt / 0.25pt / 0.5pt / 0.8pt / 1.5pt` 在超采样原生坐标系下生成严格单调递增的真实线宽（且零 `color: .clear`）；② 全仓 0 处 SwiftUI `.fileImporter(` 残留，首页与编辑器统一走 `OwlSystemDocumentPickerCoordinator(asCopy: true)` 且无 `picker.viewIfLoaded?.window === window` 误杀逻辑，`.goodnotes` 样本包解包生成有效页面；③ 图层面板无多余空白拉伸；④ Z2 橡皮过滤、按名归层、合集 `Dock` `→N` 轮换与仅底图抓图单测通过。
2. **模拟器视觉与功能复验**：
   - 重点核验 `08_layers_popover.png`（上方大空白已彻底消失）、`08c_pencil_quick_panel.png` 与 `06_tools_grid_popover.png`（底栏叠压已彻底消失），以及首页/编辑器文件导入完整回调落盘测试全过。
3. **单次编译发布**：日常子步不带 `[ipa] `；整阶段完成将 4 处版本号升至 `61`、7 项本地门禁全过后，以 `[ipa] Build 61: 修复极细笔下限、全链路文件与GoodNotes导入及图层空白，完成阶段Z2` 推送出包并完成 GitHub 直链二次验真。
