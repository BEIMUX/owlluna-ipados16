# OwlLuna · Build 21 源码复核单

## 本次改动与复核方式

目标为 iPadOS 16.6，沿用现有中文界面和浮窗。以下操作供未来签名版本在笔记副本上复核。此包是源码，不能直接安装。

1. **YouTube 课程**　打开一个允许嵌入的单集，再打开带播放列表的课程。首次以链接中的视频为准。手动选下一集时先等目标集准备好。切换瞬间如果视频标识和列表位置冲突，应暂缓自动取时。试着截图、记录、保存重开并点击时间卡，核对视频和秒数。遇到系统限制自动播放，直接点视频画面。遇到错误 153 尝试带来源信息的官方播放器，直接播放模式需手工记时。遇到 101 或 150 尝试原站。网络、账号、作者限制及网页字幕和截图权限仍由平台决定。
2. **选区尺寸**　同一页圈住笔迹、图片与文字，在编辑菜单改宽高，锁定比例时按最后编辑的一项缩放。试旋转、水平和垂直翻转、撤销，再按「手写」筛选。文字保持可读。跨页混选变形仍有限制。反复开关编辑菜单并滚动到底，先前闪退需真机重现与日志。
3. **复制与移层**　复制笔迹和带时间卡的截图，单独移动副本到另一层，隐藏副本层再重开。原笔迹的图层应保持不变。复制整层时检查组合、连接线和截图配对，时间卡应仍指向同一课程。
4. **清空与撤销**　挑一页有锁定项、隐藏层、母版、PDF 链接和普通对象的副本。清空只应清除可编辑部分，一次撤销恢复笔迹和对象。合并仅移动可编辑内容到可见、未锁定的普通层，保留原图层定义。页面墨迹加载中会提示稍后重试。
5. **图片和导出**　调低图片透明度后调回 100%，翻转两次，重开并对照导出 PDF 与 SVG。新调整保留原图片。旧版已写入像素的透明效果无法自动逆转。

## 验证范围

- Swift 6.2.3 在 Linux 解析 349 个 Swift 文件。通过便携逻辑、模拟网页播放器、文档转换模型和源码检查，详见同目录 Build21-portable.log。源码检查包括 27 个工具命令的入口。未进行 iOS SDK 类型检查。
- 原生测试脚本要求 2 项触控、4 项选区和 3 项导入测试都明确通过。此环境缺少 xcrun，已跳过。未运行 Xcode 构建、模拟器、真机、真实 YouTube、导出回读和备份恢复。上版结果见 Build20-ZH.md。
- 规格书 55 项功能及 12 项工程要求逐项追踪，状态是累计进度。两份原始 ZoomNotes 笔记及闪退报告未随源码提供，无法确认真实课程导入和长时稳定性。

## 版本与备份

从用户上传的 Selection 交接版本 4d5d497 导入本地 ba98607，接续 Build 20 的 f7ab6e4，分支 codex/ipad16-review。未确认 GitHub 最新状态或私有性，未推送、未启动远程构建或付费服务。应用和小组件的构建号均为 21。

完整源码与补丁任选其一。Selection 补丁包含两轮改动，Build20 补丁仅用于上版源码。请在副本上先用 git apply --check 核对，不要叠加两个补丁。Build-Legacy.sh 从历史压缩包补齐图片和字体，需 macOS 和 Xcode，生成物还要签名。现无 IPA。安装前请保留原应用，整库备份到独立位置，确认可读并用副本试恢复。旧版可能忽略新增的图片显示属性。

## 对照规格书的 67 项

“部分支持”表示有具体代码改动或局部测试。“待验证”表示列出了对应源码和复核操作，功能完整性未确认。“受限”表示还需要设备、外部服务或授权。每项均需在真实设备上走完操作、保存与重开。

| 编号 | PDF 页 | 范围 | 状态 | 本轮证据或待验操作 | 代码入口 |
|---|---|---|---|---|---|
| A01 | 7 | 编辑器的五个区域 | 待验证 | 检查五区开关及恢复时画布可用范围 | [`EditorView`](../OwlLuna/Editor/EditorView.swift) |
| A02 | 8 | 横屏主界面与显隐 | 待验证 | 横屏切换标签后保留显隐状态 | [`OwlABWorkspace`](../OwlLuna/Editor/OwlABWorkspace.swift) |
| A03 | 9 | 单排、双排与停靠 | 部分支持 | 停靠坐标测试通过，待拖离和换行实测 | [`OwlTrayPlacement`](../OwlLuna/Editor/OwlTrayPlacement.swift) |
| A04 | 10 | 设置面板与自定义工具格 | 部分支持 | 27 个命令映射静态检查通过，待逐项执行和重启 | [`ShortcutOptions`](../OwlLuna/Editor/ShortcutOptions.swift) |
| A05 | 11 | 工作区与设置优先级 | 待验证 | 切换工作区，检查旧设置是否被覆盖 | [`OwlWorkspaces`](../OwlLuna/Settings/OwlWorkspaces.swift) |
| A06 | 12 | 窄屏、键盘与浮窗避让 | 待验证 | 分屏和软键盘下拖动面板，检查遮挡 | [`PanelPresenter`](../OwlLuna/Design/PanelPresenter.swift) |
| B01 | 13 | 文档库、文件夹与批量操作 | 部分支持 | 导入单文件取消和队列续传已做隔离测试，批量整理待验 | [`ShelfView`](../OwlLuna/Library/ShelfView.swift) |
| B02 | 14 | 空白本、纸张与模板 | 部分支持 | 模板页换方向保留原坐标，自备纸张保持比例 | [`PaperDrawer`](../OwlLuna/Editor/PaperDrawer.swift) |
| B03 | 15 | 导入 PDF 的七处分流 | 部分支持 | 新建笔记支持中途取消，插入现有笔记等分流待验 | [`LibraryStore`](../OwlLuna/Library/LibraryStore.swift) |
| B04 | 16 | 文档属性、只读与定位 | 待验证 | 只读状态下检查导入、写擦与页面修改 | [`NotebookDocument`](../OwlLuna/Editor/NotebookDocument.swift) |
| B05 | 17 | 页面栏、缩略图与大纲 | 部分支持 | 页面范围与反选测试通过，缩略图与大纲待验 | [`PageSelection`](../OwlLuna/Editor/PageSelection.swift) |
| B06 | 18 | 纸外书写、连续阅读和分窗 | 部分支持 | 新增适合全部内容，待验超大越界内容及分窗 | [`PageStack`](../OwlLuna/Canvas/PageStack.swift) |
| C01 | 19 | 八种笔尖与原有手感 | 部分支持 | 原地加压和轨迹插值通过，八种笔尖待真机比较 | [`FineInkSample`](../OwlLuna/Canvas/FineInkSample.swift) |
| C02 | 20 | 精确线宽、不透明度与连点 | 部分支持 | 数值解析测试通过，待验证零宽、透明度和连点 | [`OwlPenPreferences`](../OwlLuna/Editor/OwlPenPreferences.swift) |
| C03 | 21 | 调色、吸管与色板 | 部分支持 | 色彩计算通过，吸管需与真实画面比对 | [`OwlEyedropper`](../OwlLuna/Editor/OwlEyedropper.swift) |
| C04 | 22 | 笔集合、上一组和管理 | 待验证 | 新建、增删、拖动、切组后退出重进 | [`OwlCollectionStrips`](../OwlLuna/Editor/OwlCollectionStrips.swift) |
| C05 | 23 | 集合浮窗与管理并存 | 待验证 | 浮窗保持时打开管理，验证层级和触摸 | [`CollectionToolTray`](../OwlLuna/Editor/CollectionToolTray.swift) |
| C06 | 24 | 压感橡皮与即时擦除 | 待验证 | 轻重压擦除，双击临时橡皮和手动橡皮分别验证 | [`PressureEraser`](../OwlLuna/Canvas/PressureEraser.swift) |
| C07 | 25 | 放大书写窗与换行 | 待验证 | 缩放写满一行，换行后检查落点 | [`ZoomWindow`](../OwlLuna/Canvas/ZoomWindow.swift) |
| C08 | 26 | 尺规、识形与笔手势 | 待验证 | 直尺吸附、识形及笔手势冲突 | [`OwlRulerTools`](../OwlLuna/Editor/OwlRulerTools.swift) |
| D01 | 27 | 套索、矩选与拖扫 | 部分支持 | 全选与反选含笔迹和对象，按手写筛选。待试拖扫与减选 | [`PageStack`](../OwlLuna/Canvas/PageStack.swift) |
| D02 | 28 | 选区几何与拖动手柄 | 部分支持 | 同页混选可输入宽高、锁比例、旋转和镜像，跨页仍有限制 | [`PageStack`](../OwlLuna/Canvas/PageStack.swift) |
| D03 | 29 | 长按菜单与剪贴板 | 部分支持 | 副本笔迹分开记层，截图与标签配对。反复开关菜单待真机 | [`OwlEditMenu`](../OwlLuna/Editor/OwlEditMenu.swift) |
| D04 | 30 | 属性、排序、拆解与对齐 | 部分支持 | 图片透明度与翻转可调整。多选对齐、拆解待复核 | [`OwlObjectOps`](../OwlLuna/Editor/OwlObjectOps.swift) |
| D05 | 31 | 文字框与唯一的完成键 | 部分支持 | 文本定位及八个缩放锚点测试通过，完成键待验 | [`TextPlacement`](../OwlLuna/Editor/TextPlacement.swift) |
| D06 | 32 | 排版、绕排和文字浮窗 | 部分支持 | 键盘避让几何测试通过，绕排和吸附待验 | [`TypeStrip`](../OwlLuna/Editor/TypeStrip.swift) |
| D07 | 33 | 公式输入与结构导航 | 待验证 | 复杂分式和上下标结构导航后重开 | [`OwlFormulaEditor`](../OwlLuna/Editor/OwlFormulaEditor.swift) |
| E01 | 34 | 直线、箭头与连接关系 | 部分支持 | 迁移时重新核对连接关系，待试复制和撤销 | [`OwlShapeSession`](../OwlLuna/Editor/OwlShapeSession.swift) |
| E02 | 35 | 形状、填充与布尔运算 | 待验证 | 对重叠形状做交集与差集，重开检查填充 | [`OwlShapeE`](../OwlLuna/Editor/OwlShapeE.swift) |
| E03 | 36 | 表格、数字与三类图表 | 部分支持 | 表格几何与数字逻辑通过，图表联动待验 | [`OwlTableE`](../OwlLuna/Models/OwlTableE.swift) |
| E04 | 37 | 符号库、剪辑与重复使用 | 待验证 | 核对保存剪辑及跨笔记资源失效提示 | [`OwlClipboardLibrary`](../OwlLuna/Editor/OwlClipboardLibrary.swift) |
| E05 | 38 | 图层、页独立层与母版 | 部分支持 | 复制层重建对象关联，清页保留受保护内容。独立层和母版待验 | [`OwlLayerLogic`](../OwlLuna/Editor/OwlLayerLogic.swift) |
| E06 | 39 | 嵌套子文档和返回栈 | 部分支持 | 新子页迁移合并撤销，已有子页须在页面栏调整 | [`OwlTableSubpage`](../OwlLuna/Models/OwlTableSubpage.swift) |
| E07 | 40 | 链接、日期与穿透窗口 | 待验证 | 跳页、日期和穿透窗口逐项返回原视野 | [`LinkSheet`](../OwlLuna/Editor/LinkSheet.swift) |
| E08 | 41 | 目录、页网格与关系网络 | 待验证 | 重排后核对目录、网格及关联目标 | [`NotebookOutline`](../OwlLuna/Editor/NotebookOutline.swift) |
| F01 | 42 | 插入照片、视频和扫描件 | 部分支持 | 插图几何通过，拍照、扫描和视频权限待验 | [`PhotoRun`](../OwlLuna/Editor/PhotoRun.swift) |
| F02 | 43 | 页面抓图与连续裁切 | 待验证 | 连续抓图检查落点与截取范围 | [`OwlVideoGrab`](../OwlLuna/Editor/OwlVideoGrab.swift) |
| F03 | 44 | 透明、蒙版、透视与压缩 | 部分支持 | 新调整可恢复透明度。旧图已损失的像素无法恢复。透视、压缩待验 | [`OwlVideoImageEdit`](../OwlLuna/Editor/OwlVideoImageEdit.swift) |
| F04 | 45 | 录音栏、声音列表与回听 | 待验证 | 录音中断、回听、缺文件及多资源错配 | [`NotebookRecorder`](../OwlLuna/Editor/NotebookRecorder.swift) |
| F05 | 46 | 画布内视频与浮动播放 | 部分支持 | 浮窗手势规则通过，需验证全屏返回和音频互斥 | [`OwlVideoPlayer`](../OwlLuna/Editor/OwlVideoPlayer.swift) |
| F06 | 47 | 一键记录、截图和点笔记跳播 | 部分支持 | 切集校对视频标识与时间。待试截图、重开与点击时间卡 | [`OwlVideoIntegration`](../OwlLuna/Editor/OwlVideoIntegration.swift) |
| F07 | 48 | 本地取帧、字幕与定位精度 | 部分支持 | 时间换算测试通过，取帧误差和字幕同步待验 | [`OwlVideoCaptions`](../OwlLuna/Editor/OwlVideoCaptions.swift) |
| F08 | 49 | B 站分集、起播与降级 | 部分支持 | 脚本模拟通过，真实分集、字幕权限和原站回退待验 | [`OwlBilibiliAPI`](../OwlLuna/Editor/OwlBilibiliAPI.swift) |
| F09 | 50 | YouTube 与普通网页课程 | 受限 | 模拟切集、手势限制、接口异常通过。联网实播与平台授权待验 | [`OwlYouTubeEmbed`](../OwlLuna/Editor/OwlYouTubeEmbed.swift) |
| G01 | 51 | 搜索、标签、手写与 OCR | 待验证 | 手写和照片识别后跨页搜索，检查中文 | [`HandwritingIndexer`](../OwlLuna/Services/HandwritingIndexer.swift) |
| G02 | 52 | PDF 选字、批注与插入空隙 | 待验证 | 复制选字、批注和空隙后的页面坐标 | [`PDFText`](../OwlLuna/Canvas/PDFText.swift) |
| G03 | 53 | 数字手账与 PDF 日期映射 | 待验证 | 导入日期页并逐日核对原 PDF 页码 | [`OwlABPages`](../OwlLuna/Editor/OwlABPages.swift) |
| G04 | 54 | 事件、提醒与双向返回 | 待验证 | 拒绝授权、创建和双向返回各验一次 | [`OwlEvents`](../OwlLuna/Services/OwlEvents.swift) |
| G05 | 55 | 书签、视野和演示时间轴 | 部分支持 | 视野历史测试通过，演示时间轴待验 | [`OwlBookmarkPlayback`](../OwlLuna/Editor/OwlBookmarkPlayback.swift) |
| G06 | 56 | 外接屏、遮挡和影片通道 | 待验证 | 外接屏幕、断开和遮挡实测 | [`ExternalDisplay`](../OwlLuna/Editor/ExternalDisplay.swift) |
| H01 | 57 | 分享面板、格式与范围 | 部分支持 | 调整导出绘制的图层透明度与镜像。待核对实际 PDF 和 SVG | [`ExportChoices`](../OwlLuna/Services/ExportChoices.swift) |
| H02 | 58 | 外部 PDF 仍可点击跳页 | 待验证 | 用独立阅读器检查导出后的页间目标 | [`ExportLinks`](../OwlLuna/Services/ExportLinks.swift) |
| H03 | 59 | 单个 HTML 文件的离线能力 | 部分支持 | 离线浏览器实播通过，设备文件打开与在线媒体待验 | [`NotebookHTML`](../OwlLuna/Services/NotebookHTML.swift) |
| H04 | 60 | 同步、冲突与共享副本 | 待验证 | 两台设备离线并改后比对冲突副本 | [`LibrarySync`](../OwlLuna/Services/LibrarySync.swift) |
| H05 | 61 | 自动备份与恢复演练 | 待验证 | 从备份恢复到隔离目录并核对笔迹和媒体 | [`LibraryBackup`](../OwlLuna/Services/LibraryBackup.swift) |
| J01 | 62 | 开发范围和交付顺序 | 部分支持 | 已按原编号列出 67 项，仍需真机验收 | [`OwlCommandRouter`](../OwlLuna/Services/OwlCommandRouter.swift) |
| J02 | 63 | 视觉变量与响应式布局 | 部分支持 | 窗口边缘测试通过，配色字号和响应式布局待验 | [`OwlTrayPlacement`](../OwlLuna/Editor/OwlTrayPlacement.swift) |
| J03 | 64 | 触摸分发与手势冲突表 | 部分支持 | 手势仲裁模型通过，实际触摸分发待验 | [`OwlGestureArbiter`](../OwlLuna/Services/OwlGestureArbiter.swift) |
| J04 | 65 | 交互状态与撤销边界 | 部分支持 | 清页合并撤销，选区撤销同步恢复墨迹图层。待真机反复撤销 | [`OwlUndoPolicy`](../OwlLuna/Services/OwlUndoPolicy.swift) |
| J05 | 66 | 工程分层与接口边界 | 部分支持 | 修订及过期保存测试通过，完整存储流程待验 | [`OwlDocumentStore`](../OwlLuna/Services/OwlDocumentStore.swift) |
| J06 | 67 | 对象模型与关系约束 | 部分支持 | 复制图层时重建截图、组合与连线关联。复杂关系待验 | [`OwlModelSchema`](../OwlLuna/Services/OwlModelSchema.swift) |
| J07 | 68 | 几何、渲染与性能预算 | 部分支持 | 缓存和延迟统计逻辑通过，没有真机帧率结论 | [`OwlPerformance`](../OwlLuna/Services/OwlPerformance.swift) |
| J08 | 69 | 保存、迁移与故障注入 | 部分支持 | 故障模型通过，实际断电、磁盘满与恢复待验 | [`OwlOperationLog`](../OwlLuna/Services/OwlOperationLog.swift) |
| J09 | 70 | 媒体能力判定与失败文案 | 部分支持 | 媒体能力规则通过，登录和嵌入限制需联网验证 | [`OwlMediaAdapter`](../OwlLuna/Services/OwlMediaAdapter.swift) |
| J10 | 71 | 跨功能样本与验收记录 | 部分支持 | 模拟器脚本列入选区、触控及导入取消用例。缺 Xcode，未运行 | [`OwlJEngineeringTests`](../Verification/OwlJEngineeringTests.swift) |
| J11 | 72 | 首轮联调与长时间回归 | 受限 | 增加菜单反复开关和工具点击，无模拟器跳过 | [`OwlEditorTouchSmokeTests`](../OwlLunaUITests/OwlEditorTouchSmokeTests.swift) |
| J12 | 73 | 待验证差异与收口清单 | 受限 | 尚缺 Xcode 构建、签名、安装和用户复核 | [`Run-EditorSmoke`](../Verification/Run-EditorSmoke.py) |
