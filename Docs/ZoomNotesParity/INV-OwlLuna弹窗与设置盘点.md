# OwlLuna 弹窗与设置盘点 · Build 47

基线 `cd0511a18f3a`。共 102 处系统修饰符和共用容器调用、39 处自定义面板及菜单调用。另列 24 个动态请求，16 个设置区见 [REF-C](REF-C.md)。共用底座和业务调用会嵌套，这些数字不能相加当作独立弹窗数量。

扫描 `OwlLuna/**/*.swift` 非整行注释中表内所列 API 的调用，按文件和行号抽取。普通按钮、系统警告、任意 overlay 及运行时分支不计为独立入口。行号链接固定到旧版，供后续回归比对。官方页码为 9.5.0 PDF 阅读器页码，中文页码仅作主题索引，项目示意（含 *）不能作为官方控件证据。破折号表示无直接对应。

[A · 首页与编辑器](REF-A.md) · [B · 工具与弹窗](REF-B.md) · [C · 设置及导出](REF-C.md) · [反馈验收](Feedback.md)

| ID | 源码位置 | 调用 | 功能 | 官方 | 中文 | 组 |
|---|---|---|---|---|---|---|
| P001 | [Menus 41](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Design/Menus.swift#L41) | `PanelPresenter` · isOpen | 弹窗与菜单共用容器 | 36–41 | 7、9–10 | [A](REF-A.md) |
| P002 | [Menus 163](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Design/Menus.swift#L163) | `PanelPresenter` | 弹窗与菜单共用容器 | 36–41 | 7、9–10 | [A](REF-A.md) |
| P003 | [Menus 180](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Design/Menus.swift#L180) | `PanelPresenter` · isOpen | 弹窗与菜单共用容器 | 36–41 | 7、9–10 | [A](REF-A.md) |
| P004 | [Notices 9](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Design/Notices.swift#L9) | `PanelPresenter` | 弹窗与菜单共用容器 | 36–41 | 7、9–10 | [A](REF-A.md) |
| P005 | [OwlClampedSurfaces 45](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Design/OwlClampedSurfaces.swift#L45) | `PanelPresenter` · isPresented | 弹窗与菜单共用容器 | 36–41 | 7、9–10 | [A](REF-A.md) |
| P006 | [OwlClampedSurfaces 49](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Design/OwlClampedSurfaces.swift#L49) | `sheet` · isPresented | 弹窗与菜单共用容器 | 36–41 | 7、9–10 | [A](REF-A.md) |
| P007 | [OwlClampedSurfaces 67](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Design/OwlClampedSurfaces.swift#L67) | `PanelPresenter` · isPresented | 弹窗与菜单共用容器 | 36–41 | 7、9–10 | [A](REF-A.md) |
| P008 | [OwlClampedSurfaces 99](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Design/OwlClampedSurfaces.swift#L99) | `PanelPresenter` · shown | 弹窗与菜单共用容器 | 36–41 | 7、9–10 | [A](REF-A.md) |
| P009 | [PanelPresenter 198](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Design/PanelPresenter.swift#L198) | `popover` · isPresented | 弹窗与菜单共用容器 | 36–41 | 7、9–10 | [A](REF-A.md) |
| P010 | [PanelPresenter 593](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Design/PanelPresenter.swift#L593) | `PanelStage` | 弹窗与菜单共用容器 | 36–41 | 7、9–10 | [A](REF-A.md) |
| P011 | [PanelPresenter 859](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Design/PanelPresenter.swift#L859) | `sheet` · isPresented | 弹窗与菜单共用容器 | 36–41 | 7、9–10 | [A](REF-A.md) |
| P012 | [PanelPresenter 863](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Design/PanelPresenter.swift#L863) | `PanelPresenter` · isPresented | 弹窗与菜单共用容器 | 36–41 | 7、9–10 | [A](REF-A.md) |
| P013 | [EditorPanes 59](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorPanes.swift#L59) | `sheet` · window.pickingTab | 编辑器与并排浏览 | 36–45 | 7、9、18 | [A](REF-A.md) |
| P014 | [EditorView 389](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L389) | `sheet` · showingTripleSettings | 手势和工作区 | 125–130 | 11 | [C](REF-C.md) |
| P015 | [EditorView 756](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L756) | `confirmationDialog` · showingAnchorChoices | 播放与录音 | 106–107、118–119 | 45 | [B](REF-B.md) |
| P016 | [EditorView 950](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L950) | `sheet` · editingNotes | 演示备注 | 103–107 | 55–56 | [B](REF-B.md) |
| P017 | [EditorView 951](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L951) | `sheet` · readingInk | 识别与查找 | 108–110、117 | 51 | [B](REF-B.md) |
| P018 | [EditorView 961](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L961) | `sheet` · pickingBeside | 编辑器与并排浏览 | 36–45 | 7、9、18 | [A](REF-A.md) |
| P019 | [EditorView 970](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L970) | `sheet` · showingPages | 页面管理 | 94–100 | 17 | [B](REF-B.md) |
| P020 | [EditorView 975](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L975) | `sheet` · showingProperties | 文档属性 | 23–26 | 16 | [A](REF-A.md) |
| P021 | [EditorView 981](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L981) | `sheet` · 0 | 编辑器与并排浏览 | 36–45 | 7、9、18 | [A](REF-A.md) |
| P022 | [EditorView 986](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L986) | `sheet` · export | 导出与分享 | 119–122 | 57 | [C](REF-C.md) |
| P023 | [EditorView 987](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L987) | `sheet` · editingCover | 封面与新建 | 19–23 | 14 | [A](REF-A.md) |
| P024 | [EditorView 994](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L994) | `photosPicker` · showingPhotoPicker | 照片、扫描与相机 | 66–69 | 42 | [A](REF-A.md) |
| P025 | [EditorView 995](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L995) | `fullScreenCover` · scanning | 照片、扫描与相机 | 66–69 | 42 | [A](REF-A.md) |
| P026 | [EditorView 1003](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1003) | `fullScreenCover` · takingPhotos | 照片、扫描与相机 | 66–69 | 42 | [A](REF-A.md) |
| P027 | [EditorView 1062](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1062) | `sheet` · showingStickers | 贴纸和符号 | 81–83 | 37 | [B](REF-B.md) |
| P028 | [EditorView 1074](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1074) | `sheet` · pickingLink | 链接及目标 | 84–87 | 40–41 | [B](REF-B.md) |
| P029 | [EditorView 1083](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1083) | `sheet` · attachingLink | 链接及目标 | 84–87 | 40–41 | [B](REF-B.md) |
| P030 | [EditorView 1211](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1211) | `sheet` · showingDeck | OwlLuna 自有学习或日历 | — | — | [A](REF-A.md) |
| P031 | [EditorView 1214](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1214) | `sheet` · cardDraft | OwlLuna 自有学习或日历 | — | — | [A](REF-A.md) |
| P032 | [EditorView 1221](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1221) | `sheet` · studyGuide | OwlLuna 自有学习或日历 | — | — | [A](REF-A.md) |
| P033 | [EditorView 1228](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1228) | `sheet` · tagging | 标签与查找 | 10–12、99 | 13、51 | [A](REF-A.md) |
| P034 | [EditorView 1641](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1641) | `fileImporter` · showingFilePicker | 笔记内文件导入 | 17–19、66 | 15、42 | [A](REF-A.md) |
| P035 | [EditorView 1767](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1767) | `PanelPresenter` · showingLayerSheet | 图层与母版 | 92–94 | 38 | [B](REF-B.md) |
| P036 | [EditorView 1777](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1777) | `PanelPresenter` | 编辑器动态路由 | 见下表 | 见下表 | [B](REF-B.md) |
| P037 | [EditorView 2202](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L2202) | `PanelPresenter` · showingLayers | 图层与母版 | 92–94 | 38 | [B](REF-B.md) |
| P038 | [EditorView 3424](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L3424) | `sheet` · 0 | 纸张与模板 | 19–23 | 14 | [B](REF-B.md) |
| P039 | [EditorView 3429](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L3429) | `sheet` · showingWorkspaces | 手势和工作区 | 125–130 | 11 | [C](REF-C.md) |
| P040 | [NotebookFind 891](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/NotebookFind.swift#L891) | `sheet` · lookup | 识别与查找 | 108–110、117 | 51 | [B](REF-B.md) |
| P041 | [OwlClipboardLibrary 171](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlClipboardLibrary.swift#L171) | `confirmationDialog` | 剪贴、长按与选区 | 60–65、111–114 | 27–30 | [B](REF-B.md) |
| P042 | [OwlEHub 374](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlEHub.swift#L374) | `sheet` · showingHistory | 剪贴、长按与选区 | 60–65、111–114 | 27–30 | [B](REF-B.md) |
| P043 | [OwlEditMenu 2196](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlEditMenu.swift#L2196) | `sheet` · maskTarget | 图片处理与裁切 | 68–73 | 43–44 | [B](REF-B.md) |
| P044 | [OwlEditMenu 2200](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlEditMenu.swift#L2200) | `fullScreenCover` · grabState | 图片处理与裁切 | 68–73 | 43–44 | [B](REF-B.md) |
| P045 | [OwlEditMenu 2233](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlEditMenu.swift#L2233) | `sheet` · recognitionImage | 识别与查找 | 108–110、117 | 51 | [B](REF-B.md) |
| P046 | [OwlEditMenu 2249](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlEditMenu.swift#L2249) | `sheet` · shareState | 导出与分享 | 119–122 | 57 | [C](REF-C.md) |
| P047 | [OwlEditMenu 2250](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlEditMenu.swift#L2250) | `sheet` · lookupWord | 识别与查找 | 108–110、117 | 51 | [B](REF-B.md) |
| P048 | [OwlEditMenu 2257](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlEditMenu.swift#L2257) | `sheet` · showingClipLibrary | 剪贴、长按与选区 | 60–65、111–114 | 27–30 | [B](REF-B.md) |
| P049 | [OwlEditMenu 2260](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlEditMenu.swift#L2260) | `sheet` · showingGapPanel | PDF 空隙与文字 | 116–117 | 52 | [B](REF-B.md) |
| P050 | [OwlEditMenu 2263](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlEditMenu.swift#L2263) | `sheet` · longPressKind | 剪贴、长按与选区 | 60–65、111–114 | 27–30 | [B](REF-B.md) |
| P051 | [OwlEditMenu 3604](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlEditMenu.swift#L3604) | `sheet` · session.owlClipDrop | 剪贴、长按与选区 | 60–65、111–114 | 27–30 | [B](REF-B.md) |
| P052 | [OwlExtras 1348](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlExtras.swift#L1348) | `confirmationDialog` · confirmingJoin | 图层与母版 | 92–94 | 38 | [B](REF-B.md) |
| P053 | [OwlExtras 1354](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlExtras.swift#L1354) | `confirmationDialog` | 图层与母版 | 92–94 | 38 | [B](REF-B.md) |
| P054 | [OwlExtras 1365](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlExtras.swift#L1365) | `confirmationDialog` | 图层与母版 | 92–94 | 38 | [B](REF-B.md) |
| P055 | [OwlExtras 1404](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlExtras.swift#L1404) | `sheet` · copyingLayer | 图层与母版 | 92–94 | 38 | [B](REF-B.md) |
| P056 | [OwlExtras 1409](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlExtras.swift#L1409) | `sheet` · applicableLayer | 图层与母版 | 92–94 | 38 | [B](REF-B.md) |
| P057 | [OwlExtras 1414](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlExtras.swift#L1414) | `confirmationDialog` | 图层与母版 | 92–94 | 38 | [B](REF-B.md) |
| P058 | [OwlVideoPlayer 3291](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlVideoPlayer.swift#L3291) | `fileImporter` · importingCaptions | 字幕与网页播放 | 项目扩展 | — | [B](REF-B.md) |
| P059 | [OwlVideoPlayer 3318](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlVideoPlayer.swift#L3318) | `sheet` · showingSafari | 字幕与网页播放 | 项目扩展 | — | [B](REF-B.md) |
| P060 | [PageNavigator 152](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/PageNavigator.swift#L152) | `sheet` · pickingMoveTarget | 页面管理 | 94–100 | 17 | [B](REF-B.md) |
| P061 | [PageNavigator 169](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/PageNavigator.swift#L169) | `sheet` · exportJob | 导出与分享 | 119–122 | 57 | [C](REF-C.md) |
| P062 | [PageNavigator 172](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/PageNavigator.swift#L172) | `sheet` · tagging | 标签与查找 | 10–12、99 | 13、51 | [A](REF-A.md) |
| P063 | [PaperDrawer 598](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/PaperDrawer.swift#L598) | `confirmationDialog` | 纸张与模板 | 19–23 | 14 | [B](REF-B.md) |
| P064 | [PaperDrawer 965](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/PaperDrawer.swift#L965) | `fileImporter` · importing | 纸张与模板 | 19–23 | 14 | [B](REF-B.md) |
| P065 | [PaperDrawer 970](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/PaperDrawer.swift#L970) | `photosPicker` · pickingPhoto | 纸张与模板 | 19–23 | 14 | [B](REF-B.md) |
| P066 | [RecordingList 122](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/RecordingList.swift#L122) | `fileImporter` | 播放与录音 | 106–107、118–119 | 45 | [B](REF-B.md) |
| P067 | [RecordingList 131](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/RecordingList.swift#L131) | `sheet` · sharing | 播放与录音 | 106–107、118–119 | 45 | [B](REF-B.md) |
| P068 | [StickerDrawer 57](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/StickerDrawer.swift#L57) | `photosPicker` · pickingPhoto | 贴纸和符号 | 81–83 | 37 | [B](REF-B.md) |
| P069 | [ToolTray 788](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/ToolTray.swift#L788) | `sheet` | 工具定制 | 37–41 | 10 | [A](REF-A.md) |
| P070 | [TypeStrip 200](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/TypeStrip.swift#L200) | `popover` · moreShown | 文字与公式扩展 | 74–79 | 31–32 | [B](REF-B.md) |
| P071 | [TypeStrip 206](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/TypeStrip.swift#L206) | `popover` · formulaShown | 文字与公式扩展 | 74–79 | 31–32 | [B](REF-B.md) |
| P072 | [EditorCover 22](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/EditorCover.swift#L22) | `fullScreenCover` · 0 | 编辑器与并排浏览 | 36–45 | 7、9、18 | [A](REF-A.md) |
| P073 | [IncomingPDFCard 217](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/IncomingPDFCard.swift#L217) | `sheet` · 0 | 接收外部文件 | 17–19 | 15 | [A](REF-A.md) |
| P074 | [LibraryHeader 201](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/LibraryHeader.swift#L201) | `sheet` · isPresented | OwlLuna 自有学习或日历 | — | — | [A](REF-A.md) |
| P075 | [LibraryRootView 95](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/LibraryRootView.swift#L95) | `sheet` · showingShelves | 侧栏分类 | 7–12 | 13 | [A](REF-A.md) |
| P076 | [LibraryRootView 194](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/LibraryRootView.swift#L194) | `sheet` · creating | 封面与新建 | 19–23 | 14 | [A](REF-A.md) |
| P077 | [LibraryRootView 208](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/LibraryRootView.swift#L208) | `sheet` · showingSettings | 主设置入口 | 125–129 | 11 | [C](REF-C.md) |
| P078 | [LibraryRootView 216](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/LibraryRootView.swift#L216) | `fileImporter` · shelfRequests.importNotebooks | 接收外部文件 | 17–19 | 15 | [A](REF-A.md) |
| P079 | [LibrarySidebar 164](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/LibrarySidebar.swift#L164) | `sheet` · shelfDraft | 侧栏分类 | 7–12 | 13 | [A](REF-A.md) |
| P080 | [NewNotebookView 102](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/NewNotebookView.swift#L102) | `sheet` · showingPlannerWizard | 手账模板 | 19–23、27–29 | 14、53 | [A](REF-A.md) |
| P081 | [ShelfView 285](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L285) | `fileImporter` · importingZoomNotes | 接收外部文件 | 17–19 | 15 | [A](REF-A.md) |
| P082 | [ShelfView 290](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L290) | `fileImporter` · importingPDF | 接收外部文件 | 17–19 | 15 | [A](REF-A.md) |
| P083 | [ShelfView 317](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L317) | `fullScreenCover` · scanning | 照片、扫描与相机 | 66–69 | 42 | [A](REF-A.md) |
| P084 | [ShelfView 352](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L352) | `sheet` · export | 导出与分享 | 119–122 | 57 | [C](REF-C.md) |
| P085 | [ShelfView 353](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L353) | `sheet` · batchReport | 接收外部文件 | 17–19 | 15 | [A](REF-A.md) |
| P086 | [ShelfView 358](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L358) | `sheet` · editingCover | 封面与新建 | 19–23 | 14 | [A](REF-A.md) |
| P087 | [ShelfView 365](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L365) | `sheet` · tagging | 标签与查找 | 10–12、99 | 13、51 | [A](REF-A.md) |
| P088 | [ShelfView 374](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L374) | `sheet` · taggingSelection | 标签与查找 | 10–12、99 | 13、51 | [A](REF-A.md) |
| P089 | [ShelfView 385](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L385) | `sheet` · confirmingImport | 接收外部文件 | 17–19 | 15 | [A](REF-A.md) |
| P090 | [ShelfView 395](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L395) | `sheet` · pendingInsert | 接收外部文件 | 17–19 | 15 | [A](REF-A.md) |
| P091 | [ShelfView 401](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L401) | `sheet` · pdfPagePick | 接收外部文件 | 17–19 | 15 | [A](REF-A.md) |
| P092 | [ShelfView 1517](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L1517) | `fileImporter` · importingOffice | 接收外部文件 | 17–19 | 15 | [A](REF-A.md) |
| P093 | [StudyCard 50](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/StudyCard.swift#L50) | `fullScreenCover` · reviewing | OwlLuna 自有学习或日历 | — | — | [A](REF-A.md) |
| P094 | [ExportSheet 100](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Services/ExportSheet.swift#L100) | `sheet` · sharing | 导出与分享 | 119–122 | 57 | [C](REF-C.md) |
| P095 | [OwlLunaSettingsView 103](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Settings/OwlLunaSettingsView.swift#L103) | `sheet` · sharedBackup | 备份与恢复 | 123–128 | 61 | [C](REF-C.md) |
| P096 | [OwlLunaSettingsView 109](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Settings/OwlLunaSettingsView.swift#L109) | `fileImporter` · choosingBackup | 备份与恢复 | 123–128 | 61 | [C](REF-C.md) |
| P097 | [OwlLunaSettingsView 513](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Settings/OwlLunaSettingsView.swift#L513) | `fileImporter` · choosingAutoBackupFolder | 备份与恢复 | 123–128 | 61 | [C](REF-C.md) |
| P098 | [OwlWorkspaces 450](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Settings/OwlWorkspaces.swift#L450) | `confirmationDialog` | 手势和工作区 | 125–130 | 11 | [C](REF-C.md) |
| P099 | [OwlWorkspaces 535](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Settings/OwlWorkspaces.swift#L535) | `confirmationDialog` | 手势和工作区 | 125–130 | 11 | [C](REF-C.md) |
| P100 | [DeckSheet 63](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Study/DeckSheet.swift#L63) | `sheet` · draft | OwlLuna 自有学习或日历 | — | — | [A](REF-A.md) |
| P101 | [DeckSheet 70](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Study/DeckSheet.swift#L70) | `fullScreenCover` · reviewing | OwlLuna 自有学习或日历 | — | — | [A](REF-A.md) |
| P102 | [DeckSheet 344](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Study/DeckSheet.swift#L344) | `fullScreenCover` · area | OwlLuna 自有学习或日历 | — | — | [A](REF-A.md) |
| P103 | [CollectionToolTray 195](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/CollectionToolTray.swift#L195) | `dockedPopover` | 笔 | 45–48 | 19–20 | [B](REF-B.md) |
| P104 | [EditorView 1498](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1498) | `dockedPopover` | 视频 | 项目扩展 | 46–50* | [B](REF-B.md) |
| P105 | [EditorView 1517](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1517) | `dockedPopover` · showingRecordingsSheet | 录音 | 118–119 | 45 | [B](REF-B.md) |
| P106 | [EditorView 1522](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1522) | `dockedPopover` | 视频 | 项目扩展 | 46–50* | [B](REF-B.md) |
| P107 | [EditorView 1529](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1529) | `dockedPopover` · showingViewBookmarks | 书签 | 103–106 | 55 | [B](REF-B.md) |
| P108 | [EditorView 1655](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1655) | `owlClampedAlert` · addingOwlVideoLink | 视频 | 项目扩展 | 46–50* | [B](REF-B.md) |
| P109 | [EditorView 2350](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L2350) | `dockedPopover` · showingRecordings | 录音 | 118–119 | 45 | [B](REF-B.md) |
| P110 | [EditorView 3025](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L3025) | `panel` · 0 | 视野 | 42–45 | 18 | [A](REF-A.md) |
| P111 | [EditorView 3220](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L3220) | `panel` · showingMediaInsert | 插入 | 66–69 | 42 | [A](REF-A.md) |
| P112 | [EditorView 3257](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L3257) | `panel` · 0 | 纸张 | 19–23 | 14 | [B](REF-B.md) |
| P113 | [EditorView 3260](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L3260) | `owlClampedSheet` · showingCameraDenied | 插入 | 66–69 | 42 | [A](REF-A.md) |
| P114 | [InkCard 33](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/InkCard.swift#L33) | `cardMenu` | 选区 | 60–65 | 27–30 | [B](REF-B.md) |
| P115 | [InkStyle 200](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/InkStyle.swift#L200) | `panel` · mixing | 色彩 | 53–55 | 21 | [B](REF-B.md) |
| P116 | [NotebookContents 204](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/NotebookContents.swift#L204) | `heldMenu` | 页面 | 94–100 | 17 | [B](REF-B.md) |
| P117 | [NotebookContents 421](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/NotebookContents.swift#L421) | `heldMenu` | 页面 | 94–100 | 17 | [B](REF-B.md) |
| P118 | [NotebookOutline 223](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/NotebookOutline.swift#L223) | `heldMenu` | 书签 | 103–106 | 55 | [B](REF-B.md) |
| P119 | [OwlExtras 1995](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlExtras.swift#L1995) | `dockedPopover` · showingBookmarks | 书签 | 103–106 | 55 | [B](REF-B.md) |
| P120 | [OwlInsertTools 1053](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlInsertTools.swift#L1053) | `heldMenu` | 符号 | 81–83 | 37 | [B](REF-B.md) |
| P121 | [OwlVideoPlayer 3603](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlVideoPlayer.swift#L3603) | `dockedPopover` | 视频 | 项目扩展 | 46–50* | [B](REF-B.md) |
| P122 | [OwlVideoPlayer 3607](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlVideoPlayer.swift#L3607) | `dockedPopover` | 视频 | 项目扩展 | 46–50* | [B](REF-B.md) |
| P123 | [OwlVideoPlayer 3960](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/OwlVideoPlayer.swift#L3960) | `dockedPopover` · showingCaptions | 视频 | 项目扩展 | 46–50* | [B](REF-B.md) |
| P124 | [PaperDrawer 1089](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/PaperDrawer.swift#L1089) | `heldMenu` | 纸张 | 19–23 | 14 | [B](REF-B.md) |
| P125 | [StickerDrawer 154](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/StickerDrawer.swift#L154) | `heldMenu` | 符号 | 81–83 | 37 | [B](REF-B.md) |
| P126 | [ToolTray 477](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/ToolTray.swift#L477) | `dockedPopover` · 0 | 笔 | 45–48 | 19–20 | [B](REF-B.md) |
| P127 | [ToolTray 569](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/ToolTray.swift#L569) | `panel` · editingEraser | 橡皮 | 57–58 | 24* | [B](REF-B.md) |
| P128 | [ToolTray 598](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/ToolTray.swift#L598) | `panel` · showingLassoOptions | 选区 | 60–65 | 27–30 | [B](REF-B.md) |
| P129 | [ToolTray 619](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/ToolTray.swift#L619) | `dockedPopover` · showingColors | 色彩 | 53–55 | 21 | [B](REF-B.md) |
| P130 | [ToolTray 637](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/ToolTray.swift#L637) | `dockedPopover` · showingCollections | 笔组 | 55–57 | 22 | [B](REF-B.md) |
| P131 | [ToolTray 671](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/ToolTray.swift#L671) | `dockedPopover` | 定制 | 37–41 | 10 | [A](REF-A.md) |
| P132 | [ToolTray 781](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/ToolTray.swift#L781) | `dockedPopover` | 定制 | 37–41 | 10 | [A](REF-A.md) |
| P133 | [IncomingPDFCard 205](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/IncomingPDFCard.swift#L205) | `cardMenu` · 0 | 导入 | 17–19 | 15 | [A](REF-A.md) |
| P134 | [LibrarySidebar 68](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/LibrarySidebar.swift#L68) | `heldMenu` | 分类 | 7–12 | 13 | [A](REF-A.md) |
| P135 | [LibrarySidebar 88](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/LibrarySidebar.swift#L88) | `heldMenu` | 分类 | 7–12 | 13 | [A](REF-A.md) |
| P136 | [LibrarySidebar 107](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/LibrarySidebar.swift#L107) | `heldMenu` | 分类 | 7–12 | 13 | [A](REF-A.md) |
| P137 | [OnThisDayCard 65](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/OnThisDayCard.swift#L65) | `heldMenu` | 独有 | — | — | [A](REF-A.md) |
| P138 | [ShelfView 609](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/ShelfView.swift#L609) | `heldMenu` | 分类 | 7–12 | 13 | [A](REF-A.md) |
| P139 | [SyncNotice 34](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/SyncNotice.swift#L34) | `panel` · showing | 同步 | 32–35 | 60 | [C](REF-C.md) |
| P140 | [TodayCard 277](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Library/TodayCard.swift#L277) | `heldMenu` | 独有 | — | — | [A](REF-A.md) |
| P141 | [DeckSheet 125](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Study/DeckSheet.swift#L125) | `heldMenu` | 独有 | — | — | [A](REF-A.md) |

## P036 动态路由

[EditorView 的前置分流与内容分派](https://github.com/BEIMUX/owlluna-ipados16/blob/cd0511a18f3a57df638a61ab4cbc24c6b66c0645/OwlLuna/Editor/EditorView.swift#L1736-L1823)。addLink、pageStyle、layers 先被分流，不能按末尾空视图判断为缺功能。

| 请求 | 官方 | 中文 | 验收 |
|---|---|---|---|
| `editMenu,options,filter,typeFilter` | 60–65、111–114 | 27–30 | 选区变化时命令可用性 |
| `imageEdit,scanCorrect` | 66–73 | 42–44 | 裁切、透视与取消 |
| `symbols,saveSymbol` | 81–83 | 37 | 分组、保存与再次插入 |
| `table` | 89–91 | 36 | 插入及重新编辑 |
| `favoritesEdit` | 37–41、55–57 | 10、22 | 编辑常用工具及顺序 |
| `events` | 27–29、99–100 | 54 | 事件与页面关联 |
| `shapeStyle,connectorStyle,connectTo` | 79–81、84 | 34–35 | 样式与端点 |
| `size,opacity,align` | 111–114 | 30 | 尺寸、透明度与对齐 |
| `comment` | 111–115 | 29–30 | 对象注释 |
| `goPage,migratePage` | 94–98 | 17 | 目标页和移动 |
| `pdfLink,addLink` | 84–87 | 40 | 链接目标与返回 |
| `pageStyle` | 19–23 | 14 | 纸张与模板 |
| `layers` | 92–94 | 38 | 图层状态与指定层 |
