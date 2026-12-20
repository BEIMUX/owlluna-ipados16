# Build 19：PDF 链接与单文件 HTML 验收

保留 **笔记本 → 导出 → PDF**。新增 **本页／整个笔记本 → HTML**，页数可以在原导出对话框调整。普通页面只导出纸内内容，真正的白板沿用原来按实际内容裁边的规则。

## PDF

1. 准备三页：第 2 页有一枚链接跳到第 3 页、外部网页、YouTube 时间点、B站某一分 P 的时间点、录音标签。把一个在纸外的网页标签和几笔手写也放在第 2 页。
2. 只选第 2、3 页导出，在 Safari／预览／Acrobat 等独立阅读器打开。第一张里的页内链接要跳到 PDF 第二张，而不是原本的页码。正常网页可打开；视频的官网链接带对应分 P 和时间。
3. 只导出第 2 页，指向未导出页面的标签可以看见，但不能跳到错误页面。纸外标签和手写都不应出现在 PDF 中。
4. 本地视频、录音以及其他 OwlLuna 笔记不假装成 PDF 都能打开的网页。需要分享本地媒体请导出 HTML。
5. 外部检查器：`python Verification/Verify-ExportPDF.py sample.pdf --page-count 2 --goto 1:2 --uri 'https://www.youtube.com/watch?v=M7lc1UVf-VE&t=62s'`。将 URL 换成测试页实际记录的地址。脚本使用独立的 PDF 阅读库 PyMuPDF 校验链接类型、页序、位置和网址，不依赖 PDFKit。

## HTML

1. 同一本笔记加入一条录音和一段本地视频，打两个不同的时间点，另加入手写、文字、照片和页面跳转。导出整个笔记本，分享结果应只有一个 `.html`，不含压缩包或附属目录。
2. 另存文件，用完整浏览器打开（不是聊天／文件预览）。关网后检查页面、照片、内部页跳转、录音、本地 MP4 和时间点。两个时间点应在同一个播放器里定位到各自的时间；关闭播放器后要停止播放。部分浏览器要求首击后点一下播放器里的播放按钮。
3. 开网后检查 B站分 P 的时间点：先打开官方站外播放器，如需 AI 字幕、登录、或此视频不支持站外播放，选择下方「在原站打开并从记录时间播放」。站外播放器不能承诺拥有 B站原生 App 的全部功能。
4. YouTube 时间点从官网打开。官方要求嵌入方提供 HTTP Referer 或等效身份；本地 `file://` 没有可供声明的正常网站来源，所以不在本地 HTML 伪造来源或使用可能失败的嵌入。旧播放列表时间点如没有保存当时的视频 ID 且并非原始分集，会明确提示重新打点，而不是打开另一集的同一秒。
5. 只导出部分页面时，媒体清单只包括这些页面可见标签引用的项目。整本导出则包括媒体清单。单文件最多 240 MB；超限或某份本地媒体缺失/转换失败，会报错并清理半成品，而不是悄悄漏掉媒体。
6. 外部网址安全限制为无凭据的 HTTP(S)，文件中不访问 app 内部标记网址，不下载网站提供的视频。B站请求只在点击后发出。对外分享前确认录音和视频内没有私密内容。

## 验证状态

- `node Verification/OwlHTMLPlayerTests.cjs`：用实际内联脚本测试二进制 Blob 还原、两次 seek、未就绪 seek、播放源复用和清理、站外选项和错误提示。已通过。
- `python Verification/Verify-HTMLExport.py`：可在装有 Chromium / Playwright / FFmpeg 的电脑中用真实 H.264、AAC 文件验证 CSP、视频和录音播放、时间点和官网兜底。此工作环境的 Chromium 启动器缺实际浏览器程序，未运行到浏览器验证阶段。
- `python Verification/Verify-ExportPDF.py`：辅助验证已生成的真实 PDF。PDFKit 导出还会在文件写完后重新打开并校验每一条页内跳转。当前 Linux 环境不能在 Swift/UIKit 内实际生成应用 PDF；需要在 macOS 构建、迁移到 iPadOS 16.6 安装后按以上步骤验收。

资料：
- [Apple PDFActionGoTo](https://developer.apple.com/documentation/pdfkit/pdfactiongoto)
- [YouTube 嵌入方身份要求](https://developers.google.com/youtube/terms/required-minimum-functionality)
- [B站站外播放器参数](https://player.bilibili.com/)
