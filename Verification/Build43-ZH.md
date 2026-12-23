# OwlLuna Build 43 · 子文档跨页混选迁入、PDF 转子文档与笔记内副本

基于 Build 42 的 `b51cd7e`，聚焦 E06 的跨页选区迁入、当前层 PDF 转子文档、子文档复制到上级与往返链接，以及 `NotebookPage.duplicated` 的对象关系重映射。保留原 UI 与手写手感。未编译设备包。

## 本阶段主要改动与审查修正

1. **统一选区迁入子文档（`OwlSubdocumentTransfer.swift`、`PageStack.swift`、`OwlEditMenu.swift`、`OwlEHub.swift`）**
   - 合并编辑菜单「移到新子页面」与 E06 面板「选区迁入子文档（含墨迹）」为同一路径。
   - 按原页实际笔画序号（而非仅按笔画时间戳键）拆分，避免两笔共用键时误删未选笔画；规范化空对象集/空笔画数组边界，同时拒绝已删页或跨层级选区。
   - 跨页混选按原页顺序生成同组多页子文档，保留各页尺寸、独立图层、成组对象、评论、截图与时间卡配对（补写 `owlVideoShotID`）及纸外坐标；选区含锁定项、受保护层、母版项、子文档入口或未完整选中的表格/图表/连接线时整体拒绝不写半份，支持一次撤销与重做。
2. **PDF 转子文档与复制到上级（`OwlSubdocumentCopy.swift`、`NotebookDocument.swift`、`OwlSubdocumentTree.swift`、`NotebookManifest.swift`）**
   - PDF 转子文档仅取当前层级 PDF 页，二次转换不吞并已有子页；支持中途取消、源页/墨迹编辑计数 `inkEditRevision` / 损坏页变更检查与一次撤销。
   - **审查修正（Antigravity 复核 `c8a31bc`）**：改为在调用 `duplicated()` **之前**剔除跨页母版源对象（保留 `masterCopy` 本地副本），避免指向母版源的连接线或评论产生悬空新 UUID；新增 `OwlSubdocumentTree.forbiddenSubpageTargets(from:)`，在嵌套子文档中复制时将指向父页同级或祖先链的 `.subpage` 入口统一降级为普通 `.link`；将 `owlPDFNotes` 新 ID 生成下沉到 `NotebookPage.duplicated()`，同步惠及 B05 普通页面复制。
   - 笔记内「复制到上级并添加往返链接」与外部 PDF 展开导出分开处理；外部 PDF 展开导出留在下一阶段单独收敛。

## iPad 真机复核步骤

1. 在连续两页上放置笔迹（含两笔共键或叠加笔画）、成组文字、评论、视频截图与时间卡及纸外文字，跨页套索选中后点击「移到新子页面」或 E06「选区迁入子文档（含墨迹）」。核对生成 2 页同组子文档、保留原页尺寸/独立层与时间卡关联、各原页生成入口，执行一次撤销与一次重做。
2. 选区中混入 1 个锁定对象、隐藏/锁定层内容、母版对象、子文档入口或未同时选齐的表格/连接线端点，确认操作被整体拒绝且原内容未产生半份改动。
3. 导入含多页 PDF（含重复底图、页间链接、外部链接、表格/图表/连接线/穿透窗口与 PDF 批注）的笔记，在根目录执行「当前层全部 PDF 页转子文档」，确认内部链接与绑定重映射到副本、外部链接仍指原页、重复底图不串页、批注可独立编辑且保存重开后完好；再执行一次确认不会吞并已生成的子页。
4. 在多页 PDF 复制过程中点「取消复制，保留原页」，或中途编辑/翻页，确认无孤立子页和残留入口。
5. 建立 3 层嵌套（甲 → 乙两页 → 丙），在乙第 1 页对丙执行「复制到上级并添加往返链接」，确认返回链接落在可见可写普通层、指向祖先或乙第 2 页的嵌套入口安全降级为普通链接，且一次撤销可恢复。

## 自动检查与范围

- `Verification/Verify-SubdocumentTransferCopy.py`（已接入 `Verify-Portable.sh`）：直接编译 `OwlSubdocumentTransfer.swift`、`OwlSubdocumentCopy.swift`、`OwlSubdocumentTree.swift`、`OwlLayerLogic.swift`、`OwlVideoItemPairs.swift`、`JSONValue.swift`、`OwlConnectorLayout.retargeted` 与 `NotebookPage.duplicated`，覆盖上述全部场景（使用内存 `PKDrawing`/文档/分组撤销替身，不含 UIKit 触摸或真实磁盘保存）。
- `Verification/OwlSubdocumentTreeTests.swift`：补充验证 `forbiddenSubpageTargets(from:)` 的多层级防环集合。
- 当前 Linux 环境无 Xcode/iPad 模拟器，未运行模拟器测试与设备包编译。
