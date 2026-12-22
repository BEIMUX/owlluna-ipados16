# OwlLuna · Build 20 源码复核单

目标设备为 iPadOS 16.6。保留原中文界面、浮窗风格及应用标识。主程序和小组件的构建号已设为 20。尚无 Xcode 编译、签名、安装或真机验收结果。以下状态只针对本次候选源码。

## 最先复核的操作

1. **编辑菜单**　用一份副本，从「更多」进入编辑菜单，滑至底部，关闭再开，切换笔和橡皮。再从快捷入口、长按入口分别试空选、图片、笔迹和混选。已拆分菜单构建，调整选区读取。真机闪退原因尚未确认，若复现请保留系统分析日志及复现步骤。
2. **课程视频**　分别打开一个允许嵌入的单集、带播放列表的链接和受限课程。首次打开应以链接中的视频为准，明确切集时才按列表序号加载。记录、截图、拖动、复制、重开、点击标签，核对实际视频和时间。截图左上保留可点击时间卡。播放器身份错误 153 使用带来源信息的官方嵌入重试。作者限制 101/150 转到原站，保留定位入口。登录、网络、版权限制及网页播放器的截图和字幕权限仍由平台决定。
3. **日常编辑**　全选和反选后尝试混选移动、微移、移层、删除、撤销。锁定项不应导致半组选区被删。点截图或时间卡的一侧剪切后，两者一起粘贴。纯笔迹可拷贝为图片。跨页混选、已有子页迁移以及对象专用操作仍有范围限制。
4. **书写和纸张**　同一处轻点、按住加压、快写、抬笔，放大并重开对比。原地加压的实时与保存采样已统一。临时橡皮与常驻橡皮、八种笔尖仍需用 Apple Pencil 比较。模板页切换方向仅交换宽高，主动改纸张尺寸仍会等比缩放。画布双击回正只看纸面，「适合全部内容」包含当前页可读取的纸外笔迹和对象。
5. **旧笔记与文档**　在文档库用副本测试批量导入。取消当前文件时，后续文件继续处理，已经完成的笔记保留。核对缺页、重复记录、页序、可编辑笔迹、音视频和跳转，再关掉重开。两份原始 ZoomNotes 笔记未随这次附件提供，不能确认无损迁移。旧 DOC、PPT、XLS 仍依赖系统预览，Office 复杂版式、动画、公式不保证保真。

## 验证边界

- 在 Linux 使用 Swift 6.2.3 解析应用、共享代码、小组件及测试目录中的 347 份 Swift 文件。语法通过，未对 UIKit、PencilKit 或 WebKit 进行 Apple SDK 类型检查。
- `bash Verification/Verify-Portable.sh` 通过。涵盖手写采样、视频模型、页面选择、图层、笔参数、视野、停靠、表格、文字图片几何、工程层测试、脚本播放器与文档模型。脚本以临时副本使用 Foundation 几何类型并排除表格的应用适配层。27 个工具检查是源码路由检查。YouTube 官方接口回调为模拟。
- 在隔离测试中使用简化依赖运行了截图配对、取消队列、取消密码等待和临时文件清理。另在项目副本中运行工程组 Python 快速测试及故障模型，沿用已有样本及基准文件。修复辅助撤销栈超过 100 步时的死循环，主编辑器另用 DocumentUndoManager。
- Chromium 以 `OWL_INLINE_FIXTURE=1 python3 Verification/Verify-HTMLExport.py` 跑通内联 HTML、H.264/AAC 播放、跳转、时间定位及释放。环境阻止直接打开本地文件，在线媒体使用模拟响应。没有真实网页课程的播放证据。
- `Verification/Run-EditorSmoke.py` 因环境无 xcrun 跳过。现要求两个用例都明确通过，才能记为通过。模拟器用例会重置隔离测试目录。未跑完整 iOS XCTest、真实 PDF 导出回读、设备长时回归和备份恢复。

## 交付与回退

基线是用户上传的 Selection 源码快照，交接号 4d5d497。本地导入提交 ba98607，分支 codex/ipad16-review。当前未确认 GitHub 最新版本或私有状态，未推送、未开启付费服务、未触发远程构建。

完整源码包可独立使用。增量补丁仅适用于同一份 Selection 项目根目录，先用 `git apply --check` 核对，已用完整包时不要再套补丁。旧代码和用户原笔记分别保留。安装未来签名版本前先用应用备份功能导出整库，在独立位置留存并确认备份可读。不要卸载原应用。先用副本做恢复测试，未确认格式兼容前不要让旧版写入新数据。

项目根目录的 codemagic.yaml 是手动构建配置草案，无发布或签名步骤。使用前核对私有项目权限、免费额度、Xcode 与签名条件。Build-Legacy.sh 仅从历史压缩包补齐缺少的 PNG 和字体，编译当前项目并检查 16.6、ARM64、应用标识及版本号。原 GitHub 工作流仍可能在推送旧分支时自动运行。历史 ZIP、旧说明和 Build 19 的构建记录均不能用于证明本版已生成 IPA。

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
| D01 | 27 | 套索、矩选与拖扫 | 部分支持 | 全选与反选覆盖笔迹和页面对象，待试拖扫与减选 | [`PageStack`](../OwlLuna/Canvas/PageStack.swift) |
| D02 | 28 | 选区几何与拖动手柄 | 部分支持 | 旋转时校正视频标签，跨页操作仍有限制 | [`LassoObjects`](../OwlLuna/Canvas/LassoObjects.swift) |
| D03 | 29 | 长按菜单与剪贴板 | 部分支持 | 拷贝成图片、配对剪切与锁定保护，反复开关菜单待真机 | [`OwlEditMenu`](../OwlLuna/Editor/OwlEditMenu.swift) |
| D04 | 30 | 属性、排序、拆解与对齐 | 待验证 | 核验多选对齐、拆解和不可用项提示 | [`OwlObjectOps`](../OwlLuna/Editor/OwlObjectOps.swift) |
| D05 | 31 | 文字框与唯一的完成键 | 部分支持 | 文本定位及八个缩放锚点测试通过，完成键待验 | [`TextPlacement`](../OwlLuna/Editor/TextPlacement.swift) |
| D06 | 32 | 排版、绕排和文字浮窗 | 部分支持 | 键盘避让几何测试通过，绕排和吸附待验 | [`TypeStrip`](../OwlLuna/Editor/TypeStrip.swift) |
| D07 | 33 | 公式输入与结构导航 | 待验证 | 复杂分式和上下标结构导航后重开 | [`OwlFormulaEditor`](../OwlLuna/Editor/OwlFormulaEditor.swift) |
| E01 | 34 | 直线、箭头与连接关系 | 部分支持 | 迁移时重新核对连接关系，待试复制和撤销 | [`OwlShapeSession`](../OwlLuna/Editor/OwlShapeSession.swift) |
| E02 | 35 | 形状、填充与布尔运算 | 待验证 | 对重叠形状做交集与差集，重开检查填充 | [`OwlShapeE`](../OwlLuna/Editor/OwlShapeE.swift) |
| E03 | 36 | 表格、数字与三类图表 | 部分支持 | 表格几何与数字逻辑通过，图表联动待验 | [`OwlTableE`](../OwlLuna/Models/OwlTableE.swift) |
| E04 | 37 | 符号库、剪辑与重复使用 | 待验证 | 核对保存剪辑及跨笔记资源失效提示 | [`OwlClipboardLibrary`](../OwlLuna/Editor/OwlClipboardLibrary.swift) |
| E05 | 38 | 图层、页独立层与母版 | 部分支持 | 选区移层先检查两端权限，页独立层和母版待验 | [`OwlLayerLogic`](../OwlLuna/Editor/OwlLayerLogic.swift) |
| E06 | 39 | 嵌套子文档和返回栈 | 部分支持 | 新子页迁移合并撤销，已有子页须在页面栏调整 | [`OwlTableSubpage`](../OwlLuna/Models/OwlTableSubpage.swift) |
| E07 | 40 | 链接、日期与穿透窗口 | 待验证 | 跳页、日期和穿透窗口逐项返回原视野 | [`LinkSheet`](../OwlLuna/Editor/LinkSheet.swift) |
| E08 | 41 | 目录、页网格与关系网络 | 待验证 | 重排后核对目录、网格及关联目标 | [`NotebookOutline`](../OwlLuna/Editor/NotebookOutline.swift) |
| F01 | 42 | 插入照片、视频和扫描件 | 部分支持 | 插图几何通过，拍照、扫描和视频权限待验 | [`PhotoRun`](../OwlLuna/Editor/PhotoRun.swift) |
| F02 | 43 | 页面抓图与连续裁切 | 待验证 | 连续抓图检查落点与截取范围 | [`OwlVideoGrab`](../OwlLuna/Editor/OwlVideoGrab.swift) |
| F03 | 44 | 透明、蒙版、透视与压缩 | 待验证 | 逐项恢复蒙版、透视与压缩结果 | [`OwlVideoImageEdit`](../OwlLuna/Editor/OwlVideoImageEdit.swift) |
| F04 | 45 | 录音栏、声音列表与回听 | 待验证 | 录音中断、回听、缺文件及多资源错配 | [`NotebookRecorder`](../OwlLuna/Editor/NotebookRecorder.swift) |
| F05 | 46 | 画布内视频与浮动播放 | 部分支持 | 浮窗手势规则通过，需验证全屏返回和音频互斥 | [`OwlVideoPlayer`](../OwlLuna/Editor/OwlVideoPlayer.swift) |
| F06 | 47 | 一键记录、截图和点笔记跳播 | 部分支持 | 视频身份、截图配对和定位已改，待重开跳播 | [`OwlVideoIntegration`](../OwlLuna/Editor/OwlVideoIntegration.swift) |
| F07 | 48 | 本地取帧、字幕与定位精度 | 部分支持 | 时间换算测试通过，取帧误差和字幕同步待验 | [`OwlVideoCaptions`](../OwlLuna/Editor/OwlVideoCaptions.swift) |
| F08 | 49 | B 站分集、起播与降级 | 部分支持 | 脚本模拟通过，真实分集、字幕权限和原站回退待验 | [`OwlBilibiliAPI`](../OwlLuna/Editor/OwlBilibiliAPI.swift) |
| F09 | 50 | YouTube 与普通网页课程 | 受限 | 官方接口模拟通过，真实联网与作者授权受限 | [`OwlYouTubeEmbed`](../OwlLuna/Editor/OwlYouTubeEmbed.swift) |
| G01 | 51 | 搜索、标签、手写与 OCR | 待验证 | 手写和照片识别后跨页搜索，检查中文 | [`HandwritingIndexer`](../OwlLuna/Services/HandwritingIndexer.swift) |
| G02 | 52 | PDF 选字、批注与插入空隙 | 待验证 | 复制选字、批注和空隙后的页面坐标 | [`PDFText`](../OwlLuna/Canvas/PDFText.swift) |
| G03 | 53 | 数字手账与 PDF 日期映射 | 待验证 | 导入日期页并逐日核对原 PDF 页码 | [`OwlABPages`](../OwlLuna/Editor/OwlABPages.swift) |
| G04 | 54 | 事件、提醒与双向返回 | 待验证 | 拒绝授权、创建和双向返回各验一次 | [`OwlEvents`](../OwlLuna/Services/OwlEvents.swift) |
| G05 | 55 | 书签、视野和演示时间轴 | 部分支持 | 视野历史测试通过，演示时间轴待验 | [`OwlBookmarkPlayback`](../OwlLuna/Editor/OwlBookmarkPlayback.swift) |
| G06 | 56 | 外接屏、遮挡和影片通道 | 待验证 | 外接屏幕、断开和遮挡实测 | [`ExternalDisplay`](../OwlLuna/Editor/ExternalDisplay.swift) |
| H01 | 57 | 分享面板、格式与范围 | 待验证 | 选择部分页面和包含纸外内容，核对隐私提示 | [`ExportChoices`](../OwlLuna/Services/ExportChoices.swift) |
| H02 | 58 | 外部 PDF 仍可点击跳页 | 待验证 | 用独立阅读器检查导出后的页间目标 | [`ExportLinks`](../OwlLuna/Services/ExportLinks.swift) |
| H03 | 59 | 单个 HTML 文件的离线能力 | 部分支持 | 离线浏览器实播通过，设备文件打开与在线媒体待验 | [`NotebookHTML`](../OwlLuna/Services/NotebookHTML.swift) |
| H04 | 60 | 同步、冲突与共享副本 | 待验证 | 两台设备离线并改后比对冲突副本 | [`LibrarySync`](../OwlLuna/Services/LibrarySync.swift) |
| H05 | 61 | 自动备份与恢复演练 | 待验证 | 从备份恢复到隔离目录并核对笔迹和媒体 | [`LibraryBackup`](../OwlLuna/Services/LibraryBackup.swift) |
| J01 | 62 | 开发范围和交付顺序 | 部分支持 | 已按原编号列出 67 项，仍需真机验收 | [`OwlCommandRouter`](../OwlLuna/Services/OwlCommandRouter.swift) |
| J02 | 63 | 视觉变量与响应式布局 | 部分支持 | 窗口边缘测试通过，配色字号和响应式布局待验 | [`OwlTrayPlacement`](../OwlLuna/Editor/OwlTrayPlacement.swift) |
| J03 | 64 | 触摸分发与手势冲突表 | 部分支持 | 手势仲裁模型通过，实际触摸分发待验 | [`OwlGestureArbiter`](../OwlLuna/Services/OwlGestureArbiter.swift) |
| J04 | 65 | 交互状态与撤销边界 | 部分支持 | 修复无回调死循环，主文档撤销仍需真机验证 | [`OwlUndoPolicy`](../OwlLuna/Services/OwlUndoPolicy.swift) |
| J05 | 66 | 工程分层与接口边界 | 部分支持 | 修订及过期保存测试通过，完整存储流程待验 | [`OwlDocumentStore`](../OwlLuna/Services/OwlDocumentStore.swift) |
| J06 | 67 | 对象模型与关系约束 | 部分支持 | 旧截图配对及歧义样本通过，复杂关系待验 | [`OwlModelSchema`](../OwlLuna/Services/OwlModelSchema.swift) |
| J07 | 68 | 几何、渲染与性能预算 | 部分支持 | 缓存和延迟统计逻辑通过，没有真机帧率结论 | [`OwlPerformance`](../OwlLuna/Services/OwlPerformance.swift) |
| J08 | 69 | 保存、迁移与故障注入 | 部分支持 | 故障模型通过，实际断电、磁盘满与恢复待验 | [`OwlOperationLog`](../OwlLuna/Services/OwlOperationLog.swift) |
| J09 | 70 | 媒体能力判定与失败文案 | 部分支持 | 媒体能力规则通过，登录和嵌入限制需联网验证 | [`OwlMediaAdapter`](../OwlLuna/Services/OwlMediaAdapter.swift) |
| J10 | 71 | 跨功能样本与验收记录 | 部分支持 | 已跑便携测试，缺真实源笔记 | [`OwlJEngineeringTests`](../Verification/OwlJEngineeringTests.swift) |
| J11 | 72 | 首轮联调与长时间回归 | 受限 | 增加菜单反复开关和工具点击，无模拟器跳过 | [`OwlEditorTouchSmokeTests`](../OwlLunaUITests/OwlEditorTouchSmokeTests.swift) |
| J12 | 73 | 待验证差异与收口清单 | 受限 | 尚缺 Xcode 构建、签名、安装和用户复核 | [`Run-EditorSmoke`](../Verification/Run-EditorSmoke.py) |
