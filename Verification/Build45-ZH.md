# OwlLuna Build 45 · E07 链接/穿透窗口与 E08 目录/页网格/关系网络修复

基于 Build 44 的 `9d802cf`，彻底修复 E07 与 E08 的死代码、死开关、跨窗口返回栈污染、隐藏层泄漏与撤销分裂问题。

## 本阶段主要改动

1. **会话隔离链接返回栈（`OwlLinkGraph.swift`、`EditorSession.swift`、`OwlInsertE.swift`、`OwlEHub.swift`）**
   - 移除按 `notebook` 共享的全局静态 `OwlLinkStack`，改为 `EditorSession` 实例持有的 `OwlSessionLinkStack`，分屏双窗互不干扰；`owlLinkBack()` 自动跳过已删除页面而非中断丢栈。
   - `owlAttachLinkE` 兼容单选套索（`owlSingleTarget`）、校验对象与目标页独立图层的可写性，并将“添加链接 + 创建回链”合并为一次撤销；`owlRemoveBacklinks` 跳过锁定和受保护层回链并准确汇报。
2. **接线 E07 浏览/笔触跟随链接开关（`PageStack.swift`）**
   - 将原先只存不读的 `@AppStorage("owlLinkBrowseTap")` 与 `@AppStorage("owlLinkPenFollow")` 真实接入画布点击分发路径，同时自动压入会话链接返回栈。
3. **修复 E08 关系网络、自动目录、网格与穿透窗口预览（`OwlInsertE.swift`、`OwlShapeE.swift`、`OwlLinkGraph.swift`）**
   - 修复 `owlRelationNetwork` 先 `guard let link = item.tapLink` 导致 `.subpage` 边永远不可达的死代码缺陷，补充扫描穿透窗口 `windowPageID` 并过滤隐藏图层。
   - `owlDirectoryEntries` 与 `OwlShapeE.pagePreviewLines` 均排除隐藏图层对象，防止隐藏答案或笔记泄漏到目录或穿透窗口。
   - `owlCreateDirectory` / `owlCreateGrid` 校验当前可写普通图层，并将网格首页写入与自动分页合并为一次撤销。

## iPad 真机复核步骤

1. 在笔记中放入带链接对象、子文档入口、穿透窗口及隐藏层文字；展开 E08 关系网络，确认子文档节点与穿透窗口目标页全部出现，隐藏层文字未泄漏到预览或自动目录中。
2. 选中对象并勾选「同时创建双向回链」添加链接，执行一次撤销，确认原页链接与目标页回链同步撤回。
3. 在 E07 关闭「浏览工具轻点跟随链接」，验证轻点链接变为选中而非跳转；开启「笔触短点击跟随」验证笔模式下轻点链接可跳转且返回栈计数递增。
4. 生成跨多页的页面网格后执行一次撤销，确认首页网格与溢出分页一起撤回。
