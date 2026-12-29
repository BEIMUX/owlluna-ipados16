# Word 与视频笔记 · Build 57–59

## Build 59 笔记内文件选择器

[Build 59 源码 e48563b](https://github.com/BEIMUX/owlluna-ipados16/commit/e48563bea2c573e22042704ae9d6d09ca9ceaf62) · [Actions 52606245237](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52606245237)

**[Build 59 未签名 IPA（iPadOS 16.6 / ARM64）](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-59/OwlLuna-Build59-iPadOS16.6-e48563bea2c5-unsigned.ipa)** · [SHA-256](https://github.com/BEIMUX/owlluna-ipados16/blob/ipa-build-59/SHA256.txt)

已下载并校验 28,642,609 字节。主程序和小组件版本 59，最低系统 16.6，ARM64。等待模拟器检查。

保留串行调度与原页标识，由当前窗口直接弹出系统浏览器。选择、取消、向下轻扫关闭、笔记关闭与重新选择均按请求编号隔离。先测“更多 → 导入 Word”，再依次测通用文件、插入、通用文件重开和工具总表的 Word、PDF、图片。检验浏览位置、关闭按钮和取消后编辑器是否可点。图片只作诊断，不替代断言。

## Build 57 原始记录（勿用于迁移）

[四项反馈](../Feedback.md#build-57) · [源码 90bb3faad627](https://github.com/BEIMUX/owlluna-ipados16/commit/90bb3faad62767eec6f3d41c24efbdf009656b35) · [本次构建与模拟器检查](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52581686686)

[GitHub 下载未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-57/OwlLuna-Build57-iPadOS16.6-90bb3faad627-unsigned.ipa) · [校验文件](https://github.com/BEIMUX/owlluna-ipados16/blob/ipa-build-57/SHA256.txt)

设备包已核实。直链下载 28,640,764 字节，SHA-256 与发布文件一致。主程序和小组件均为 ARM64、最低系统 16.6、版本 57，包内离线排版文件与源码一致。

**不要用 Build 57 迁移笔记。** [模拟器报告](https://github.com/BEIMUX/owlluna-ipados16/blob/aa31e763fa378618e84993ead7d22d2460d1d3d1/ci-report-52581686686.md)与[原始日志](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52581686686/job/162699948564)显示，两页 PDF 插入数量不符，存储用例在 Word 步骤前中断。三项界面用例在查询“更多”时超时，未实际点击导入，图集 2/12。

## Build 58 纠正

[Build 58 源码 a496ccf](https://github.com/BEIMUX/owlluna-ipados16/commit/a496ccfc7049d4c03d04b9e9552f1f24cfc8cfd4) · [Actions 52596434691](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52596434691)

**[Build 58 未签名 IPA（iPadOS 16.6 / ARM64）](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-58/OwlLuna-Build58-iPadOS16.6-a496ccfc7049-unsigned.ipa)** · [SHA-256](https://github.com/BEIMUX/owlluna-ipados16/blob/ipa-build-58/SHA256.txt)

GitHub 直链已回读。28,640,806 字节，哈希、主程序和小组件的 58 版本、系统下限、架构及 Word 资源已核对。[Build 58 模拟器报告](https://github.com/BEIMUX/owlluna-ipados16/blob/cfc12529d621de10695d455c771f63150e50ac9c/ci-report-52596434691.md)显示，PDF 与图片落盘、Word 导入并复读原件及末段、截图时间标间距、标题目录与编辑菜单通过。已点“更多 → 导入 Word”，但 8 秒内未找到取消按钮，不能确认选择器是否打开。图集 4/12。

Core Graphics 页码从 1 起，原先从 0 取页，单页可能被判空，多页转换后因页数不符而取消。现在只在调用 Core Graphics 时加 1，笔记记录和 PDFKit 仍以 0 起算。既有笔记未改写。Word 筛选按设备已注册的类型和扩展名查找。PDF、Word、标题与截图各用独立测试笔记。

以下项目均保留真机验收。先备份，再用笔记副本核验，测试文件不上传公开仓库。

## W57-1　Word 迁移

- 书架用原有“导入 Word、PPT、Excel、Markdown…”新建笔记。已打开的笔记用“添加”或“更多”中的“导入 Word…”，也能从工具总表搜索 Word，或把它加入自定义笔栏。保留“导入文件…”。
- 用中文 DOCX，含图片、表格、内容控件、分页与末段。先取消重开，再插入第 1 页和第 2 页之间，检查页序、首尾正文、图片、批注、撤销重做、重开及导出原件。选 iCloud 和本机文件分别验。
- DOCX 优先离线图文重排，并非逐像素还原 Word。过大图片可能显示占位。复杂图文导致排版失败时，可读的正文改用本地分页，页脚标注限制。旧 DOC 支持常见的未加密 Word 97–2003 正文和部分网页导出文件，不展开宏和嵌入对象。图表或复杂格式请在“文档属性”中对照保留的原件。
- 检查密码、损坏和超过 64 MB 的文件，不能生成一页空白并报成功。原页被删除或变只读时检查无误插、无资源残留。
- 已在 Linux 运行合成 DOC 的两种存储、混合字符、循环链、加密拒绝及 DOCX 正文测试。离线 Chromium 对普通及控件包裹 DOCX 各排 6 页，保留表格、1 张图和 110 段测试文字。另用 LibreOffice 将测试讲义及中英混排短篇、长篇导出为 Word 97 DOC，产品读取器逐行比对 110、1、1500 段，内容和顺序一致。实际文件选择器、苹果排版及用户的迁移样本另验。

## W57-2　截图时间标

B 站切换自带和官方播放器，分别截横屏、竖屏、带字幕的图。新截图时间标左边与图对齐，顶边在图下沿外 2 个页面点，不遮挡。缩放、旋转、拖动、复制、重开及点标跳播均需验证。仅有时间点不算截图成功。旧笔记不在打开时批量改动。已测新标记水平、直角和斜向的几何与绑定逻辑。

## W57-3　播放历史

本机按视频与集数记录，支持可读播放时钟。只打开未播放不应变成已播。依次播放第二集、第一集，留第三集未播。中途暂停、换集、关浮窗、切后台和退出笔记分别重开，核对所属集与进度。视频列表显示上次播放，分集表显示未播放、已播时间或已看完。B 站从整条课程重开应回到最后播放的集，主动点某个时间标优先跳到标记时间。旧版未留记录的观看历史无法重建。已测新记录持久化、看完状态、不同来源隔离与删除。

## W57-4　小节标题与目录

点浮窗底栏的大小写文字图标。优先取当前分集名，缺少名称时回退到视频名和集号。按用户指定落点或可见区域放置可编辑粗体标题。对同一页的两集分别插入标题，验证撤销、重做、改名、移动及重开。“标题目录”可直接选中对应标题。生成页面目录时勾选文字标题，点目录行应定位该标题附近，目标消失时回退到该页。标题插入与时间点跳播分别验收。
