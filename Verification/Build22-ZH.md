# OwlLuna · Build 22 阶段复核单

目标系统为 iPadOS 16.6。本轮接续本地 Build 21 的 f24d620，保留 OwlLuna 中文界面、配色和现有工具栏。交接源码来自 Selection 4d5d497，本地导入号 ba98607，开发分支 codex/ipad16-review。未验证远端仓库与构建环境，本文不代表已推送、已编译或可安装。

## 书写和笔集合

1. 用笔集合里的红笔书写，切换预览颜色但暂不落笔，再到另一组点加号，应保存最后真正写过的红笔。集合去重会比较精确宽度和透明度。重新打开时按笔的标识恢复集合笔。
2. 双击 Apple Pencil，擦一笔抬起应回到此前选中的笔。使用临时橡皮时再点一次工具栏橡皮会改为普通橡皮。普通橡皮默认持续擦除，开启「抬笔回到上支笔」时按该偏好返回。整笔和局部擦除均提供此项与「仅擦当前层」。
3. 在仅用 Pencil 书写的模式下用手指滚动，检查速度橡皮不会抢走滚动。无压感的笔可按速度调节大小。最小和最大直径会保持有效次序。压力橡皮会在计算擦除之前排除受保护笔迹。
4. 长按笔集合入口，管理面板上面一行可横向滚动。尝试拖动换序、重命名、删除和撤销。撤销删除其他组时保持当前组，最后一组替换成的空默认组如已添加笔则会保留。拖动期间集合发生变更时取消过期拖动。
5. 仍需用真实 iPad 核对高速擦除、取消手势、连续开关 100 次和从集合笔返回。YouTube 的前一轮播放器改动仍需联网播放测试。菜单闪退需复现记录，两份原始 ZoomNotes 笔记仍待核对。

## 验证与交付

- Swift 语法解析覆盖 350 个文件。便携检查见 Build22-portable.log。集合测试在 Linux 上提取实际存储逻辑，省略 Combine 观察机制，用简化画笔值测试。不能据此判断实机触摸和书写表现。
- 模拟器脚本配置了 11 个必过用例。缺少 xcrun 时明确跳过。未执行 Xcode 编译、模拟器和真机验收。
- 构建脚本继续使用现有应用标识，主程序和小组件版本均为 22。Codemagic 手动流程可输出按版本、提交号命名的未签名 IPA 和 SHA-256 记录。合成测试仅检查版本、平台与提交不一致时能否拒收。没有生成实际 IPA。
- 推送时先检查 BEIMUX/owlluna-ipados16 的私有状态、远端增量与工作流，使用独立分支，不强制覆盖。保留私有，不开通付费。历史 GitHub 分支 build19-zoomnotes-fix 推送可触发自动构建。
- 本地完整源码和补丁任选一种。补丁须与基线相符，应用前在副本运行 git apply --check。安装未来签名版前先整库备份，在独立位置保留可读副本并试恢复，不要卸载原应用。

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
| C04 | 22 | 笔集合、上一组和管理 | 部分支持 | 笔集合存储测试覆盖重新排序、精确数值、重开、重复标识迁移和撤销。真机切笔待验 | [`OwlExtras`](../OwlLuna/Editor/OwlExtras.swift) |
| C05 | 23 | 集合浮窗与管理并存 | 部分支持 | 管理面板固定一行笔，拖动会核对修订号。待验窄屏点按、侧滑与拖动 | [`CollectionToolTray`](../OwlLuna/Editor/CollectionToolTray.swift) |
| C06 | 24 | 压感橡皮与即时擦除 | 部分支持 | 压感与速度曲线、手指输入分流及图层规则通过模型测试。实际擦除和抬笔返回待验 | [`PressureEraser`](../OwlLuna/Canvas/PressureEraser.swift) |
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
| J10 | 71 | 跨功能样本与验收记录 | 部分支持 | 模拟器脚本增加两项橡皮用例，共 11 项。当前环境缺 xcrun，未执行 | [`OwlJEngineeringTests`](../Verification/OwlJEngineeringTests.swift) |
| J11 | 72 | 首轮联调与长时间回归 | 受限 | 增加菜单反复开关和工具点击，无模拟器跳过 | [`OwlEditorTouchSmokeTests`](../OwlLunaUITests/OwlEditorTouchSmokeTests.swift) |
| J12 | 73 | 待验证差异与收口清单 | 受限 | 增加提交、构建号和产物核对。待确认仓库权限、免费额度与真机安装 | [`Run-EditorSmoke`](../Verification/Run-EditorSmoke.py) |
