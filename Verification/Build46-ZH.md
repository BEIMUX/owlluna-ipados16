# Build 46 验证说明（G02 插入空隙保护与 B05/B06 旋转/跨本/相邻页）

## 本轮改动范围
1. **新增纯 Foundation 几何与分区模块 [`OwlLuna/Canvas/OwlGapAndRotationLogic.swift`](../OwlLuna/Canvas/OwlGapAndRotationLogic.swift)**
   - `OwlPageRotation`：统一 90° 顺/逆时针点坐标与页面尺寸旋转公式，供页面对象、自由连线与 PencilKit 笔迹共用。
   - `OwlGapPartition`：实现插入空隙原子单元分区（编组 / 评论 / 视频截图+时间卡配对）、受保护/母版笔迹过滤、压缩碰撞停靠与越界纸边检测。
2. **加固 G02 插入空隙 [`OwlLuna/Canvas/PDFText.swift`](../OwlLuna/Canvas/PDFText.swift)**
   - `OwlInsertGap` 改用页级图层表 `OwlLayers.layers(forPage:notebook:)` 及 `OwlLayers.inkLayerMap(of:)`，母版源对象与受保护/母版层笔迹绝不移动。
   - 通过 `unitMap` 将编组、`owlCommentFor` 评论与 `OwlVideoItemPairs` 组成原子单元，跨分界线时整组保持不动并高亮提示；任一成员不可移动则整组不动。
   - 自由连线端点随空隙一起平移，进入前校验 `isSetAside` 与 `damagedPages`。
3. **加固 B05/B06 页面操作 [`OwlLuna/Editor/OwlABPages.swift`](../OwlLuna/Editor/OwlABPages.swift)**
   - `movePages`（跨本搬出页面）：先校验 `OwlSubdocumentTree.removal` 防止仅剩子页面或破坏活动子文档树，拦截指向被搬出页面的锁定/隐藏子文档入口，搬出后改走 `owlDeletePages` 清理父页入口与状态。
   - `rotatePage`（页面旋转）：与对象同组一次撤销同时旋转已加载或按需加载的 `PKDrawing` 笔迹（90° 精确仿射矩阵），同步旋转自由连线端点并调用 `OwlConnectorLayout.reconciled`，避开 `isSetAside` 与 `damagedPages`。
   - `moveSelectionToAdjacentPage`（移到相邻页）：改用 `owlTargets()` + `OwlSubdocumentMove.movingIDs` + `OwlVideoItemPairs.retargeted` 整体搬运，拒绝锁定/受保护/母版/PDF 链接/子文档入口，先检查相邻页可写图层，合并为单步撤销。

## 验证分层
- **源码与语法检查**：`git diff --check`、全仓 `swiftc -frontend -parse`（通过）。
- **可移植自动化测试**：`Verification/Verify-GapAndPageOps.py`（6 组 Swift 真实编译运行用例 + 源码不变量断言）与完整 `Verification/Verify-Portable.sh`（通过）。
- **iOS 设备 IPA 编译**：推送至 `codex/ipad16-build46` 后由公开仓库 GitHub Actions（`macos-15`）编译验证。
- **iPad 模拟器 / 真机实测**：当前 Linux 容器无 Xcode 模拟器与真机，待 Actions 出包后由用户真机复核。
