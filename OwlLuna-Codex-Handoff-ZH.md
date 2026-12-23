# OwlLuna 开发交接与操作日志

[固定交接入口](https://github.com/BEIMUX/owlluna-ipados16/blob/codex/owlluna-handoff/OwlLuna-Codex-Handoff-ZH.md) · [查看最新交接快照](https://github.com/BEIMUX/owlluna-ipados16/tree/codex/owlluna-handoff) · [最近完成的源码阶段](https://github.com/BEIMUX/owlluna-ipados16/tree/codex/ipad16-build42)

## 首先看这里

**当前优先任务是保存可接续的工作。** 2026-12-23 用户要求优先完成交接，每一步记录正在做什么、怎么做、验证结果和下一步。新会话先读本页及文末最后一条操作记录。运行环境随会话变化，勿依赖上次工作区或假定上次进程仍在运行。

| 项目 | 接手状态 |
|---|---|
| 目标 | 在 OwlLuna 现有中文界面和原有书写手感下，逐项实现 **ZoomNotes** 的功能。用户说的 Room Notes 指 ZoomNotes。设备固定为 iPadOS 16.6，用户没有 Mac。 |
| 仓库 | 仅限私有 [BEIMUX/owlluna-ipados16](https://github.com/BEIMUX/owlluna-ipados16)。保留各阶段分支。禁止公开、付费、扩大授权或向第三方发送内容。勿推送旧自动构建分支。 |
| 已推送的完整源码阶段 | Build 42，分支 codex/ipad16-build42，提交 b51cd7efae27f31cd6ca38d308b63546993d62db。完成了这一阶段源码检查，仍未真机验收。 |
| 当前工作 | **Build 43 开发中**，从 Build 42 创建 codex/ipad16-build43。正在做 E06 子文档的跨页混合选区、PDF 转换和笔记内副本。工作快照不能视作已完成或可安装版本。 |
| 已交付的最近安装包 | [Build 38 未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-38/OwlLuna-Build38-iPadOS16.6-82d5797866df-unsigned.ipa) · [包说明](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-38)。需有私库权限并自行签名。源码 82d5797。35,553,724 字节。SHA-256 为 149c19fc8d9d58b0ebe08ab903c5a1508461e153f61fa29e433be30ee8718d2f。未包含 39 至 43。 |
| 构建 | 仅允许现有 Codemagic 免费构建。禁用 GitHub Actions 路径，不开通付费。上次在 Build 38 之前看到 246/250 分钟已用，38 又耗时约 2 分半。当前余额未重新读取，启动前先在账号页核实。当前 Linux 无 Xcode。 |
| 最后用户反馈 | 测试版本为 Build 30。视频直接拖动应移动浮窗，点入控制态后才允许调整进度、音量和亮度。截图只存时间点没有图片。要求恢复 B 站原生和内置播放及截图，核对 YouTube。笔记打开后的工具栏或插入菜单导入图标点不动。38 已改代码并提供包，尚无用户复测结论。 |

## 如果此刻中断

1. 在有权限的 GitHub 账号下查看固定交接入口和工作分支。先查 git status、git log 与远端分支。若当前已有未提交文件，先保留并对照差异。不要用 main、Build 19 或旧 ZIP 覆盖已推进的源码。
2. 进入工作分支 codex/ipad16-build43。确认 OwlLuna/Editor/OwlSubdocumentCopy.swift 和 OwlSubdocumentTransfer.swift 均存在。若找不到工作分支，核对固定交接快照及现有工作区。基线从 b51cd7e 开始。
3. 先续写本文操作日志，再接续未完成步骤。每项操作记下时间、目标、文件或命令、结果、下一项，失败与重试也记录。每个可恢复节点提交并推送私有分支，核对远端提交号。写日志不应触发构建，也不写入密钥、个人笔记、临时下载地址或账号会话。
4. 接续开发先给 Build 43 加测试。覆盖跨页选区、两笔同键、锁定项整体拒绝、截图和时间卡、撤销与重做、取消 PDF 复制、源页在复制中变动、内部链接和批注重开。检查整套可移植测试结果，之后才可标为阶段完成。单独处理外部 PDF 展开导出。

## 操作日志（UTC，按时间追加）

| 时间 | 操作和方法 | 结果与下一步 |
|---|---|---|
| 2026-12-23 11:56–12:00，事后补记 | 从 Build 42 新建 codex/ipad16-build43，核对 E06、选区、笔迹、撤销、PDF 和导出实现。 | 发现两条迁移路径分裂、跨页按键删笔有误、PDF 副本重分配对象 ID 后关联失效。 |
| 12:00 前，事后补记 | 统一编辑菜单与 E06 的迁移入口。PageStack 校验原选区与笔画序号。新增 OwlSubdocumentTransfer，分原页生成子页，先验证全部关联对象再写入。 | 代码已写，尚缺专项验证，仍需复核受保护图层和撤销。 |
| 12:00 前，事后补记 | 新增 OwlSubdocumentCopy，复制当前层 PDF 或将子文档复制到上级。NotebookManifest 补表格、图表、窗口与连线映射。NotebookDocument 增加墨迹修改计数。更新工程和脚本到 43。 | 需验证异步取消、重开与映射。现有笔记内复制和文件导出分开处理。 |
| 12:00，事后补记 | 执行 git diff --check、全项目 Swift 语法解析、Verification/test_stage_ipa.py 和 Verification/Verify-Portable.sh。 | 差异检查、语法解析、两项打包脚本测试已过，整套测试在运行。测试用模拟包不作交付。 |
| 12:01 | 按用户最新要求暂停新功能，查原始交接、Git 历史、私库构建配置、包校验值和各阶段复核单。 | 原交接仍以旧 ZIP 为基线。先保存本页和当前代码，再追加完整范围、恢复及构建流程。 |
| 2026-12-23 12:02 | 已提交交接首版 8168027。按清单单独暂存 Build 43 改动，检查差异并建立可回退的开发快照。 | 准备核实私库权限并同步工作分支与固定交接分支。 |
| 2026-12-23 12:02 | 开发快照 c8a31bc 已分开提交，11 个源文件及配置文件。用 git push --atomic 同步两个分支，用 git ls-remote 回读。 | 工作分支与固定交接分支须指向同一提交，禁止强推。 |
