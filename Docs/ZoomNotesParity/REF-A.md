# 首页保护、文件导入与编辑器布局

[源码入口清单](INV-OwlLuna弹窗与设置盘点.md) · [反馈与验收](Feedback.md) · [官方手册 9.5.0](https://www.zoom-notes.com/Documents/ZoomNotes9_5_0.pdf) · [中文规格原件](../../iPadOS16.6-ZoomNotes-Development-Spec-ZH.pdf)

## 首页与侧边分类

HOME-01 持续有效。保留顶部、书架、卡片、日历、打卡、日记、闪卡、搜索和设置入口。`LibrarySidebar` 已按 `LibraryScope` 提供全部、收藏、最近删除、文件夹、智能书架、标签。`LibraryRail` 承载原有导入命令。官方第 7–12 页和中文第 13 页只作分类参考。Build 53 先核对现有分类缺口，新增分类限定在侧栏。切换分类不移动文件，数据为空、重开和横竖屏也应能回到全部。没有重排主界面的授权。

## 文件导入追踪 · Build 48

| 入口 | Build 47 调用链 | 需要验证 |
|---|---|---|
| 工具栏或插入菜单 | `EditorView` 3234、3341 → `queuePageFile` 3531 → `queuedFile` → P034 → `receiveFile` → `insertPageFile` | 固定 420 ms 后先清请求再检查展示条件，遇遮挡可能静默退出。不能仅延长等待。按发起页面 ID 插入，处理取消、页面已删和只读 |
| 相册、相机、扫描、文件图片 | P024–026 及 `insertPanels` | 菜单收起与系统选择器启动需串行，照片放本页和新建页分别验。文件图片应插到原页 |
| 资料库新建与侧栏 | `ShelfView` 1179–1198、`LibraryRail` 167 起 → `requests` → P078、P081–082、P092 | 现有按钮外观不动。原生笔记、ZoomNotes、PDF、Office 分别使用各自类型，逐条检查取消后重试 |
| 系统打开 | `LibraryRootView.onOpenURL` → `follow`、接收卡 | 验冷启动、已有文档、外部文件权限、同名副本、取消和错误 |
| PDF 去向 | `OwlPDFDestination`、P089–091、`ShelfView.dispatchImport` | 对照官方第 18 页与中文第 15 页，逐项检查确认页、密码、目标、预览、结果和重开 |
| 旧笔记与文档 | `LibraryStore.importZoomNotes`、`importOfficeDocument` | 原笔记恢复与通用文档分别见 IMP-04、05。文档读取存在大小限制，不能承诺无上限或全部保真 |

官方第 18 页图与源码枚举均有七项。文档验新建与目录，手账验日期，网格验每格页序，选页验链接重映射，插入已有文档验目标与位置，纸张模板验复用，表单验字段可编辑与保存。直接导入 PDF、选页和选择去向在 Build 47 是不同按钮。打开笔记后插在当前页后与资料库追加到已有文档末尾也要分测。

## 编辑器

官方第 37 页原图展示单行、分栏及收缩工具条，对照中文第 7、9–10 页。按 #16–21、25、29 验证左侧常用命令、标题优先让位、右侧图层与更多、下方收藏、工具格和窄窗热区。P001–012 为共用底座，工具调整同时有窄屏与停靠分支，不能只验证一个。编辑器顶栏调整不延伸到资料库首页。

## 可复查演示

[Documents](https://www.youtube.com/watch?v=EFe-7qowtSQ) · [Tool button configuration](https://www.youtube.com/watch?v=ESWt6lW6bq4) · [Images](https://www.youtube.com/watch?v=jyCWcNtfdmI) · [New Document Templates](https://www.youtube.com/watch?v=b1x1inB2JQM) · [Paper Templates](https://www.youtube.com/watch?v=2KHQDK9Y4XA) · [Document Management](https://www.youtube.com/watch?v=7PHHDKzPzdI) · [New custom digital planner](https://www.youtube.com/watch?v=sF_4IowhbOk)

以上取自[官方帮助页](https://www.zoom-notes.com/help/)的标题与嵌入地址。按主题补查，未核验视频字幕或时间点。界面和行为以用户最新要求、原图及实测为准。
