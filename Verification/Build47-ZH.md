# Build 47 验证说明（D07 公式编辑器、Xcode 编译阻断修复与日常稳定性收口）

## 本轮改动范围
1. **修复 Xcode 真实编译阻断缺陷 [`OwlLuna/Editor/OwlSymbolShelf.swift`](../OwlLuna/Editor/OwlSymbolShelf.swift)**
   - Build 45 首次公开 GitHub Actions（`macos-15`，Xcode 26.3）真实编译报告暴露 Codex Build 40 引入的一处唯一编译错误：`UILongPressGestureRecognizer` 不存在 `maximumNumberOfTouches` 属性（仅 `UIPanGestureRecognizer` 有），已修正为 `press.numberOfTouchesRequired = 1`。
2. **重构并修复 D07 公式编辑器 [`OwlLuna/Editor/OwlFormulaNode.swift`](../OwlLuna/Editor/OwlFormulaNode.swift)、[`OwlFormulaEditor.swift`](../OwlLuna/Editor/OwlFormulaEditor.swift)、[`TypeStrip.swift`](../OwlLuna/Editor/TypeStrip.swift)**
   - 抽离纯 Foundation `OwlFormulaNode` 与 `OwlFormulaParser` 以便独立编译单测。
   - `parse(_:)` 自动剥离首尾 `$...$` / `$$...$$`，补齐 `(...)`/`[...]`/`|...|` 解析、连续上下标（如 `x_{i}^{2}`）及矩阵嵌套单元格解析。
   - 新增 `replacingSlot(at:with:)`，在嵌套结构的子槽点结构按钮时原地嵌套，不再清空整棵公式树。
   - 重写 `backspaced(at:)`：支持嵌套子树递归拆解、拆本层结构保留非空兄弟槽（不再丢弃分子）、支持矩阵按剩余非空单元格安全拆解。
   - 新增 `nextEmptySlotIndex(from:)` 严格向后环形查找下一空槽，解决停在当前空槽卡死不动的问题。
   - `TypeStrip.swift` 在非编辑态重开已有公式完成编辑时原地替换 `MathRun.range`，不再重复拼接。
3. **加固日常编辑稳定性 [`OwlLuna/Editor/OwlEditMenu.swift`](../OwlLuna/Editor/OwlEditMenu.swift)**
   - 修复 `OwlGrabToolView` 插入后未关闭 `grabState`、`onShare` 在 `fullScreenCover` 未收起时直接触发 `.sheet` 导致 iPadOS 16.6 UIKit 互斥锁死的问题（先收起抓图再延迟 0.35s 弹出分享）。
   - `OwlRecognitionPanel` 生成文字副本后收起弹窗；`OwlEditMenuContent.onDisappear` 统一重置全部子弹窗临时状态；`handOff` 异步派发增加 `!session.document.isSetAside` 守卫。
   - `owlMergeSelectedText` 补齐只读/搁置文档以及锁定对象/受保护图层拦截。

## 验证分层
- **源码与语法检查**：`git diff --check`、全仓 `swiftc -frontend -parse`。
- **可移植自动化测试**：`Verification/Verify-FormulaAndStability.py`、`Verification/test_stage_ipa.py`、`Verification/Verify-Portable.sh`、`Verification/run_all_j.py`。
- **iOS 设备 IPA 编译**：推送至 `codex/ipad16-build47` 后由公开仓库 GitHub Actions（`macos-15`）编译 Release ARM64 未签名 IPA 并通过 `stage_ipa.py` + `shasum -a 256 -c` 核验后发布至 `ipa-build-47`。
- **iPad 模拟器 / 真机实测**：Linux 容器无 Xcode 模拟器（`Run-EditorSmoke.py` 输出 `SIM_EDITOR_SMOKE=SKIP`），真机自签安装与交互验收待用户使用 `ipa-build-47` 复测。
