# Build 60 最高优先级（P0 救火阻塞项）：五大核心体验 Bug 源码级根因与强制根治规格卡

> **制定记录**：`[Antigravity · Gemini Carbon (档位 High / Effort 1.00)]` 于 `2026-12-29 18:32 UTC` 基于 `origin/codex/ipad16-build59`（`e48563b`，核验该 5 处代码与 Build 57 一致）最新源码逐行排查定位。
> **最高调度指令**：用户明确指出以下 **5 项真机阻塞问题**已严重导致笔记无法正常书写、擦除与弹窗操作，且部分问题多次反馈仍未彻底解决。**下一阶段（Build 60）必须将彻底根治这 5 项 Bug 列为绝对第一优先级（P0），先于一切新功能推进！未将这 5 项全部根治并通过契约测试前，严禁往前堆叠次要特性。**

---

## P0-1 · 锁定的图层绝不允许被选中（图层列表与画布对象双向彻底锁死）

### 用户实机现象
> “关于锁定的图层，它就应该是没有办法被我选中的。”

### 已查明的最新源码真凶
1. **`OwlLayerLogic.current(in:preference:editing:)` 未过滤已锁定图层**（`OwlLuna/Editor/OwlLayerLogic.swift`）：
   - 现行代码：`if let preference, let layer = definitions.first(where: { $0.id == preference }), !layer.isMaster || masterID == preference { return preference }` 以及兜底 `definitions.first(where: { !$0.isMaster })?.id` **均未检查 `!layer.locked`**！
   - 导致后果：当用户在图层面板把当前活动图层点“锁”图标锁定时（`OwlExtras.swift:toggleLocked`），该锁定图层**依然保持为当前被选中的活动图层（`currentID`）**！并且不仅显示为选中，还会连锁导致下面 P0-2 的 `acceptsInk` 返回 `false` 使橡皮擦瘫痪！
2. **本页独立图层与画布点选/套索漏判 `page` 级锁定层**：
   - `LassoObjects.isSelectable(_ item: PageItem, notebook: UUID? = nil)`（`OwlLuna/Canvas/LassoObjects.swift:103`）调用 `OwlLayers.isLocked(item, notebook: notebook)` 时**未传入当前 `page: NotebookPage`**！当页面启用「本页独立图层」时，只会去查全局共享层而漏掉本页图层的锁定状态，导致本页已锁定图层上的对象仍可被套索或点选命中！
   - 同时 `OwlExtras.swift:1866` 的 `choose(_ layer: OwlLayer)` 仍写着 `guard !layer.locked, layer.visible`，误把“隐藏但未锁定”的图层也禁止选中（违背 #22 隐藏未锁层可选可写规则）。

### 强制根治方案
1. **图层选中状态机锁死**：
   - 修改 `OwlLayerLogic.current(in:preference:editing:)`：凡 `layer.locked == true` 的图层**永远不能返回为 `current`**！优先返回未锁定的非母版层（`!$0.locked && !$0.isMaster`，无论 `visible` 为 `true` 或 `false`）；若全部普通层均被锁定则返回 `nil`。
   - 在 `OwlLayersPanel.toggleLocked` 与迷你图层窗切换锁定时：一旦被锁定的图层原本是 `currentID`，立即自动将 `currentID` 切换到第一个未锁定的普通层（若无未锁定层则置 `nil` 并清空当前画布选区）。
   - `OwlLayersPanel.choose(_ layer: OwlLayer)` 改为 `guard !layer.locked else { copyStatus = "已锁定的图层无法选中"; return }`（放行隐藏未锁定层，彻底拦截锁定层）。
2. **画布点选与套索 100% 屏蔽锁定层内容**：
   - 为 `LassoObjects.isSelectable`、`OwlLayers.isLocked` 以及 `PageStack.swift` 中所有单击/双击/长按点选 `PageItem`（文本、图片、形状、贴纸、表格、视频截图）和笔迹套索命中入口，**强制传入当前 `page: NotebookPage`**；
   - **铁律**：只要对象或笔画所属图层在当前页的 `effective` 图层定义中 `locked == true`，在任何模式下（即使套索开启了“包含单个锁定对象 `includeLocked`”）也**绝对不可被点选、不可被框选、不可移动或弹出编辑框**；图层被锁定的瞬间，自动清除画布上属于该图层的既有选区。

---

## P0-2 · 橡皮擦无法正常擦除，且一碰屏幕就立刻跳回画笔

### 用户实机现象
> “现在橡皮擦没有办法正常的使用，我没有办法擦到东西，我一用它，它就会跳回到笔。”

### 已查明的最新源码真凶
1. **为什么一碰屏幕就立刻跳回画笔（双重陷阱）**：
   - **陷阱 A**：`PageStack.swift:6190, 6196`、`OwlLunaSettingsView.swift:25`、`OwlWorkspaces.swift:212` 将 Apple Pencil 双击手势 `SettingsKey.pencilDoubleTap` 的默认值硬编码成了 **`.temporaryEraser`（一次性临时橡皮：碰一下屏幕抬笔就强制切回画笔）**，而非标准的 `.eraser`（常驻橡皮）！
   - **陷阱 B**：`PageStack.swift:1373` 在 `pressureEraserFinished` 最开头写了 **`defer { self.toolbox.finishEraserRub() }`**！哪怕紧接着第 1374 行 `guard ... acceptsInk(canvas)` 检查失败直接 `return false`（**一笔都没擦**），或者只是手误轻点空白处没擦到任何笔画，`defer` 也会无条件触发 `finishEraserRub()`（若处于 `temporaryEraser` 或用户旧配置中 `eraser.returnToPen == true`，一抬手立刻跳回画笔）！
2. **为什么完全擦不到东西（三重阻断）**：
   - **阻断 A**：`PageStack.swift:1363` 与 `1374` 把压感橡皮绑死在 `acceptsInk(canvas)`（`PageStack.swift:2936`：`return layer.visible && !layer.locked && !layer.isMaster`）上！一旦当前活动层是隐藏层（#22）或者因 P0-1 停留在已锁定层，`acceptsInk` 直接返回 `false`，橡皮擦被彻底禁用，一笔都擦不掉，紧接着走 `defer` 跳回画笔！
   - **阻断 B**：`PressureEraser.swift:96-112` 中 `contour(slice)` 生成的是由 28 个十二边形与梯形叠合的自相交路径，未先调用 `.normalized(using: .winding)` 就直接传给 iOS 16 `CGPath.intersects` 与 `originalMask.subtracting(erase)`，在 iPadOS 16.6 CoreGraphics 下对复杂重叠路径会产生布尔裁剪失效返回空/不命中！
   - **阻断 C**：刚写完尚未落盘（仍在 `canvas.held` 中）或经过 P0-3 `FineInk` 变换的笔画，与 `document.loadedInk(id)` 状态不同步。

### 强制根治方案
1. **彻底修正跳回画笔逻辑**：
   - 将 `SettingsKey.pencilDoubleTap` 在全仓的默认值从 `.temporaryEraser` **统一改为 `.eraser`（标准常驻橡皮：双击切橡皮，一直擦到用户再双击或手动点笔为止）**；对旧 `UserDefaults` 做一次性版本迁移（Build 60 首次启动将旧默认 `.temporaryEraser` 与 `eraser.returnToPen` 重置为常驻 `.eraser` 和 `returnToPen = false`，之后只有用户在设置里显式手动开启才生效）。
   - 移除 `PageStack.swift:1373` 放在 `guard` 之前的无脑 `defer { self.toolbox.finishEraserRub() }`！仅在**确实处于用户主动开启的 `returnToPen` / `temporaryEraser` 且本次擦除真正命中并修改了笔迹（`didErase == true`）**后才允许回笔；空点或未命中时保持橡皮在手！
2. **彻底修复擦除命中与图层判定**：
   - 新增专用的 `canErase(on canvas: PageCanvasView) -> Bool` 替代 `acceptsInk(canvas)`：只要 `paperEditable` 为真，且（若开启 `onlyCurrentLayer` 则当前层未锁定；若未开启 `onlyCurrentLayer` 则本页存在任意可见未锁定图层），橡皮擦即 100% 启用！
   - 在 `PressureEraser.erasing` 中对每个擦除分块路径 `chunk.path` 与合并后的 `candidate` 统一先执行 `.normalized(using: .winding)` 再做 `intersects` 与 `subtracting`；结合 P0-3 废除 `held` 延迟替换后，画布上的笔画与 `document.loadedInk(id)` 永远 1:1 同步，指哪擦哪！

---

## P0-3 · 画笔书写异常：写过的字凭空消失 + 写完抬笔瞬间粗细突然跳变（多次反馈未解顽疾）

### 用户实机现象
> “这个笔现在书写不正常，我没有办法正常的书写，写过的字它会变没有，然后呢，写完了以后，它会突然从一个大小跳到另外一个大小，这是不对的，而且我已经多次反馈过这个问题都没有给我解决。”

### 已查明的最新源码真凶（100% 石锤！）
罪魁祸首是现行 `FineInk.swift` + `ToolPreset.canvasTool` + `PageStackViews.hold / reshaped` 的**“透明墨水 + 假 `CAShapeLayer` 丝带 + 抬笔矩阵替换”双轨架构**：
1. **触发面极广**：PencilKit 中 `.fountainPen` / `.watercolor` / `.crayon` / `.pencil` / `.marker` 的 `ink.validWidthRange.lowerBound` 高达 `1.5pt ~ 6.0pt`，导致用户日常在 `0.3pt ~ 3.0pt` 写字时几乎全部落入 `pen.isFine == true`（`ToolPreset.swift:359`）！
2. **为什么写过的字会凭空变没有**：
   - 当 `isFine == true` 时，`ToolPreset.canvasTool`（第 369 行）竟然给 `PKCanvasView` 传入 **`PKInkingTool(inkType, color: .clear, ...)`（全透明看不见的墨水！）**，书写时屏幕上看到的只是 `FineInk` 临时画的 `CAShapeLayer`！
   - 抬笔时，`finishLandedStroke` 调用 `canvas.hold(finished, for: drawn)`（`PageStackViews.swift:472`），紧接着读取 `canvas.ink` 调 `reshaped(for: stroke)`（第 480–490 行）：
     ```swift
     let scale = waiting.reshaped.owlTransformScale
     guard scale < 1,
           stroke.transform == CGAffineTransform(scaleX: 1 / scale, y: 1 / scale).concatenating(waiting.reshaped.transform)
     else { return nil }
     ```
   - **致命漏洞**：① 64 位浮点数下 `(1 / scale) * scale` 存在 `1e-16` 舍入误差，而 `CGAffineTransform.==` 是零容差精确比较；② 当 `paperOrigin != .zero`（有纸外白板偏移）时，第 473 行右乘平移矩阵后与左乘 `1 / scale` 缩放矩阵不可交换，矩阵比较直接 `false`；③ 连续快速书写或手掌擦碰导致 `fineUnboundPreviews` 队列失步时，`PageStack.swift:1548` `startedFine` 取到 `nil`！
   - 一旦任一情况发生，`reshaped(for:)` 返回 `nil`，**留在画布和文档里的就是 `color: .clear` 的全透明笔画**！0.1 秒后临时 `CAShapeLayer` 丝带一撤除，**刚写好的字立刻在眼前凭空消失**！
3. **为什么写完抬笔瞬间会“突然从一个大小跳到另一个大小”**：
   - 写字过程中渲染的是 `FineInk.radius` 自编的几何宽带（无纹理、线性半径 `drawingWidth / 2`、自编压感公式 `0.38 + 0.62 * pow(force, 0.7)`）；
   - 抬笔落盘（`showHeld`）撤掉假丝带、换成 PencilKit 原生 `PKStroke` 时，PencilKit 各笔型的真实着色宽度、压感膨胀曲线、笔尖倾角与 `FineInk` 假丝带相差 `1.5x ~ 3x`（再加上可选的 `LineSmoothing.reshaped` 抬笔路径重算）！**只要书写态和落盘态用的是两套不同渲染器，抬笔就必定发生肉眼可见的粗细跳变！**

### 强制根治方案（一刀斩断双轨制，回归 100% 原生 PencilKit 所见即所得）
1. **彻底停用并移除普通书写路径上的 `FineInk` 透明墨水机制（禁止 `color: .clear` 写字！）与 `canvas.hold` 抬笔尺寸替换！**
   - `ToolPreset.canvasTool` 必须**始终使用真实的 `uiColor`（严禁返回 `.clear`）**，由 PencilKit 原生实时绘制、原生直接落盘！
   - 默认彻底关闭抬笔 `LineSmoothing.reshaped` 对点尺寸/路径的篡改：**笔尖在屏幕上实时画出来是什么粗细和形状，抬笔后就原封不动保留那根原生 `PKStroke`，零替换 = 零丢字 = 零大小跳变！**
2. **极细线宽（低于部分笔型 `validWidthRange.lowerBound` 时）的无跳变原生实现**：
   - 方案 A（首选，100% 原生无跳变）：将 `PageCanvasView` 的内部 PencilKit 绘制坐标系按固定高精度倍率（例如 `fineCoordinateScale = 4.0`，画布 layer/bounds 放大 4 倍再以 `CGAffineTransform(scaleX: 0.25, y: 0.25)` 呈现，或对低于某纹理笔刷原生下限的极细档统一采用原生支持超细线的 `.pen` / `.monoline` 真实宽度直出）——使 PencilKit **在书写实时阶段和落盘阶段使用的是完全同一个 `PKCanvasView` 与同一个 `PKInkingTool`**，既能写出 `0.25pt` 极细实线，又从物理上保证**书写中与抬笔后 100.00% 像素级完全一致，绝无一丝跳变，更绝不可能丢字**！
   - 增补自动化契约断言：禁止任何正常书写路径向 `PKCanvasView.tool` 传入 `alpha == 0` 的 `PKInkingTool`，并断言落盘 `PKStroke` 与实时 `PKInkingTool` 颜色/宽度严格一致。

---

## P0-4 · 弹出的功能框点击空白处自动消失（无需每次点叉或完成）

### 用户实机现象
> “我希望弹出的这些功能框在我点击空白处的时候可以自动消失，不要让我单独再去点一下叉或者是完成之类的。”

### 已查明的最新源码真凶
1. **多处浮动面板直接用 SwiftUI `.overlay` 贴在 `EditorView` 上，根本没有外部点击收起遮罩**：
   - 例如 `EditorView.swift` 中的 `owlFavoritesOverlay`（底部常用功能展开卡）、颜色/集合辅助条、部分工具二级浮层等，点击画布空白处不会触发关闭。
2. **`PanelPresenter` 的 `PanelStage` 外部点击层层级与命中盲区**（`OwlLuna/Design/PanelPresenter.swift:666-709`）：
   - `PanelStage` 中 `GeometryReader`（全屏尺寸）位于 `.background { Button { close(nil) } }` 之上，且停靠栏区域（顶栏/工具栏空白处）或 `owlClampedSheet` 转换出的大卡片在某些尺寸下未响应画布空白点击；此外用户开始在画布上落笔书写（`onTouchDown`）时，部分打开的 `owlPanelRequest` / `showingLayers` / `showingPages` 面板未自动收起。

### 强制根治方案
1. **全编辑器统一的「点空白处 / 落笔即收起未固定面板」机制**：
   - 在 `PanelStage` 中，只要 `pinned == false`（用户未主动点击钉住/锁定面板），在全屏舞台安装可靠的外部触摸关闭层：**凡触摸点落在面板卡片 `cardFrame` 之外的任何位置（画布空白处、边缘留白处），立即执行 `close(nil)` 自动收起面板**！
   - 对 `EditorView` 中所有非 `PanelPresenter` 的 `.overlay` 展开态浮动框（如 `owlFavoritesOverlay`、二级选择卡等），全部补齐外部点击透明收起层，并在 `session.onTouchDown`（用户用笔或手指接触画布准备书写/操作时）**一键自动收起所有未固定（`!pinned`）的弹出功能框**！

---

## P0-5 · 极其致命的整屏卡死：弹出重命名、删除页面等提示框时整个界面彻底冻结崩溃

### 用户实机现象
> “我现在但凡是有什么弹出的框，就会整个界面都卡死。比方说我重命名，它弹出一个重命名的框，就会完全地卡死。再比如说我要删除这一页，我点删除，完了以后它有一个弹窗，也会导致整个界面卡死。有很多处这种类似的问题，导致整个界面崩溃，我必须要关掉重开。”

### 已查明的最新源码真凶（100% 石锤！）
罪魁祸首是 `OwlLuna/Design/Notices.swift` 与 `OwlLuna/Design/OwlClampedSurfaces.swift` **用 `PanelPresenter(..., notice: true)`（底层创建 `modalPresentationStyle = .overFullScreen` 的透明 `UIHostingController`）自造假 Alert，替换了全仓 43 处确认框与重命名输入框**（包括 `EditorView.swift:1133` 的删除页面、`1156` 的重命名笔记本、`PageNavigator.swift:147` 的删除页面、`ShelfView.swift:323` 的重命名笔记本、`LibrarySidebar.swift:146` 的重命名文件夹等）！

在 iPadOS 16.6 真机上，这套自造 `.notice` 触发了 **3 条必死锁链**：
1. **同帧模态套娃与僵尸全屏玻璃板死锁**：
   - 用户几乎总是**先点开一个菜单或面板**（如 `OwlMoreMenu` 更多面板、`PageNavigator` 页面面板、图层面板或长按菜单——它们本身就是一个 `PanelHost` 弹出的 `.overFullScreen` `UIHostingController A`），再点里面的「重命名」或「删除此页」。
   - 按钮回调在同一帧内既关闭外层菜单 `A`（`shown = false` → `A.dismiss`），又打开 `.notice` 的 `PanelHost B`（`confirmingDelete = true` / `renaming = true` → `B.present`）！
   - UIKit 在 `A` 正在被拔除或层级切换的窗口期对 `.overFullScreen` 的 `B` 产生 `presentedViewController` 竞态：要么 `B` 的全屏透明 `UIHostingController.view` 盖在了整个 `UIWindow` 上但内部 `NoticeStage` 卡在 `shown = false`（`opacity: 0`，看不见弹窗却挡死全屏 100% 触摸！），要么响应链断裂按钮点不动——**且 `NoticeStage`（`PanelPresenter.swift:748`）甚至没有任何背景点击逃生通道，整个屏幕彻底冻死，只能强杀重开！**
2. **`FirstFieldFocus` + `CFRunLoopObserver` 主线程焦点死循环（所有重命名弹窗必卡死）**：
   - `Notices.swift:145` 的 `FirstFieldFocus` 在 `didMoveToWindow` 中递归遍历视图树强调 `UITextField.becomeFirstResponder()` 拉起键盘 → 键盘改变几何坐标唤醒 `PanelSpot` 挂载在 `.commonModes` 上的 `CFRunLoopObserver`（`PanelPresenter.swift:360`）→ 每轮 RunLoop 触发 `settle()` / `host.sync()` 重刷 `UIHostingController.rootView` → 与 iPadOS 16.6 键盘和 `PKCanvasView` 焦点抢占形成死锁！
3. **残余 SwiftUI `.alert` / `.confirmationDialog` 从未收起的自定义面板或 `Menu` 同帧弹出**：
   - 如 `OwlExtras.swift`、`OwlSymbolShelf.swift` 等内部直接挂的 SwiftUI `.alert`，当叠加在自定义 `.overFullScreen` `PanelHost` 上时同样会与 `PanelHost` 争抢顶层 `UIViewController`。

### 强制根治方案（彻底废除自造 `.notice` 模态层，统一走原生 UIKit `UIAlertController` 串行队列）
1. **彻底废弃 `Notices.swift` 与 `OwlClampedAlert` 基于 `PanelPresenter` / `UIHostingController(.overFullScreen)` 的呈现实现！**（同时删除 `FirstFieldFocus`！）
2. **新建纯正 UIKit 原生串行弹窗调度器 `OwlSystemAlertPresenter`（`@MainActor`）**，并将全仓所有 `.notice(...)`、`owlClampedAlert(...)` 及面板内嵌的高危重命名/删除确认框**统一桥接到原生 `UIAlertController(title:message:preferredStyle: .alert)`**：
   - **串行防撞机制**：当收到弹窗请求（无论是带 `UITextField` 的「重命名 / 跳转页码」，还是带破坏性按钮的「删除此页 / 删除图层 / 删除笔记」）时：
     1. 若当前顶层存在正在执行 `isBeingDismissed` / `isBeingPresented` 的控制器，或调用方刚触发了浮动面板 `PanelHost` 关闭，调度器自动在主队列等待前一个控制器彻底稳定（最多轮询等待几帧直至 `isBeingDismissed == false`）；
     2. 沿着当前活跃 `UIWindowScene` 的 `keyWindow.rootViewController` 找到最顶层**稳定存活**的 `UIViewController`；
     3. 直接调用系统原生 `topVC.present(UIAlertController, animated: true)`（输入框直接用系统原生 `alert.addTextField`，由 UIKit 原生接管键盘焦点，100% 稳定流畅、绝无透明遮罩残留、绝无死锁！）。
   - **保留声明式接口零侵入替换**：可以直接把 `View.notice(...)` 和 `View.owlClampedAlert(...)` 的内部实现替换为监听 `isPresented` 后调用 `OwlSystemAlertPresenter` 弹出原生 `UIAlertController`（用户点取消或确认后自动将 `isPresented` 置回 `false`），这样全仓 43 处重命名与删除确认**一次性全部根治**，并且额外排查 `OwlExtras`、`OwlSymbolShelf`、`OwlVideoIntegration`、`CollectionToolTray` 中的 `.alert`/`.confirmationDialog`，确保从菜单点出时均延迟一拍待菜单收起后再呈现！

---

## Build 60 验收硬指标（缺一不可）

1. **锁定层不可选**：在图层面板锁定当前层后，当前选中自动跳到未锁定层；点已锁定层无法选中；画布上点选或套索（含独立图层页）100% 选不中锁定层上的任何笔迹或对象。
2. **橡皮擦丝滑常驻**：从工具栏点橡皮或双击 Apple Pencil 切橡皮，能连续多笔稳定擦除任意可见未锁定层的笔迹，**绝不无故跳回画笔**；在隐藏层为当前层时擦其他可见层同样正常。
3. **书写零消失、零粗细跳变**：从 `0.25pt` 极细到粗笔连续快速书写 50 笔（含纸外白板区），**0 笔透明消失**，且**笔尖划过时的实时粗细与抬笔后的落盘粗细 100% 一致，无任何肉眼跳变**（源码门禁校验 `PKCanvasView` 绝不使用 `color: .clear` 墨水）。
4. **点空白处即收起**：打开任意工具设置框、工具总表、图层、页面、符号、常用功能等未锁定（`!pinned`）面板后，轻点画布空白处或直接落笔写字，面板立即自动消失。
5. **弹窗零卡死**：在编辑器更多菜单、页面管理、图层、书架、侧栏文件夹中连续执行「重命名」「删除此页」「跳转页码」「删除图层」各 5 次，每次均为流畅的系统原生弹窗，点确认或取消后画布与工具栏 100% 正常响应，**零卡死、零冻屏**。
