# ZoomNotes 产品功能、交互与架构参考规格书（面向软件开发）

> **资料来源**：iPad 版 ZoomNotes 实机操作录屏 `RPReplay_Final1798052406.MP4`（时长 `20:24`，画面比例为 iPad 横屏）<br>
> **文档用途**：面向远程开发团队的产品需求拆解、界面信息架构设计、交互规范对齐及底层数据模型参考。<br>
> **配套参考截图**：同目录下 [`./assets/zoomnotes_refs/`](./assets/zoomnotes_refs/)（共 23 张高清原比例关键界面截图，正文已按章节内嵌引用）。

---

## 一、全片录屏内容与时间戳索引

方便远程团队快速定位原视频对应环节与功能演示：

| 序号 | 时间段 | 核心模块 | 录屏演示要点 |
| :---: | :---: | :--- | :--- |
| 01 | `00:00 – 00:26` | **文档库主页（Documents Library）** | 左侧多级文件夹树（含彩色标签条/预览图/详情按钮）、顶部双搜索栏、右侧标签过滤与排序（名称/Modified/创建/Size） |
| 02 | `00:27 – 00:58` | **新建文档与自定义页面** | 新建文件菜单（快速创建/速记模板库/导入/相机扫描/建文件夹）、自定义页面尺寸/纸张颜色/边距色/网格与线条样式 |
| 03 | `01:07 – 01:38` | **全局设置 — 界面（Interface）** | 状态栏/缩放比/文件栏/瓦片渲染开关、主工具栏上下位置、侧栏左右位置、按钮尺寸、激光笔参数、3D 翻页、色彩/暗黑/声音/尺规配色 |
| 04 | `01:39 – 01:54` | **全局设置 — 文档编辑与手写识别** | 独立笔色、双击/三击手势、日期时间格式、文本原位/弹窗编辑、缩放限制与子文档过渡动画、多语言识别、文本转手写映射与全文索引 |
| 05 | `01:55 – 02:42` | **全局设置 — 工作台（Workspace）** | 多工作台隔离、绑定文件夹、按功能粒度开关工具与模块、按工具栏区域（顶栏/调色栏/全屏栏/页面栏/文本栏/底栏）逐按钮配置显隐 |
| 06 | `02:44 – 02:49` | **全局设置 — 自动备份（Auto Backup）** | 多云盘支持（Dropbox/WebDAV/Evernote/Google Drive/iCloud Drive）、`.zn`/`PDF`/双格式、PDF 导出 9 项精细开关 |
| 07 | `02:53 – 03:07` | **编辑器主界面与全量工具网格** | 多文档标签栏、顶栏 + 动态次工具栏 + 左侧页面栏、缩略导航窗、全量工具分类面板（`基本 / 一切` 模式） |
| 08 | `03:08 – 03:45` | **选区与全量指令库（Pick Function）** | 可搜索指令树：剪贴板/符号生成/页面批处理/电子手账布局/1px 微调/透视变形/图片裁剪去边阴影降分辨率 |
| 09 | `03:47 – 04:05` | **画布缩放与视图控制** | 无极缩放演示、左上角缩放比例指示与缩略导航窗联动 |
| 10 | `04:06 – 04:57` | **钢笔系统与笔盒分组（Pens Groups）** | 8 种笔型、粗细（按需变焦）、不透明度、Flare factor、笔样式存盘、多场景笔组（如全年本/乐理/烘焙/白板）、**Dock 停靠**与笔组导出 |
| 11 | `05:00 – 05:30` | **文本工具与橡皮擦配置** | 字体/样式/文本框物理宽高（毫米）/标题大纲关联/文本预设合集与 Dock；橡皮擦 5 项精细过滤开关 |
| 12 | `05:33 – 06:55` | **选区收藏与画布截屏（Grab Image）** | 选区常用操作自定义收藏夹；拉框截屏（仅背景开关、复制、插回当前页、分享、剪贴板）；书写后即时截屏粘贴成图 |
| 13 | `07:09 – 07:40` | **形状工具与系统日历联动** | 几何形状、独立四角圆角、阴影、规则/平行/梯形、边框线型、形状预设；**形状绑定日历/提醒事项并按 Tag 过滤** |
| 14 | `07:44 – 08:53` | **符号/贴纸库与符号组（Symbols）** | 嵌套文件夹管理、网格/列表视图、音乐五线谱/和弦/手绘贴纸库、符号合集分组、**顶部 Dock 快捷条与连续盖章** |
| 15 | `08:56 – 09:51` | **图层、母版图层与 Apple Pencil** | 页面图层（显隐/锁定/当前层/不透明度）、背景独立不透明度、**Pin 钉选悬浮图层窗**、Master Layers；单指模式与悬停标记 |
| 16 | `09:53 – 11:55` | **调色盘系统与剪贴板图片取色** | 5 视图选色器（RGB/HSV/1:0/Mixer/Palettes）、**从分屏相册复制照片一键自动生成调色盘**、调色盘命名/搜索/管理排序 |
| 17 | `12:08 – 13:47` | **页面管理、多级大纲与单页设置** | 顶部笔组切换、缩略图网格；**大纲（Outlines）拖拽嵌套父子层级**；单页双宽、四边百分比外扩留白、单页切换无限白板模式、页面参数 |
| 18 | `13:55 – 20:21` | **表格、笔自动绑定图层、选区吸附、录音与各工具高阶选项** | 表格插入与存盘；**笔自动路由到指定名称图层及缺失告警闭环**；选区吸附对齐线与选区 Dock；荧光笔沉底；录音时间轴与页内声标；各工具齿轮选项巡检 |

---

## 二、产品设计哲学与整体信息架构

ZoomNotes 的核心竞争力在于**“重度效率用户的极致可定制性”**，但同时通过一套统一模式防止界面完全失控。开发借鉴时应重点吸收以下三大设计底座：

### 2.1 渐进式披露模式（Progressive Disclosure）
几乎所有工具弹窗与设置面板底部都提供统一控制栏：
- **`基本 | 一切`（Basic | All）切换**：普通用户只看到高频核心参数；重度用户切到 `一切` 释放完整专家级配置。
- **逐项内联 `?` 帮助图标**：每一行配置项左侧自带蓝色 `?`，点击弹出该参数的即时说明，极大降低复杂参数的学习成本。
- **`锁定`（Lock Popover）**：弹窗右下角提供 `锁定` 按钮，开启后面板不随画布书写点击而收起，适合边调参边测试笔触/图形。
- **全局可搜索配置**：设置页、工具指令库、图层列表、调色盘列表、符号库均内置顶部搜索框。

### 2.2 文档库主页（Documents Library）
![文档库主页](./assets/zoomnotes_refs/01_documents_library.jpg)

- **顶部栏**：
  - 左侧：`+`（新建文档/文件夹）、文件夹管理、全局设置齿轮、设备/书签、日历视图、全局搜索、帮助。
  - 右侧：`模板`（模板管理入口）、`选择`（批量操作模式）。
- **双栏 Split View**：
  - **左侧文件夹树**：支持无限层级嵌套展开/折叠；每个文件夹项展示缩略封面、**底部多色标签色块条**、`(i)` 文件夹属性配置按钮、`>` 展开箭头；顶部配备独立的文件夹搜索框。
  - **右侧文档列表区**：顶部为文档搜索框 + 标签筛选栏（右侧标签图标）+ 排序分段控件（`名称 | Modified | 创建 | Size`）；主体采用文档卡片网格，展示封面缩略图、标题、修改时间戳。
- **新建文件工作流（点击 `+`）**：
  - `建立文件`：`+ Create document`（默认参数秒建）、`速记`（进入模板库与自定义创建器）、`导入`、`使用相机扫描`。
  - `建立文件夹`：`Create folder`。
  - **自定义页面创建器（`自定`）**支持在建档时即配置：`Document Name`、`Cover`（封面）、`Digital planner`（电子手账自动生成）、`页面样式`、`页面滚动方向`、`外形尺寸`、`颜色`（背景色/线条色/Margin colour 边距色）、`线条样式`（`Draw page perimeter` 页面边框开关 + 空白/直纹/方格/乐谱/窄网格/宽网格等）。

### 2.3 编辑器工作区与多级停靠栏架构（Editor Layout & Dock System）

```mermaid
flowchart TB
    subgraph TopArea["顶部固定区（支持移至屏幕底部）"]
        R1["Row 1 主工具栏：返回 | 撤销 | 尺规 | 删除 | 设置 | 全量工具 | 自定义快捷工具(最多9个) | 多文档标签栏 | 图层/Pencil/页面/录音/标尺/分享/全屏"]
        R2["Row 2 录音时间轴条（按需展开）：列表 | -5s/+5s | 同步高亮 | 倍速x1 | 录音 | 播放 | 进度条(含锚点) | 时长"]
        R3["Row 3 动态次工具栏：常用工具组(滚动/平移/笔/文/橡皮/套索/截屏/形状/图/符号) | 当前工具实时预览与属性(粗细/透明度/图层/合集) | 快捷色块 | 7档粗细圆点"]
    end

    subgraph DockArea["可停靠悬浮区（Dockable Floating Bars）"]
        D1["调色盘 Dock 条（吸管 + 色盘 + 10色块 + 展开）"]
        D2["合集 Dock 条（笔盒组 / 符号组 / 选区收藏操作条，带切组按钮 →N）"]
    end

    subgraph CanvasArea["主画布区域"]
        LeftEdge["左侧停靠页面条（上一页 / 页码 / 加页 / 子页 / 大纲 / 页设置 / 页属性）"]
        PinnedLayer["钉选式悬浮图层窗（Pin/Un-Pin，可折叠常驻画布左上角）"]
        MiniMap["缩略导航窗（缩放时动态显现：缩放百分比 + 视口红框）"]
        Canvas["无限缩放 / 旋转 / 分屏渲染画布（支持单页 + 留白扩展 + 无限白板混合）"]
    end

    TopArea --> DockArea --> CanvasArea
```

---

## 三、核心差异化杀手级特性（建议重点参考开发）

以下是录屏中重点展示、也是 ZoomNotes 远超普通笔记软件的 **8 大核心工程特性**：

### 3.1 工作台全量可定制引擎（Workspace Configuration）
![工作台工具功能开关](./assets/zoomnotes_refs/03_workspace_tools_features.jpg)
![工作台界面按钮配置](./assets/zoomnotes_refs/04_workspace_ui_customization.jpg)

工作台本质是一套 **可切换的 UI & 功能权限 Profile**，非常适合做成**场景化工作模式**（如：学习模式、手账模式、乐谱模式、极简阅读模式）：
1. **文件夹绑定**：每个 Workspace 可配置 `Restrict to folder`（限定可见文件夹，聚焦单一场景）与独立文档管理规则。
2. **功能级开关（`Tools and features`）**：可按模块精细开启/禁用：
   - `钢笔`：8 种笔型逐一开关。
   - `Drawing Tools`：各类绘图工具逐一开关。
   - `Other features`：图层、Layer configuration、书签、Bookmark configuration、声音、Sound configuration、符号、Symbol configuration、集合。
   - `图片`：Web image、Map image、Wifi image、Grab image、Import image、Crop、正确扫描、Mask、Distort。
   - `页面`：添加页、Import pages、Re-order pages、删除页、合并页面属性、子文档、Configure page settings、Page manager。
   - `Saved settings`：是否使用独立调色盘（`自己的调色盘`）、独立存盘预设（`Own saved settings`）。
3. **界面按钮级开关（`User Interface`）**：按 6 个区域逐按钮自定义显隐：
   - `顶栏`：自定义快捷工具数量滑块（`Number of tool buttons`，如设为 `9`），以及 Tools/Undo/Geometry/Settings/Search/Document properties/页面按钮/Layers/Sound/Share/Stylus/Full-screen/Stopwatch 开关。
   - `Tool palette bar`、`Full screen bar`（全屏时保留撤销/退出全屏/放大镜等）、`Pages bar`（复制当前页/前加页/后加页/退出子文档/加子文档/大纲/页设置/页属性/标签）、`Text bar`、`Bottom bar`（放大书写窗/录音笔/Time line）。
4. **导出/分享选项与 App 设置管理**：可针对工作台单独管理 `Share options` 与 `App-settings management`。

---

### 3.2 统一的「合集预设 → 分组 → 停靠 Dock」体系
![钢笔样式与工具栏](./assets/zoomnotes_refs/10_pen_styles_and_toolbar.jpg)
![钢笔合集与停靠](./assets/zoomnotes_refs/11_pen_saved_collections_dock.jpg)

ZoomNotes 将 **钢笔、文本、形状、符号、表格、选区常用操作** 全部抽象为同一套数据与交互范式：
1. **单条预设（Saved Style）**：记录该工具的完整属性快照（例如钢笔记录：笔型、颜色、粗细 `pt`、不透明度 `Op`、是否随变焦、**绑定目标图层 `Lr`**）。
2. **场景分组（Groups）**：用户可创建多个命名分组（录屏中用户建立了 `1 2026全年本`、`2 2025全年本`、`3 乐理笔记`、`4 烘焙笔记`、`5 白板`、`6 A4`、`7 曲谱`），支持增删排序与**整组导出/分享**（支持导出为文件至本地/网盘以便跨设备复用）。
3. **一键停靠（`Dock`）**：在任意合集页点击 `Dock`，即可将该分组直接变成一条紧凑的悬浮快捷条停靠在画布顶部（如 `17_page_settings` 顶部的 6 支笔快捷条、`14_pinned_layers` 顶部的符号快捷条、`19_selection_options` 顶部的 11 项选区动作条）。
4. **Dock 内一键轮换分组**：Dock 条右侧提供 `→ N` 按钮，点一下即可无缝切换到下一组预设，无需打开任何弹窗！

---

### 3.3 工具自动路由至指定图层（Pen / Text to Layer）
![笔绑定图层缺失提示](./assets/zoomnotes_refs/18_pen_to_layer_routing_alert.jpg)

这是录屏中用户花费近 1.5 分钟（`15:27 – 16:51`）专门演示的重磅效率功能：
- **机制**：在钢笔的 `图层` Tab（或文本的 `Text to layer`）中，可开启绑定并指定目标图层名（例如普通书写笔绑定 `'writ'`、标注笔绑定 `'课时标记'`、荧光笔绑定 `'highlight'`）。
- **运行时行为**：用户拿起该支预设笔书写时，**无论当前画布处于哪个激活图层，新落下的笔迹会自动归入目标图层**。
- **缺失容错规则（关键边界条件）**：若当前页尚未创建该名称图层，落笔时弹出非阻塞告警（或可配置自动创建策略）：
  > **图层问题**：`The pen settings are configured to place new strokes into layer 'writ'; but this layer does not exist; the current layer has been used instead.`
  - 工程优化建议：开发时可在弹窗中增加一个 **「一键新建该图层并迁入」** 按钮，或提供全局开关「目标图层不存在时自动创建」，体验会比 ZoomNotes 原版更顺滑。

---

### 3.4 图层与母版图层系统（Layers & Master Layers）
![钉选悬浮图层窗](./assets/zoomnotes_refs/14_pinned_layers_and_symbol_dock.jpg)

- **页面图层（Page Layers）**：
  - 支持新增 `+`、搜索、排序管理、内联重命名。
  - 每层独立控制：**当前活动层单选**、**显示/隐藏**、**锁定防编辑**、**图层级不透明度滑块**（带透明棋盘格实时可视化条）。
- **独立背景控制**：图层面板最下方单独提供 **`背景不透明度`** 滑块，可随时淡化 PDF 底图或纸张底纹以便描摹或突出笔记。
- **钉选式迷你悬浮窗（`Pin / Un-Pin`）**：点击面板底部 `Pin` 后，图层面板坍缩为一个极窄的半常驻小浮窗贴在画布左上角（仅保留层名、显隐勾选、锁图标、当前层标识），高频切换图层时完全不遮挡书写区。
- **母版图层（`Master layers`）**：位于图层面板右上角切换入口，用于放置跨多页共享的公共元素（如统一页眉、水印、装饰框、公共导航按钮）。

---

### 3.5 多维调色盘与剪贴板图片取色（Colour Palettes）
![调色盘与添加菜单](./assets/zoomnotes_refs/16_color_palettes_and_add_menu.jpg)

- **五合一取色视图**：
  1. `RGB`：三通道滑块 + 十六进制色值（如 `#436CBF`）+ 屏幕滴管吸管。
  2. `HSV`：环形色轮 + 明度饱和度方块 + 色彩调和建议色。
  3. `1.0`：精确数值输入（支持切换 `RGB | HSV` 与 `Floating point` 浮点模式）。
  4. `Mixer`：连续渐变混色板。
  5. `Palettes`：自定义调色板集合 + `Recents` 最近使用色条。
- **4 种创建/扩展调色盘方式（`Add palette`）**：
  - `Copy current`（复制当前色盘）
  - `Create new with dropper`（用吸管从画布采样新建色盘）
  - `Add to current with dropper`（用吸管追加颜色到当前色盘）
  - **`Add to current from pasteboard`（从剪贴板图片自动聚类提取一整组主题色盘！）** — 录屏中用户在 iPad 分屏相册中复制一张风景/手账照片，一键即提取出和谐色系条。
- **色盘管理**：支持给每组调色盘命名（如 `2025全年本`、`淡粉纸`）、切换显示/隐藏名称、顶部搜索过滤色盘、拖拽排序与删除。

---

### 3.6 页面与无限画布混合模型（Hybrid Page + Padding + Infinite Canvas）
![单页设置与扩展留白](./assets/zoomnotes_refs/17_page_settings_padding_infinite.jpg)

解决“固定 PDF/手账页不够写”与“纯无限白板不好分页打印”之间的核心矛盾：
- **单页级样式切换**：每一页可独立选择 `Custom page`（自定义纸张）或应用 `模板`。
- **双倍宽（`Double width`）**：一键将当前页横向翻倍（如单页 A4 变对开双页）。
- **四边外扩留白区（`Pad horizontal %` / `Pad vertical %` + `Show padded area`）**：在不破坏原 PDF 或手账版心尺寸的前提下，按百分比向四周延伸可书写留白区域，并可开关留白虚线边界！
- **单页级无限白板模式（`无限白板模式`）**：同一本笔记本中，允许某几页单独切换为无限画布；并配套 **`Split up infinite page`** 指令，支持将写满的无限画布按规则网格拆分为多页标准页面以便打印/导出 PDF。
- **子文档（Sub-document / Subpage）与页面网络（Page network）**：支持在页面上嵌入可缩放进入的“子页面/子文档”，以及可视化查看页面间超链接关系的 `Page network`。

---

### 3.7 可拖拽嵌套的多级大纲树（Outlines）
- 入口：左侧页面条或工具栏打开 `Outlines` 面板，底部支持 `Expand all` / `Collapse all` 与 `+` 新增当前页到目录。
- **核心交互（录屏 `12:35 – 13:09`）**：任意大纲条目可直接**长按拖拽叠放到另一条目上**，即时缩进形成父子嵌套的多级可折叠树结构，彻底打破传统笔记软件“仅支持平级书签”的局限。

---

### 3.8 录音时间轴与页内声音锚点（Audio Sync）
![录音时间轴与文本选项](./assets/zoomnotes_refs/21_audio_timeline_and_text_options.jpg)

- **顶部独立录音控制条**：包含音频列表入口、`<< 5s` 快退、`5s >>` 快进、回放笔迹同步高亮开关、倍速切换（`x1`）、录音麦克风键、播放/暂停键、可拖动时间轴进度条（含红色分段/书签标记线）、时间显示（`00:04`）。
- **画布声音锚点**：录音时在页面自动生成可定位的扬声器图标，点击直接跳转对应录音时间点；支持导入外部音频与回放时高亮同步书写的笔迹（可在全局设置配置 `Highlight during playback` 与 `Sound highlight colour`）。

---

## 四、全量工具箱与参数规格清单

### 4.1 全量工具分类总览（`工具` 面板）
![全量工具面板上半](./assets/zoomnotes_refs/06_all_tools_grid_part1.jpg)
![全量工具面板下半](./assets/zoomnotes_refs/07_all_tools_grid_part2.jpg)

| 分类 | 包含工具（保留原名便于核对） | 开发要点说明 |
| :--- | :--- | :--- |
| **Undo functions** | 撤销、重做、`View undo`、`View redo`、`Link undo`、`Link redo` | **三栈分离**：编辑操作栈、视口缩放平移历史栈、超链接跳转历史栈独立撤销重做 |
| **查看工具** | `Pan and Zoom`、`Rotate and Zoom`、`Scroll`、`Pointer`（激光笔）、`Zoom 1:1`、`Split horizontal`、垂直分屏、`Swap split sides` | 支持画布任意角度旋转缩放；支持同文档/跨区水平或垂直分屏并一键交换两侧 |
| **钢笔工具** | `Draft`、`Felt tip`、平行笔、荧光笔、凝胶笔、`Nib`、铅笔、水彩 | 8 种差异化笔刷引擎（压感、倾斜、纹理、叠色混合模式） |
| **Text tools** | 文本、`Formula`（公式）、`Full page text`（整页富文本）、`Edit text area`、`Select pdf text`、`Next form field` | 同时兼容自由文本框、整页流式文本、PDF 文本选中与交互式 PDF 表单填写 |
| **绘图工具** | `Eraser`、符号、`Straight line`、形状、填充（油漆桶）、表格 | 矢量对象与位图/闭合区域填充并存 |
| **尺规** | `Straight`、`Angle`、`Protractor`（量角器）、`Rectangle`、`Circle`、`Curve`（曲线尺）、形状（折线尺）、`Smooth line` | 虚拟几何作图尺规辅助线吸附 |
| **Selection tools** | 选择（矩形）、`Select freehand`（自由套索）、`Drag select`、`Spacing`（上下推开空间）、添加链接 | `Spacing` 用于在手写笔记中间插入垂直空白，自动下推下方所有笔迹 |
| **Bookmark tools** | `Manage bookmarks`、下一个书签、上一个书签、`Bookmark add`、`Bookmark settings` | 支持将书签集合一键生成索引网格（`Create bookmarks grid`） |
| **Page functions** | `Page manager`、`Add before`、`Add after`、`Exit subpage`、`Page outlines`、`Page settings`、`Page properties` | 页面增删改查、子页退出、大纲与单页参数 |
| **图片工具** | `Photo album`、相机、`Doc scan`、网页（内置网页截图）、`Map`（地图截图）、`Import images`、扭曲的图像、`Grab image` | 多源图像采集 + 画布区域截屏 + 透视变形 |
| **Miscellaneous** | 分享、搜索、`Page network`、事件（日历）、`Import pdf`、`Paper template`、`Doc properties` | 文档级元数据、知识图谱视图与 PDF 合并导入 |

---

### 4.2 各核心工具详细参数与选项表

#### 1) 钢笔工具（Pen）
![钢笔高级选项](./assets/zoomnotes_refs/20_pen_autoconvert_options.jpg)
- **基础样式（`样式` / `自定义`）**：笔尖实时试画预览条、8 种笔型、快捷色条、已存笔组横向快选、笔粗细（单位 `pt`）、**`按照变焦`（Scale with zoom）开关**（开=屏幕等宽，关=页面物理等宽）、不透明度（`0.0–1.0`）、`Flare factor`（笔锋出锋/收锋系数）。
- **图层绑定（`图层`）**：`Pen to layer` 开关 + 目标图层名称。
- **高阶选项（左上角齿轮 `选项`）**：
  - `Auto-convert`：`形状检测`、`自动连接形状`、`Auto straight line`（停顿拉直）、`As arrowed line`（自动转箭头线）、`捕获笔压`（Capture pressure）、**`Highlight to back`（荧光笔渲染层级自动置于文字/墨水下方，不遮挡黑字！）**。
  - `选择`、`Links`（点击链接响应规则）。
  - `Gestures`：`轻扫，滚动`、`Swipe sensitivity`（滑块）、`Double tap reset zoom`（双击复原缩放）。

#### 2) 文本工具（Text）
![文本样式面板](./assets/zoomnotes_refs/12_text_tool_styles.jpg)
- **样式 Tab**：字体选择、快捷色条、`B / I / U`、删除线、已保存文本样式快捷栏、字号（`pt`）、`按照变焦`、文本框物理尺寸 `宽度 / 长度`（毫米）。
- **自定义 Tab**：`Is heading`（标记为标题自动纳入大纲）、`概要`（描边文字）、`Outline weight`、`Sub-script size`、`Double draw`、`更多设置`（开启后展开段落/对齐/阴影等进阶 Tab）。
- **图层与合集**：支持 `Text to layer` 与样式存盘/Dock。
- **文本选项（`选项`）**：`编辑时使文本可见`、`Auto-resize text box`、`Edit whilst locked`、`Double tap gesture`、`Edit text mode`（`In place` 原位输入 vs `在窗口中` 弹窗输入）、`Text toolbar`（开关 + `顶部 | 底部` 停靠位置）。

#### 3) 橡皮擦（Eraser）
- `自动取消选择`（擦除一笔后自动切回上一支笔，极大提升书写连贯度！）
- `擦除完整笔画`（整笔擦除 vs 像素/局部段擦除）
- `Current layer only`（仅擦除当前活动图层，保护其他层底稿）
- `过滤笔样式`（如只擦荧光笔不擦黑笔！）
- `Erase other types`（是否允许擦除形状/文本等非笔迹对象）

#### 4) 形状工具与日历联动（Shapes）
![形状工具与日历](./assets/zoomnotes_refs/13_shape_tool_and_calendar.jpg)
- **样式**：三角形/矩形/椭圆/多边形/星形/菱形/自由曲线；`Draw shadow`、方向（`顺时针`）、`对称`、几何变形模式（`Regular | Parallel | Trapezoid`）、`圆角半径` + **四角独立圆角九宫格开关**。
- **边框与填充**：`画全边框`、边框色、边线宽度、按需变焦、线型（`实 | 点线 | Dotted`）、端点样式（`圆 | 方`）；填充色与透明度。
- **日历动态绑定（特色）**：开启 `日历` 开关 -> 选择数据源（`日历 | Reminders`）-> 设置 `Tag`、`Pick calendar for tag`、`Filter by date`，使形状自动变身为手账中实时拉取系统日程的动态容器框。

#### 5) 符号/贴纸库与图片选项（Symbols & Images）
![符号与图片选项](./assets/zoomnotes_refs/22_symbol_image_options.jpg)
- **符号库管理**：支持文件夹嵌套、`Folders first` 排序开关、列表/网格切换、搜索、多组 `Symbol Groups`、顶部 Dock 快捷条连续盖章。
- **高级选项**：`自动缩放符号`、`Auto-stop symbols`（盖章一次后自动退回上一工具）、`Split view`、`Scale to shapes`（拖入形状自动缩放适配）、**`Resize images` + `Maximum resolution`（默认 `2048` 滑块，导入大图自动压缩防内存溢出 OOM！）**。

#### 6) 选区工具、收藏夹与 `Pick function` 全量指令库
![选区页面指令](./assets/zoomnotes_refs/08_pick_function_page_actions.jpg)
![选区图片指令](./assets/zoomnotes_refs/09_pick_function_image_actions.jpg)
![选区高级选项与停靠条](./assets/zoomnotes_refs/19_selection_options_and_dock.jpg)

- **选区高级选项**：
  - `Snapping`：开启后拖动选区自动显示水平/垂直对齐吸附虚线。
  - `Operation`：`Scale about centre`、`绘制循环选择`、`形状中自动选择`、**选择工具模式（`附上` 需完全框住 vs `交叠` 触碰即选中）**、`Copy text style for indices`、**`Pinch to scale`（双指直接捏合缩放选中物）**、`Auto-stop filtering`、`Select locked items`、`保存的素材`、`Show pasteboard messages`。
  - `Drag drop`：`Drag drop marker`、`Drag drop scale to shape`。
- **可自定义选区收藏夹 & Dock**：用户可从全量 `Pick function` 中挑出高频命令加入 `收藏` 列表，并一键 Dock 到画布顶部。
- **`Pick function` 完整指令分组清单**：
  - **操作**：粘贴、`在粘贴的地方`（Paste in place 原坐标粘贴）、`以图片格式粘贴`、`Paste as replacement`（原位替换选中对象）、复制、`Copy as image`、剪切、`Create new symbol`（选区直接存为贴纸符号）、`Overwrite symbol`、`Convert to text`（手写转文字）、`Make extrusion image`、`Make shadow image`。
  - **页面批处理**：`Copy properties to pages...`、`Go to page...`、`Reset hidden`、`Go to date...`、`Add tabbed pages`、`Create page grid`、`Create bookmarks grid`、`Split up infinite page`、`Import other pages`、`Make pdf links editable`（把 PDF 原生超链接转为可编辑对象！）、`Import tool settings`、`Analyse calendar settings`、`Current page tags`、`Create digital planner layout`。
  - **样式与层级（`样式` / `Order`）**：使用当前样式、`Reset pencil ink pressure`、`Highlights to back`、上移/下移/置顶/置底。
  - **变换（`Transform`）**：水平/垂直翻转、**`Nudge 1 pixel`（上下左右 1 像素精密微调！）**、`Flip (H) about page centre`、`Distort selected`。
  - **图片专属处理（`图片`）**：编辑（裁剪/调整大小）、`Trim edges`（自动裁去白边）、`Transparency`（抠图/透明化）、`正确扫描`（文档矫正）、`掩模图像`（Mask 形状遮罩）、`Add drop shadow`、扭曲的图像（透视畸变）、`Reset distort image`、`Reduce image resolution`、`Merge to image`（多元素合并栅格化为单图）、`Create/Clear page background image`（设为/清除页面背景图）。
  - **其他**：`Shape operations`（布尔运算）、`Text to handwriting`、`事件`、`图层`（移动至当前层）、`组`（组合/取消组合）、`锁定`（锁定/解锁/全部解锁）、`表格`、`索引`、`Filter`。

#### 7) 屏幕区域截取（`Grab image / SCREEN GRAB`）
- 在画布任意位置拖拽粉红半透明矩形选框（支持 8 控制点缩放 + 旋转），松手弹出动作菜单：
  - `Just page background` 开关（仅截取底图/PDF，忽略手写层！）
  - `复制`、`Insert on page`（截取后直接作为新图片插回当前页）、`分享`、`剪贴板`。

---

## 五、全局设置、交互手势与备份导出规格

### 5.1 界面与渲染性能设置（`界面`）
![全局界面设置](./assets/zoomnotes_refs/02_settings_interface.jpg)
- **基础显示**：显示状态栏、显示缩放比例、显示文件栏（多文档 Tab）、`Show doc-bar previews`、保持屏幕常亮。
- **渲染引擎**：**`瓷砖绘图`（Tiled Rendering）** — 无限缩放不糊不卡顿的核心底层技术开关。
- **布局与交互**：主工具栏位置（`屏幕上方 | 屏幕底部的`）、侧设置面板停靠边（`Left of Screen | Right of Screen`）、`Tool palette bar double row`、工具栏按钮大小滑块、激光笔尺寸与偏移量（`Laser pointer offset`，避免手指/笔尖挡住激光点）、`Animated 3d page turning`、`Collapse large menus`（`Off | Manual | Auto`）、`Show help info`。
- **颜色与暗黑**：全局颜色、界面按钮颜色、搜索高亮色、PDF 选字高亮色、拖选高亮色、**暗黑书写模式** + `Mirrors dark mode`（跟随系统暗黑反转色彩）。

### 5.2 触控笔与手势体系（`文档编辑` & `Apple Pencil`）
![文档编辑设置](./assets/zoomnotes_refs/23_settings_doc_editing.jpg)
![Apple Pencil设置](./assets/zoomnotes_refs/15_apple_pencil_settings.jpg)
- **书写手势**：`独立笔的颜色`（各笔型独立记忆上次颜色）、`Double/triple tap gestures`（可自定义功能，默认双击=撤销、三击=重做）、`Long press 'Edit menu'`、`精尖手写笔`。
- **Apple Pencil 精细化分工**：
  - `Single finger` 单指模式开关 + 功能映射：`Pan`（单指拖动画布，推荐默认） / `Eraser` / `选择` / `Pointer`。
  - `HOVER`（悬停预览）：`Show hover marker`、`Hover marker colour`、`Hover marker size` 滑块。
  - **按工具粒度控制 Pencil 行为**：`Use in Text tool`、`Use in Shape tool`、`Use in Table tool`、`Use in Select tool`、`Use in Symbol tool` 独立开关。

### 5.3 自动备份与导出规格（`自动备份` & `分享`）
![自动备份与PDF导出选项](./assets/zoomnotes_refs/05_auto_backup_pdf_options.jpg)
- **自动备份触发与目标**：开启开关、指定根目录、例外文档列表、`Wifi only` 开关；云端支持 Dropbox、WebDAV、Evernote、Google Drive、iCloud Drive。
- **备份/导出格式**：原生可编辑包（`.zn`）、`PDF`、双份同时备份（`.zn + PDF`）；导出支持范围选择（`当前 | 全部 | 选定`）。
- **PDF 导出精细开关（9 项，极高实用价值）**：
  1. 适应页面 / 夹页（裁剪模式）
  2. `只有固油墨`（仅导出笔记层，不带原底图，方便叠印）
  3. `包括子页面`（递归展平子文档）
  4. `纸张细节（行）`（是否导出横线/网格底纹）
  5. `Page tag markers`（导出页面标签标记）
  6. `手写识别`（向 PDF 嵌入隐藏可搜索文本层 OCR！）
  7. `日历事件/提醒`
  8. `Separate PDF Grid pages`
  9. `Layer exceptions`（指定不导出的图层，如隐藏答案层/草稿层！）

---

## 六、面向远程开发的架构设计与实施建议

### 6.1 推荐核心数据模型（Data Schema 概念设计）

```mermaid
erDiagram
    WORKSPACE ||--o{ FOLDER : "restricts / binds"
    WORKSPACE ||--o{ TOOL_PRESET_GROUP : "owns optional"
    FOLDER ||--o{ FOLDER : "nested"
    FOLDER ||--o{ DOCUMENT : "contains"
    DOCUMENT ||--o{ PAGE : "ordered pages"
    DOCUMENT ||--o{ MASTER_LAYER : "shared layers"
    DOCUMENT ||--o{ OUTLINE_NODE : "tree hierarchy"
    DOCUMENT ||--o{ AUDIO_TRACK : "sync recordings"
    PAGE ||--o{ LAYER : "ordered z-index"
    PAGE ||--o{ PAGE : "sub-documents"
    LAYER ||--o{ CANVAS_OBJECT : "strokes / texts / shapes / images / tables / symbols"
    TOOL_PRESET_GROUP ||--o{ TOOL_PRESET : "dockable styles"
    SYMBOL_FOLDER ||--o{ SYMBOL_ASSET : "reusable vector/bitmap"
```

关键对象字段建议：
- **`Page`**：`id`, `width`, `height`, `doubleWidth: bool`, `padHorizontalPct`, `padVerticalPct`, `showPaddedArea`, `isInfiniteMode`, `backgroundOpacity`, `templateRef`, `tags[]`, `layers[]`, `subPages[]`。
- **`Layer`**：`id`, `name`, `zIndex`, `visible`, `locked`, `opacity`, `isMasterRef`, `excludeFromPdfExport`。
- **`Stroke`（笔迹）**：`id`, `layerId`, `penType`（8种枚举）, `colorRGBA`, `baseWidthPt`, `scaleWithZoom: bool`, `opacity`, `flareFactor`, `highlightToBack: bool`, `points[(x, y, pressure, tilt, timestamp)]`, `audioAnchorMs?`。
- **`ToolPreset`**：`id`, `toolType`, `groupId`, `stylePayload(JSON)`, `targetLayerName?`（用于实现 `Pen/Text to Layer` 自动路由）。
- **`WorkspaceConfig`**：`id`, `name`, `restrictedFolderId?`, `enabledToolsMap`, `toolbarVisibilityConfig`（按 `topBar / paletteBar / fullScreenBar / pagesBar / textBar / bottomBar` 分区配置）, `topBarCustomToolCount`, `ownPalettes`, `ownPresets`。

### 6.2 渲染与性能关键技术点
1. **瓦片渲染（Tiled Rendering）与多级 LOD 缓存**：支持 `10% – 1000%+` 无极缩放与无限白板的核心。画布内容按世界坐标划分瓦片，矢量笔迹在缩放停止或阈值变化时异步重栅格化，确保高倍率下边缘锐利且内存稳定。
2. **双渲染通道处理 `Highlight to back`**：荧光笔若开启置底，应在图层渲染时采用独立通道（或 Multiply 正片叠底混合模式 + 同层内强制排序于不透明墨水之下），避免淡色荧光笔发灰或盖住黑字。
3. **缩放无关 vs 屏幕等宽（`按照变焦`）**：`scaleWithZoom = true` 时，落笔瞬间记录 `effectiveWidth = uiWidth / currentCanvasZoomScale`，使在不同放大倍率下书写保持屏幕视觉粗细一致。
4. **大图自动降采样（`Maximum resolution: 2048`）**：导入图片/贴纸/截屏默认按长边上限（可配置）生成工作副本，防止多图手账页触发移动端 OOM。
5. **三栈撤销架构**：将 `EditUndoStack`、`ViewportUndoStack`、`LinkNavStack` 解耦，用户误触缩放或点错目录链接可一键回退视口而不影响刚写的笔迹。

### 6.3 推荐分阶段开发路线图（P0 → P2）

| 阶段 | 核心目标 | 建议优先落地模块 |
| :---: | :--- | :--- |
| **P0（基础核心闭环）** | 流畅书写 + 组织管理 + PDF 兼容 | 1. 瓦片渲染无限缩放画布 + 4种基础笔刷（凝胶/钢笔/荧光笔沉底/铅笔）<br>2. 文件夹嵌套 + 标签筛选 + 多文档标签栏<br>3. 页面图层（显隐/锁定/透明度/背景透明度）+ 橡皮擦（整笔/仅当前层/自动切回）<br>4. 自由套索/矩形选区（附上/交叠、双指缩放、吸附对齐线）+ 屏幕局部截屏<br>5. PDF 导入导出（含导出忽略特定图层、隐藏 OCR 文本层预留） |
| **P1（差异化高粘性引擎）** | 复刻 ZoomNotes 最具护城河的效率体验 | 1. **合集预设 + 分组 + 顶部 Dock 停靠条**（笔盒组、符号组、选区收藏条一键切组）<br>2. **笔/文本自动绑定图层（Pen to Layer）**（升级：支持不存在时自动创建）<br>3. **钉选式迷你悬浮图层窗（Pin）** + 母版图层（Master Layers）<br>4. **单页弹性留白（Pad H/V）+ 双倍宽 + 单页切换无限白板**<br>5. **多维调色盘 + 剪贴板图片自动提取配色**<br>6. **可拖拽父子嵌套多级大纲树（Outlines）** |
| **P2（重度生态与定制）** | 打造全场景重度生产力平台 | 1. **Workspace 多工作台配置引擎**（功能与工具栏逐项自定义）<br>2. 录音时间轴 + 页内声音锚点 + 回放笔迹同步高亮<br>3. 完整符号库（文件夹管理、连续盖章）与图片高级处理（去白边/遮罩/阴影/透视变形）<br>4. 形状绑定系统日历/提醒事项、PDF 链接可编辑化、电子手账模板生成器、子文档与页面网络 |

### 6.4 竞品痛点与反向优化建议（避坑指南）
从本录屏中也可以清晰观察到 ZoomNotes 的几个历史包袱，自研软件应主动规避：
1. **避免过度碎片化的“三层叠加顶栏”**：ZoomNotes 展开调色条 + 笔盒 Dock + 录音条后，顶部高度会挤占近 20% 屏幕。建议采用**悬浮可折叠磁吸胶囊条**或自动收纳策略，兼顾效率与屏占比。
2. **统一国际化和术语体系**：ZoomNotes 存在大量中英混杂与机翻（如 `pt` 译为 `铂`、`Auto` 译为 `汽车`、`Ink only` 译为 `只有固油墨`、`Enclosing` 译为 `附上`）。建议自研项目建立统一的术语字典（Glossary）。
3. **优化 `Pen to layer` 缺失中断体验**：原版在目标图层不存在时每次落笔都弹模态对话框打断书写；建议提供“静默自动创建同名图层”为默认策略，或改用底部非阻塞 Toast 提示并提供一键创建按钮。
4. **保留 `基本 / 一切` 模式，但默认体验要更现代**：首次上手应直接预置 3~4 套开箱即用的场景 Workspace 与精美的默认笔组/色盘，而不是让用户面对海量空白开关。
