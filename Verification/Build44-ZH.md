# OwlLuna Build 44 · E06 外部 PDF 展开导出与范围保护

基于 Build 43 的 `99b07bc`，完成 E06 外部导出（PDF/HTML）的子文档默认预览、深度优先展开、按子文档 ID 去重、深度/页数超限提示与未保存墨迹保留，同时配置公开仓库免费 GitHub Actions `macos-15` 自动构建并发布未签名 IPA。

## 本阶段主要改动

1. **纯 Foundation 展开规划引擎（`OwlSubdocumentExport.swift`）**
   - 默认模式（`expandSubdocuments = false`）：绝不悄悄扩大选页范围，精确统计所选页引用但未展开的子文档数与子页数。
   - 展开模式（`expandSubdocuments = true`）：即使导出全本，也将子文档深度优先重排到各自父页之后；按子文档 ID 去重（共享入口仅展开一次）；带环路保护、嵌套深度上限（默认 8 层）与单次额外展开页数上限（默认 120 页），超限时输出明确的遗漏清单。
2. **导出任务、面板与墨迹保留（`ExportJob.swift`、`ExportChoices.swift`、`NotebookExporter.swift`）**
   - `OwlExportOptions.expandSubdocuments` 默认改为 `false`，导出面板新增「未展开子文档提示」与「超限跳过子文档清单」。
   - 临时生成的「返回父页」「展开版入口」自动标记到该页第一个可见且非母版的普通图层，避免基础层隐藏时丢失链接；`.text` 刷新路径保留已生成的临时链接。
   - `NotebookExporter.Input` 保留已加载的全本内存墨迹，改为在展开完成后才按最终输出页集合裁剪 `inMemoryInk`，防止展开拉回的子页丢失未落盘笔迹。
3. **免费 GitHub Actions 自动编译与发布 IPA（`.github/workflows/build.yml`）**
   - 响应用户 2026-12-23 将仓库改为公开以用 GitHub Actions 解决 IPA 编译的新要求，`codex/ipad16-build*` 推送后自动在 `macos-15` 编译、校验 ARM64 / iPadOS 16.6 / Build 44 并发布到 `ipa-build-44` 分支。

## iPad 真机复核步骤

1. 打开含 2 层子文档（甲 → 乙两页 → 丙）的笔记，在乙第 1 页刚写一笔（先不退出），打开导出 PDF 面板仅选甲页：确认默认未勾选「展开子文档」，界面提示有未展开子文档且预览只输出 1 页。
2. 勾选「展开子文档（入口+返回链接）」后导出 PDF：用外部 PDF 阅读器打开，确认页序为「甲 → 乙1 → 乙2 → 丙」，乙1 刚写的未保存笔迹完整出现，点击甲上预览跳到乙1、点击乙1「返回父页」回到甲。
3. 将乙1 的最底层隐藏、在第二层放内容，再导出展开 PDF：确认「返回父页」链接依然可见可点。
4. 全选整本并勾选「展开子文档」导出，确认子页同样插在父页之后而非堆在末尾，且共享预览引用的子文档只展开一次。
