# Build 56 · 笔记内文件导入验收卡

**状态**　[源码](https://github.com/BEIMUX/owlluna-ipados16/commit/4152691f27193f5adfb5a566dc269c8123827851)、[未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-56/OwlLuna-Build56-iPadOS16.6-4152691f2719-unsigned.ipa)、[Actions 52349704903](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52349704903)。设备已出包，模拟器超时，待真机验证。依据用户 Build 30 和 47 的 #13、#27，相关 #18、#28，及 [IMP-01、02、06、07](../Feedback.md)。参考 [录屏 02:53–03:07 图 07](https://github.com/BEIMUX/owlluna-ipados16/blob/29cc12984ec7d0d243c50bf0d4e4a6f57bc9e308/docs/zoomnotes-reference/assets/zoomnotes_refs/07_all_tools_grid_part2.jpg)、9.5.0 官方手册第 18、65–74 页与中文第 15 页图 1。

**起点**　Build 55 的编辑菜单模拟器用例通过，文件导入用例在进入笔记后超时，未证实系统选择器能弹出。图 07 中导入 PDF、导入图片和相册各有用途。现有 `.picture` 通向相册，文件需从更多或插入进入。需区分缺少入口、点击未响应、选择后未写入三类问题。

| 步骤 | 检查与改动 | 如何判定 |
|---|---|---|
| 1 真实入口 | 核对 `OwlABWorkspace` 的命令目录、`ToolPreset.ToolExtra`、`ToolsCard` 的过滤以及 `EditorView.use`。为工具总表和可配置工具栏分别接通「导入 PDF」「导入图片」，保留「相册」「更多 → 导入文件」「插入 → 文件」。 | 搜索和自定义均可找到。PDF 与文件图片进入对应类型的系统文件浏览器，相册进入照片选择器。按钮至少 44 pt，横竖屏和分屏可点。 |
| 2 弹窗交接 | 复用 `OwlPresenter`。检查发起窗口、前一弹窗退出、请求去重、目标页 ID 与文件类型、系统取消及失败复位。 | 每次只有一个选择器。必须见到系统文件浏览位置和取消操作。取消后从另一入口立即重开，接着连点，不串页、不重复插入。 |
| 3 内容落页 | 核对 `OwlPageFile.classify`、`EditorSession.insertPageFile`、`PDFImportRun`、`NotebookPackage`。用带页码的两页 PDF 和一张图片测试。 | 从 A、B 两页中的 A 发起，导入后顺序为 A、PDF 第 1 页、PDF 第 2 页、B。文件图片成为目标页可选对象。验证撤销、重做、批注、保存关闭、重新打开及导出后外部查看。 |
| 4 失败恢复 | 在读取期间切页、删除原页、改为只读或关闭。测试坏文件、加密 PDF、取消和重复选择。 | 切页仍认原页。原页失效时不向其他页写入。无空白页或孤立资源，原件完整，错误可理解，下一次可重试。 |
| 5 交付证据 | 扩展 `Verify-EditorImport.py` 的分流测试、真实笔记包插页重开测试和 `OwlEditorTouchSmokeTests` 的浏览器用例。 | 记录每个入口、机型与系统、期望和实际结果、失败位置。截图、系统选择器出现、文件落页和重开分别判定。未测项保留。 |

**布局依据**　复用 OwlLuna 现有工具总表与插入面板的标题、操作区、滚动内容和底栏，沿用 `primaryCloth`、`board`、`ink` 与 `Space`。普通宽度约 320–392 pt，窄窗随可用宽度收缩。系统文件浏览器由系统布局。保留首页和原有视频功能。

资料库导入、ZoomNotes 文件迁移、Office 格式、全部导出去向按 [接力安排](../Build55之后的接力安排.md) 分别追踪。不能用一次 PDF 插页通过替代这些结果。

## 本轮实测与断点

- 工具目录 29 项。固定到笔栏、工具总表、添加第一行和更多菜单均接同一个文件请求。系统窗口出现后停止超时计时，取消、过期回调与切换笔记会清理对应请求。未在八秒内挂窗时提示重试。
- Swift 6.2 Linux 已验文件分流、超时、重复点击、200 次取消重开状态测试，完整 Verify-Portable、J 工程组、3 项打包与 3 项审计脚本自测通过。这些检查不产生系统界面。
- 已增加 OwlFileImportTests，使用临时笔记包测试坏文件、失效页、PDF 和图片、撤销重做、磁盘回读及导出总页数。模拟器独立检查更多、添加、更多、总表 PDF、总表图片依次打开与取消。
- 真机保留自定义后直接点笔栏、横竖屏、分屏、iCloud、加密、只读与关闭、批注、导出外观、相册和视频复验。验证时使用副本。

**本次结果**　Xcode 26.3，iPad Pro 11 英寸（M4）模拟器。[CI 报告](https://github.com/BEIMUX/owlluna-ipados16/blob/11194c910b927d8471fd2bfb76817856ef7fa272/ci-report-52349704903.md)、[运行日志](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52349704903/job/161913912274)。设备包在 18:04 前后发布，整体作业最终超过 70 分钟上限被取消。模拟器 18:04:25 开始，18:46:46 进入界面测试，点击示例笔记后查找 `editor.more` 时达到 45 分钟总时限。未点击更多或导入，没有系统浏览器、取消重开、笔记包回读、菜单用例或截图通过证据。核心图 0/12。

**下一次集成**　交接分支的测试脚本已分开计时。模拟器只编一次，先回读，再测浏览器、截图和菜单。调度与截图脚本的 6 项测试在本地通过，新的执行顺序尚待 macOS 验证。暂不补编。
