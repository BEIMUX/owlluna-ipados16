# OwlLuna 开发交接与操作日志

[ZoomNotes 调研与开发规格书原件（153 页）](iPadOS16.6-ZoomNotes-Development-Spec-ZH.pdf) · [直接下载已核验的 PDF](https://raw.githubusercontent.com/BEIMUX/owlluna-ipados16/03b0f11f68777c0257eb89997dc9a7400dc37521/iPadOS16.6-ZoomNotes-Development-Spec-ZH.pdf) · [Antigravity 与 Codex 协作指南](OwlLuna-MultiAgent-Guide-ZH.md)

[固定交接入口](https://github.com/BEIMUX/owlluna-ipados16/blob/codex/owlluna-handoff/OwlLuna-Codex-Handoff-ZH.md) · [查看最新交接快照](https://github.com/BEIMUX/owlluna-ipados16/tree/codex/owlluna-handoff) · [当前源码阶段](https://github.com/BEIMUX/owlluna-ipados16/tree/codex/ipad16-build64)

## 首先看这里

**Build 64 · Z5 · 待重新编译**　基线 40b092e，分支 codex/ipad16-build64。包含 Build 63 的侧栏与 WebKit 修正。[首次构建 f1b24fc](https://github.com/BEIMUX/owlluna-ipados16/blob/0cc0418/ci-report-53206728590.md) 在符号菜单重复视图构建标注处失败，未生成 IPA 或模拟器结果。已修正标注并用 Swift 6 独立编译菜单逻辑。未授权前不重复构建。

**Build 63 · Z4**　设置、工作台、左侧分类和 PDF 导出已接入，包含 B62-1 修复候选。[首次构建报告](https://github.com/BEIMUX/owlluna-ipados16/blob/72afdee/ci-report-53162851397.md) 在侧栏视图类型检查时失败，未生成 IPA。已拆分侧栏并修正文档排版回调，修改后本地检查通过，等待额外构建确认。

**B62-1 尚未关闭**　[专项 53026848947](https://github.com/BEIMUX/owlluna-ipados16/blob/a3050e7/ci-report-53026848947.md) 用原应用代码复现了两次异常。当前交接分支已改为先加载后同步提交，页面与笔迹合并为一次撤销，待 Xcode 及真机验证。原 IPA 未包含这次改动，重要笔记请先备份，只用副本测试双宽、留白与白板转换。

**历史 Build 62 · Z3**　从 e263009 创建 codex/ipad16-build62，已完成图层裁切修正、调色盘、页面及目录代码和本地测试，[12b79d4 设备构建通过](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52790921588)。[下载未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-62/OwlLuna-Build62-iPadOS16.6-12b79d481d85-unsigned.ipa) 已回下载验真，[模拟器报告](https://github.com/BEIMUX/owlluna-ipados16/blob/d21bf9d/ci-report-52790921588.md) 未全部通过，页面留白的笔迹回读测试中断，先用副本试用。原白板保留，网格拆分生成可继续批注的图片页。Build 61 [模拟器报告](https://github.com/BEIMUX/owlluna-ipados16/blob/435f7fb/ci-report-52769867224.md) 12 项单测、3 项界面通过。截图 08 仍有裁切，触控笔和外部文件真机验收保留。

**Build 61 进度**　[下载未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-61/OwlLuna-Build61-iPadOS16.6-d88327ac0618-unsigned.ipa) · [构建 52769867224](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52769867224)。d88327a 设备包已回下载校验通过，模拟器通过，图 08 裁切由 62 跟进，真机反馈保留。

**Build 60 当前交付**　[下载 a214ddc 未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-60/OwlLuna-Build60-iPadOS16.6-a214ddcab9db-unsigned.ipa) · [模拟器报告](https://github.com/BEIMUX/owlluna-ipados16/blob/cd89572c880ab64e967ca39d198cecb97a69a997/ci-report-52737972892.md) · [本轮截图](https://github.com/BEIMUX/owlluna-ipados16/tree/cd89572c880ab64e967ca39d198cecb97a69a997/visual-audit/build-60)

设备包 a214ddc，界面测试 0b10419，应用代码相同。单元测试 10/10、三组界面测试 3/3、核心截图 12/12，另有 5 张附图。常用栏点空白收起、钉住和解钉后顶栏、工具总表三种独立导入、编辑菜单滚动均通过。模拟器未连接真机触控笔，未实测用户的迁移文件。真机五项与 #13 保留。下一阶段为 Z2，本次未改首页右侧和录音栏。

### 本版历史排查

**导入复核 3efb793**　[系统浏览器截图](https://github.com/BEIMUX/owlluna-ipados16/blob/031cf9a/visual-audit/build-60/picker_word.png)证明点 Word 后浏览器确实显示过，但没有成功验证取消。独立单元测试记录到 UIKit 等待首次显示时紧接着收到 43 次重复展示，随后报告宿主代理已释放。原代码把展示返回时 presentingViewController 暂时为空当成失败并不断重试。修正为提交前按请求编号领取一次、保留原选择器和委托、区分等宿主与等系统窗口的超时、隔离过期回调。另两组界面测试遇到示例笔记不可点，补书架滚动和图集核验。

[Build 60 根因与验收卡](Docs/ZoomNotesParity/cards/Build60-P0五大阻塞Bug根因与强制修复方案.md) · [录屏 23 图](docs/zoomnotes-reference/ZoomNotes_产品功能与交互参考规格书.md) · [Z1 至 Z5 汇合指南](Docs/ZoomNotesParity/Z1-Z5-录屏重铸总计划与Codex汇合指南.md)

| 阻塞项 | 本版实现 | 验证状态 |
|---|---|---|
| P0-1 锁层 | 过滤当前层及回退，主面板和迷你窗统一切层。点选、多选、套索和编辑读取本页图层。 | 四页事务、隐藏层与全锁测试通过 |
| P0-2 橡皮 | 旧版一次迁移，双击默认常驻，命中才按回笔设置切换。分离可擦与可写，归一化擦除路径。 | 原生交叠擦除、升级及常驻与临时切换测试通过。触笔待真机 |
| P0-3 丢字 | 原生有色笔直接写入。低于纹理笔下限时普通笔回退原生细笔，荧光笔保持类型。去除抬笔平滑和矩阵替换。 | 工具参数、颜色、倍率测试通过，实际 0.25 磅和抬笔视觉差待真机 |
| P0-4 收起 | 监听当前窗口外按，画布触摸收起未固定卡和展开栏。 | 四侧空白、卡内、遮挡和移窗模型通过，模拟器常用栏点空白收起及图层钉住和解钉通过，首笔与拖移待真机 |
| P0-5 冻屏 | 原生串行 UIAlertController，输入、确认、取消及密码重试走同一队列。 | 模拟器五轮双弹窗、输入变化和程序收起通过。实际菜单与键盘未验 |

**复核 3330e29**　[模拟器报告](https://github.com/BEIMUX/owlluna-ipados16/blob/b46758d540ac693e898d0fd4a46d2a0898bccde0/ci-report-52620628588.md)和[日志](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52620628588/job/162833938663)显示原生单元测试 5/5，文件、截图时间标、分集标题及 Word 读写 4/4。选择器、图集、菜单三次均在首次查询 editor.more 时超时，未点击导入，核心图 2/12。59 在点 Word 后记录意外退出，原因未明。当前交接分支补了加载期间工具切换、放大窗笔宽与对象长按菜单收起，[原包](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-60/OwlLuna-Build60-iPadOS16.6-3330e29e35d2-unsigned.ipa)不含以上修正。修正版 3efb793 含三处修正、拆分首次渲染与独立选择器测试。

Build 59 [报告](https://github.com/BEIMUX/owlluna-ipados16/blob/b64252d/ci-report-52606245237.md)中四项存储和编辑菜单通过。Word 选择器用例失败，截图为系统主屏，图集仅 2/12，未查明退出原因。继续保留 W57 四项和 #13 真机验收。Z1 关闭压感使用系统等宽笔尖，限 iPadOS 17 及以上；16.6 保留原生笔压。后续先按本版证据修正，再进 Z2。

**[Build 60 未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-60/OwlLuna-Build60-iPadOS16.6-a214ddcab9db-unsigned.ipa) 修正版 [a214ddc 已二次验包，模拟器已通过](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52725254974)**　分支 `codex/ipad16-build60`，基线 e48563b，交接 e09b4f6。依据 9af4245，P0 节点 0b527d2，已接入 Z1 和回归测试。录音栏和首页右侧保持不动。真机验收前不销项。

**Build 59 已发布，待真机确认**　用户实测 Word 迁移失败、B 站时间标离图太远。另需播放记录、从分集插入索引标题。见[四项反馈](Docs/ZoomNotesParity/Feedback.md#build-57)。工作分支 `codex/ipad16-build59`，接续 5f8777a。

**不要用 Build 57 迁移笔记。** [模拟器报告](https://github.com/BEIMUX/owlluna-ipados16/blob/aa31e763fa378618e84993ead7d22d2460d1d3d1/ci-report-52581686686.md)与[原始日志](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52581686686/job/162699948564)显示，两页 PDF 插入数量不符，存储用例在 Word 步骤前中断。三项界面用例在查询“更多”时超时，未实际点击导入，图集 2/12。

### 历史基线与验证记录

[录屏对照与计划核查](Docs/ZoomNotesParity/录屏对照与计划核查.md)记录前期分支调查。现按 9af4245 的 Z1–Z5 执行。

原 R1–R5 的未完成反馈并入 Z1–Z5。右侧书架、日历、打卡、闪卡和日记不改，录音栏不改。

**文件导入 · Build 56 笔记内导入 · 第 13 项 · 已修待真机验**　打开笔记后从工具栏和插入菜单导入，另验资料库、侧栏、系统打开及旧笔记迁移。见[文件导入验收与反馈索引](Docs/ZoomNotesParity/Feedback.md)。

| 项目 | 接手状态 |
|---|---|
| 目标 | 保留 OwlLuna 视觉皮肤、原版书写手感与 iPadOS 16.6 兼容，**按 ZoomNotes 完整的功能逻辑、弹窗结构与功能位置逐项移植**（用户说的 Room Notes / Roonote / root notes 均指 ZoomNotes）。用户没有 Mac。 |
| 仓库 | [BEIMUX/owlluna-ipados16](https://github.com/BEIMUX/owlluna-ipados16)（**2026-12-23 经用户明确授权已改为公开仓库**，用于免费 GitHub Actions macOS 编译 IPA；仍严禁提交任何私密笔记、凭据或个人样本）。保留各阶段分支。 |
| 历史源码阶段 | [Build 57 四项修复和功能](Docs/ZoomNotesParity/cards/Build57-Word与视频笔记.md)，修正后为 [Build 58 源码 a496ccf](https://github.com/BEIMUX/owlluna-ipados16/commit/a496ccfc7049d4c03d04b9e9552f1f24cfc8cfd4)，系统选择器由 [Build 59 源码 e48563b](https://github.com/BEIMUX/owlluna-ipados16/commit/e48563bea2c573e22042704ae9d6d09ca9ceaf62) 接续，分支 `codex/ipad16-build59`。 |
| 上轮排查 | [图层面板修正 a214ddc](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52725254974) 已验包。[报告](https://github.com/BEIMUX/owlluna-ipados16/blob/b87910e51e056f9b053766cd985764a2bade8ebd/ci-report-52725254974.md) 单元 10/10、编辑菜单、钉住和解钉后顶栏通过。图集 11/12，Word 截图有浏览器，该次自动化未确认取消，后由 0b10419 完成复验。上一轮 [Z1 遮挡和文件窗口修正 f67d857](https://github.com/BEIMUX/owlluna-ipados16/commit/f67d857)，[模拟器报告](https://github.com/BEIMUX/owlluna-ipados16/blob/0c97926003ab9ef286cf57dd0ebfca297de4031e/ci-report-52712967454.md) 原生与存储 10/10，界面导入 7/7，编辑菜单通过，图集 7/12。该包钉住后顶栏不可达，已由 a214ddc 接替。上次 [Build 60 源码 fec67fc](https://github.com/BEIMUX/owlluna-ipados16/commit/fec67fc) · [Actions 52647698167](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52647698167)。系统选择器重复提交已修，[模拟器报告](https://github.com/BEIMUX/owlluna-ipados16/blob/ba12bea/ci-report-52650055593.md) 原生 5/5，文件与视频四项读写通过，独立窗口测试异常。界面导入 4/7，图集 4/12，编辑菜单通过。 |
| 已交付的最近安装包 | **[Build 60 未签名 IPA（iPadOS 16.6 / ARM64）](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-60/OwlLuna-Build60-iPadOS16.6-a214ddcab9db-unsigned.ipa)**，28,809,344 字节。[发布提交](https://github.com/BEIMUX/owlluna-ipados16/commit/461cc513d9a831228d3f62e7362236113fb96e62) 。SHA-256 `acf1e26727b86284d96cd160840df0c210eac325646ff639eceafea8efdc5c06`。回读直链与发布分支逐字节一致，主程序与小组件的二进制、版本、设备类型和系统下限均通过。先备份，用笔记副本自签测试。 |
| 上一版 | **[Build 59 未签名 IPA（iPadOS 16.6 / ARM64）](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-59/OwlLuna-Build59-iPadOS16.6-e48563bea2c5-unsigned.ipa)**，28,642,609 字节。[发布分支](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-59) `722ebf688fc6`。SHA-256 `4c686b5b3de3c5219b26e52eb116e11f632e41c6a939d820ff0ff086274b0e8a`。 |
| 历史安装包 | **[Build 58 未签名 IPA（iPadOS 16.6 / ARM64）](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-58/OwlLuna-Build58-iPadOS16.6-a496ccfc7049-unsigned.ipa)**，28,640,806 字节。[发布分支](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-58) `a65713fc8a2b`。SHA-256 `a6a8e9ccc374f771082293a499acb6c036e60dcfbc4e63dc9220893ce81f9bd9`。 |
| 历史，不用于迁移 | **[Build 57 未签名 IPA（iPadOS 16.6 / ARM64）](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-57/OwlLuna-Build57-iPadOS16.6-90bb3faad627-unsigned.ipa)**，28,640,764 字节。[发布分支](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-57) `84a060c836dc`。SHA-256 `bdf4eca228d133818a2513ab0733bdb860f866689c9c1a635c52ba48d0128d71`。 |
| 历史安装包 | **[Build 56 未签名 IPA（iPadOS 16.6 / ARM64）](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-56/OwlLuna-Build56-iPadOS16.6-4152691f2719-unsigned.ipa)**，28,566,355 字节。[发布分支](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-56) `593dafd129e8`。SHA-256 `80b124baf15deea142fda54f8d037c550fb623fd26f9d5e16b81a483b1b83af5`。历史版本：[Build 55](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-55)、[Build 54](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-54)、[Build 52 未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-52/OwlLuna-Build52-iPadOS16.6-fc2e1d6924fc-unsigned.ipa)、[Build 51 未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-51/OwlLuna-Build51-iPadOS16.6-0cc79398a8f7-unsigned.ipa)、[Build 50 未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-50/OwlLuna-Build50-iPadOS16.6-43c4b060904b-unsigned.ipa)、[Build 49 未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-49/OwlLuna-Build49-iPadOS16.6-1113cafeaecd-unsigned.ipa)、[Build 48 未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-48/OwlLuna-Build48-iPadOS16.6-7fb162320c9f-unsigned.ipa)。 |
| 构建 | **每个大阶段只编译一次，不补编旧版。** 日常推送不启动 macOS。后续开发从最新交接分支创建。公开仓库免费 GitHub Actions 仅在集成完成且对应构建分支的最后提交标题以 `[ipa] ` 开头时自动打包。免费 Codemagic 仅备用，不开付费。 |
| 历史反馈 | 2026-12-29，W57-1 至 W57-4。旧版 DOC 读正文保留原件，DOCX 优先保留图文。时间标按新要求贴下沿。播放历史保存到本机。标题取分集名，无分集名用视频名与集号。 |

**56 的验证进度**　Linux 测试、设备包编译、主程序及小组件读取、匿名 GitHub 直链回读与哈希校验均通过。首次 Apple Silicon 调度因平台容量不足取消，无编译步骤。随后标准 Intel 实际完成一次设备编译。

**56 的模拟器结果**　Xcode 26.3，iPad Pro 11 英寸（M4）模拟器。[CI 报告](https://github.com/BEIMUX/owlluna-ipados16/blob/11194c910b927d8471fd2bfb76817856ef7fa272/ci-report-52349704903.md)、[运行日志](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52349704903/job/161913912274)。设备包在 18:04 前后发布，整体作业最终超过 70 分钟上限被取消。模拟器 18:04:25 开始，18:46:46 进入界面测试，点击示例笔记后查找 `editor.more` 时达到 45 分钟总时限。未点击更多或导入，没有系统浏览器、取消重开、笔记包回读、菜单用例或截图通过证据。核心图 0/12。

**55 的验证进度**　全工程 Swift 语法、J 工程组、打包脚本、截图采集脚本和完整可移植测试通过。反馈台账保留 30+16 条，中文门禁核验 1622 条。第一次请求因 GitHub ARM64 机器不足，排队结束前未执行编译。标准 Intel 机器使用 Xcode 26.3 完成一次实际设备构建。Git 分支与匿名直链下载的包哈希一致，主程序和小组件的版本、架构、最低系统与中文资源均已核验。

**55 的模拟器结果**　[运行日志](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52266719832/job/161633421367)记录 iPad Pro 11 英寸（M4）模拟器通过 `testEditMenuCanOpenAndScroll`（193.946 秒）。在文件导入测试进入示例笔记后达到 1800 秒时限，未确认文件浏览器打开。截图测试尚未执行，[CI 报告](https://github.com/BEIMUX/owlluna-ipados16/blob/ci-reports/ci-report-52266719832.md)为 `INCOMPLETE`，0/12。未重打 55。后续交接分支已调整为先收图再复用测试程序，模拟器总计上限 45 分钟，完整任务上限 70 分钟。仅通过本地脚本检查，下一阶段随包验证。

**54 的验证进度（历史）** · ① 源码/语法检查：`git diff --check`、`build_version.py`（54）、全项目 `swiftc -frontend -parse`（Swift 6.2）通过；② 可移植自动化测试：`test_stage_ipa.py`（3/3）、`check_feedback.py`（30+16）、`check_chinese_ui.py`（1622 词条 0 英文漏译）、完整 `Verify-Portable.sh` 与隔离 `run_all_j.py`（7/7）通过；③ 设备 IPA 编译：GitHub Actions run `52079472741`（`macos-15-intel` / Xcode 26.3，全部步骤 `success`）及本机独立 `sha256sum -c` + `verify_release_ipa.py` 二次验真通过（主程序与小组件均为 `iOS 16.6 / ARM64 / build 54`，未签名）；④ iPad 模拟器：`macos-15-intel` 冷编译 Simulator Debug 耗时触及 900s 预算（下一阶段切换 `macos-15` Apple Silicon 提速回传）；⑤ **真机实测**：**待用户 iPadOS 16.6 真机安装验证**。

[单主线接力总纲](OwlLuna-MultiAgent-Guide-ZH.md) · [资料库与 153 页去伪存真硬规范](Docs/ZoomNotesParity/README-资料与去伪存真规范.md) · [ZoomNotes 适配规范与流程](#zoomnotes-适配最高原则与防退化工作流程antigravity--codex-强制遵守) · [30 项实机总账](#2026-12-23-build-47-真机实测-30-项问题总账与根因定位) · [最新排期](#最新排期) · [双 Agent 复核讨论](#双-agent-协作复核与讨论antigravity--codex) · [每版改动](#版本记录) · [操作日志](#操作日志)

## 当前接力棒交接卡（下一任 Agent 先读这里）

> **【2027-01-02 后续全阶段收官总调度 · 已获准推进】**：请先精读 **[Build 64 → Build 66 后续全阶段详细实施与收官总计划](Docs/ZoomNotesParity/cards/Build64-66-后续全阶段收官详细实施计划.md)**，严格按以下三棒依次闭环（每棒完成本地 7 项门禁后各授权一次 `[ipa]` 云端编译与二次验真）：
> 1. **第一棒 `Build 64`（当务之急）**：已授权对当前 `224ecbe`（含 `B62-1` 修复、`Z4` 与 `Z5`）触发 `[ipa] Build 64` 云端真编译，产出 `ipa-build-64` 安装包并确认模拟器 `testPageExtentAndInkRoundTrip`（`B62-1`）、CSV/Word/GoodNotes 导入回读及图集全绿；
> 2. **第二棒 `Build 65`（深水区清零）**：将残余空开关（触控笔悬停颜色尺寸、5 项非画笔工具触控笔分工、画笔自动拉直/箭头线/连接形状、顶栏 0–9 快捷槽位自定义绑定、剩余面板 `ZNPanelFooter`）100% 接入实效，升级 GoodNotes `.events` 二进制真实页序还原与 PDF 导出可搜索识别文本层，并将模拟器视觉走查扩充至 **25 张中文高清真图**（补齐 Z2–Z5 八个新界面截图）；
> 3. **第三棒 `Build 66`（终验封板）**：视频浮窗 `#1–#10` + `W57-1..4` 端到端联调、拆分超大 `var body`（如 `OwlExtras.swift` 326 行 `body`）、多图大笔记压测与 30 项历史总账候选封板。

### Build 64 · Z5 复核顺序

**当前状态**　首次构建错误（`OwlInsertTools.swift:1138` 重复 `@ViewBuilder`）已在 `224ecbe` 修正并通过本地全套门禁；现已获准发起 `[ipa] Build 64` 云端真编译与模拟器全项复验。

1. 先核查下方最新构建日志，分别报告设备包、存储、图集和实机，不按工作流颜色销账。未获准不补编 Build 63 或重编本版。B62-1 必须看到页面伸展及图文笔迹两项通过，核对 Z4 的 CSV、Word、PDF 与设置。
2. 对照图 13 选择矩形调四角、倾斜和半径，验证预览、笔记重开、撤销与导出。动态日程限设备本人关联后显示，按标题或备注关键词筛选，提醒限有截止日期的未完成项目。检查仅写、拒绝、跨日、日历移除、撤权与重开。只保存筛选配置，不将查询正文写入文件。
3. 对照图 14、22 建立三级符号集，尝试循环移动、删除中间级、快捷栏盖章和批量放置。验证含笔迹符号拖到旋转形状内，锁定或隐藏的形状跳过。缩小大图复用「图片最长边」设置。
4. 视频 #1–10、W57-2..4 按本地、内置、B 站和 YouTube 分开复验。未点入只移动，点入后测进度与音量，四角缩放不换集，截图须可读、时间标在下方相距 2 点、重开能跳播。受限来源只有时间点不得判截图通过。另验历史、分集和目录标题。W57-1 单独复验 Word 迁移。
5. #11–15、22–24、27 验画笔、图层、橡皮、取色和导入。#16–21、25–26、29–30 按横竖屏核对顶栏、更多、自定义、常用、符号面板和手势。#28 验 PDF、目录、视频链接与导出。保留原首页和录音栏。后续按未通过项修复，以用户真机反馈为准。

### Build 63 · Z4 复核顺序

**首次构建 3079e39 未通过**　Xcode 26.3 在 LibrarySidebar.swift 的 body 报类型检查超时。后续将列表分区、文件夹行和弹窗独立声明，限制移动作用于行，排序直接接在 ForEach 上。另据完整编译日志，OwlDocumentImport.swift 第 219 行误用无返回值重载，现以显式回调传递页面信息，新增 testZ4WebKitReaderReturnsCSVPages。下一次构建还要检查 Word 原文件与末段、图文排版、CSV 回读和本页插入。未获准前不重复触发构建。

基线 a653dc0，工作分支 codex/ipad16-build63。保持原首页右侧、录音栏和笔迹引擎。参考 docs/zoomnotes-reference 中图 01 至 05、22、23。本版沿用原手势、可用工具和文件选择器，未添加第三方网盘登录。

1. 首先看 B62-1 的 testPageExtentAndInkRoundTrip、testExtentWithUpdatedInkHashAndText。必须有两项通过和 OWL_EXTENT=done，不能只看设备包成功。重要笔记先复制后实测。
2. 打开设置，宽屏左右并排，窄屏分类菜单。用「分辨率」「识别」「手势」搜索分类，切换基本和一切。导入超大图片测试 2048 默认值，重开验证自定义限制。老图片不改。
3. 工作台在名称旁进入详情。上课、绘图、阅读、批注四种预设，旧配置可以补加批注。选父、子文件夹，切换笔记检查最近一级的绑定优先。顶栏、调色栏、全屏栏、页面栏、文本栏、常用底栏分别隐藏按钮后重开。更多、图层和退出全屏保留。常用底栏仅过滤已添加到常用集合的命令。
4. 左侧搜索折叠文件夹的后代，清空后恢复。长按标签改颜色，点标签筛选，点名称、修改、创建或大小，再点一次反转。检查右侧卡片与原版保持一致。
5. 导出 PDF 对照仅笔迹和实边墨迹，勾选展开子文档，再查格线、标签、可搜索文字、日历、裁切、白板网格与排除图层。网格按原纸张拆分，每块白板最多 100 页。手动按图层选择，自动备份按名字批量排除。新加 testZ4ImageDecodeAndPDFOptions 用 PDFKit 回读。检查目标文件夹权限，工程文件、PDF 和双格式分别试验。只清理已登记的本笔记同格式历史，旧备份不自动清除。
6. 上述均保留 iPad 真机验收。下一阶段按总计划 Z5 推进，已有的导入、视频、画笔反馈继续保留。

**下一步先复验页面留白与笔迹往返。** 设备包 12b79d4，专项 8ea172e 仅改测试和流程。两次运行都在 apply 到 check 之间中断，尚未进入撤销、持久化和回读。栈在 Swift 并发运行时和 XCTest，不能据此断言特定源码行是根因。其余 7 项存储测试通过，原截图和设备包未替换。

**待验证的改动**　对照 NotebookDocument.applyExtent、installExtent 与 PaperDrawer.run。已加载时不重复读取。未加载时先读取，再检查页面内容、尺寸和受损标记。加载和保存可能回填笔迹校验值，比较页面时仅忽略这个字段，写入时保留最新值。同步写入页面与笔迹，登记一次撤销，结束分组前命名。撤销和重做都要保持对象、原底图和笔迹对齐，不能影响相邻页。

**本地复核**　可移植套件通过。使用坐标样本和模拟撤销栈运行实际页面变更方法，100 轮撤销重做、白板往返、校验值更新和拒绝过期请求均通过。原生新增 testExtentWithUpdatedInkHashAndText，覆盖真实保存后变更、文本与笔迹对齐、白板往返及相邻页，仍需 Xcode 运行。

**验证条件**　下一次获准使用模拟器时，核对 testPageExtentAndInkRoundTrip 的 applied、check、undo、redo、flush、manifest、ink、done 及 XCTest 通过记录，检查无进程重启。若单独复核，提交前缀为 [sim] B62-1 加空格，先独立再按存储组顺序测试。每阶段一次编译的约定不变，不自动追加构建。正式设备构建包含存储组；即使 Actions 总结成功，仍须核对分项报告。

### Build 62 复测顺序

1. 先回归 B61-1、B61-2。在 iPad 上依次以 0.15、0.25、0.5、0.8、1.5 磅写字，检查落笔、抬笔、缩放、重开。首页和笔记内分别从实际文件提供方选中 PDF、DOCX、图片及 GoodNotes 样本，确认生成页面，重开仍在。自动测试注入文件委托回调，不能代替这一步。
2. B61-3 在单层、多层、搜索、编辑模式和不同系统字号检查工具行、末行不透明度与背景设置。工具总表和触控笔面板滚动到底，检查最后一项可见并可点。
3. 对照录屏图 16。在相册复制图片，在笔颜色面板的色盘页点加号，从剪贴板新建、命名保存，再试追加、吸管、搜索、拖动顺序、停靠并重开。切换通道、色轮、小数、混色，检查最近色与笔色。
4. 对照录屏图 17。在含 PDF、手写和文本的副本从左侧齿轮设置单页双宽、左右各 25%、上下各 10%。切换边界，核对底图与批注相对位置、相邻页、撤销和重开。切成白板，在四角跨格写字，选纸张后拆页。检查页序、拼接、隐藏层、原板保留和撤销。拆分页为可批注的图片底图，原始对象在白板上编辑。一次以 100 格为上限。
5. 打开左侧目录，用右侧手柄将文本和视频分集标题拖到另一个条目上。试三层嵌套、折叠、整组移动、拖回最外层、拒绝自嵌套、删除父条目、撤销、改正文标题、重开并跳转。原 PDF 书签仍单独保留。

以上真机项未销项。Z4 仍为设置、工作台、导出和首页左侧，录音栏和首页右侧保持现状。

**Build 61 接棒进度**　基线 7c67986，首段 cbd9f0f，当前 codex/ipad16-build61。B61-1 八倍画布原生墨迹，B61-2 同窗文件选择与 GoodNotes 归档底图，B61-3 图层卡和共用底栏已修改。Z2 覆盖橡皮、指定图层、合集栏、对齐与仅底图。七项本地检查通过。继续看文末构建记录，未获用户真机确认前不得关闭反馈。以下 Build 60 卡片保留供核对基线。

**[Build 60 未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-60/OwlLuna-Build60-iPadOS16.6-a214ddcab9db-unsigned.ipa) 修正版 [a214ddc 已完成双 Agent 独立二次验包与 17 张模拟器高清截图全绿复核](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52725254974)**　应用源码 `a214ddc`（界面测试复验 `0b10419`），已根治 `P0-1` 至 `P0-5` 五大真机阻塞并落地阶段 Z1 录屏真图壳层（见[五项台账](Docs/ZoomNotesParity/Feedback.md#build-60)，待用户真机确认前不提前销项）。**下一棒正式进入 `Build 61（阶段 Z2）`**，详见 **[Build 61 · 阶段 Z2 实施与验收规格卡](Docs/ZoomNotesParity/cards/Build61-Z2书写图层路由与统一合集Dock.md)**。

> 协作模式：**实机录屏 23 图基准五阶段推进（Z1–Z5）**（同一时刻仅 1 个 Agent 修改仓库；日常小步提交不带 `[ipa] `，整阶段完成以 `[ipa] ` 前缀提交触发一次编译）。

| 交接项 | 当前状态 |
|---|---|
| 1. 当前源码基准与最新交接分支 | `origin/codex/owlluna-handoff`（含 [Build 60 应用源码 a214ddc](https://github.com/BEIMUX/owlluna-ipados16/commit/a214ddcab9db) 与 [模拟器全绿复验 0b10419](https://github.com/BEIMUX/owlluna-ipados16/commit/0b10419)）。新建 `codex/ipad16-build61` 由此继续。 |
| 2. 上一阶段已完成项 | **Build 60（P0 五大阻塞根治 + 阶段 Z1）**：锁定层禁选、常驻压感橡皮与 `canErase` 解耦、原生有色直出书写（禁 `color: .clear` 与抬笔替换）、窗口外按与落笔收起未固定卡、`OwlSystemAlertPresenter` 原生串行 `UIAlertController`、录屏 Z1 多级工具栏/迷你图层窗/触控笔面板/左下页条/11 类工具与全量指令树（模拟器 10/10 单元、3/3 界面、17 张图全过）。 |
| 3. 已封板勿动模块 | `Verify-Build60.py` 锁死的五大 P0 契约、Build 55–59 单一选区与编辑菜单六文件拆解、同窗口原生 `UIDocumentPicker`（PDF/图片/Word 独立导入）、视频浮窗隔离及 `W57-1..4`、原有笔记包兼容层与 `OwlFormulaNode.swift`、`check_chinese_ui.py` 100% 中文门禁。 |
| 4. 下一阶段唯一目标 | **Build 61（最高优修复 Build 60 三项真机实测问题 `B61-1..3` + 阶段 Z2）**：严格按 **[Build61-Z2书写图层路由与统一合集Dock.md](Docs/ZoomNotesParity/cards/Build61-Z2书写图层路由与统一合集Dock.md)** 先彻底根治用户刚实测出的 3 项真机问题：① **`B61-1` 极细笔突破原生下限**：画布采用固定超采样高精度坐标系使 `0.15pt..1.0pt` 原生连续变细（严禁退回透明假丝带）；② **`B61-2` 首页与笔记内导入全线打通 + GoodNotes 导入**：彻底删除首页残留的 4 个 SwiftUI `.fileImporter`，修复 `OwlFilePresentation` 误拔 `picker.delegate` 与 `asCopy: false` 跨沙盒失效，全 App 统一走长生命周期控制器级 `UIDocumentPickerViewController(..., asCopy: true)` 并新增 `.goodnotes` 笔记包导入；③ **`B61-3` UI 空白与叠压清理**：消除 `08_layers_popover.png` 图层面板上方 ~110pt 大片空白及 `08c`/`06` 底栏叠压；随后同版完成阶段 Z2（橡皮 5 项过滤、画笔/文本按图层名跨本路由、统一合集 `Dock` `→N` 轮换、选区吸附与仅底图抓图）。 |
| 5. 中途断点说明 | 无未完断点，工作树干净，Build 60 已完整收口；下一棒直接从 `codex/owlluna-handoff` 创建 `codex/ipad16-build61` 开工。 |
| 6. 已确认边界（最高红线） | **① 录音栏保持现在的显示与交互方式不变，严禁改成录屏图 21 的顶部全宽录音时间轴；② 保留 OwlLuna 首页右侧书架、日历、打卡、闪卡、日记不删不改（仅在 Z4 升级左侧多级文件夹树、彩色标签与四维排序）；③ 保留 `Tokens.swift` 配色与原版顺滑笔感、隐藏未锁层可写、100% 自然地道中文（零英文/零生硬机翻）。** |

## 如果此刻中断

1. 在有权限的 GitHub 账号下查看固定交接入口和工作分支。先查 `git status`、`git log` 与远端分支。若当前已有未提交文件，先保留并对照差异。不要用 `main`、Build 19 或旧 ZIP 覆盖已推进的源码。
2. 从 `codex/owlluna-handoff` 读取最新卡片和日志，核实与最近已出包源码的提交关系。以首页已核实的版本为准，核对 GitHub Actions 和 `ipa-build-XX`，避免重复出包。
3. 先续写本文操作日志，再接续未完成步骤。每项操作记下时间、目标、文件或命令、结果、下一项，失败与重试也记录。每个可恢复节点提交并推送分支，核对远端提交号。写日志不写入密钥、个人笔记、临时下载地址或账号会话。
4. 接续开发**必须先读下方三大章节**（适配原则与工作流程、30 项实机总账、最新排期），严格按状态表销账，绝不偏离用户最新要求。

## ZoomNotes 适配最高原则与防退化工作流程（Antigravity & Codex 强制遵守）

### 一、产品适配五条铁律（彻底纠偏）
1. **结构按 ZoomNotes，皮肤按 OwlLuna（最高准则）**：
   - **ZoomNotes 决定**：功能完整逻辑、弹窗内部结构、中间展示区域、设置项全集、交互操作方式、主要功能入口位置（如图层在右侧、常用功能在下方工具区、符号库完整分组网格与管理区、导出弹窗完整多维度设置项）。
   - **OwlLuna 决定**：底图/底色（`Color.board` / `Color.paper` / `Color.well`）、配色体系、字体层级、圆角与顶部标题栏视觉样式，以及原版自带笔刷和橡皮的自然手写手感。
   - **严禁反模式**：不得以“保持 OwlLuna 简洁风格”为借口把 ZoomNotes 功能阉割成两三个简陋按钮（如把导出简化为“当前页/整本”，或把符号库做成极简列表）。
2. **单次触达即对标 ZoomNotes，严禁二次返工（核心工作法）**：
   - **每改一个界面或修一个问题，必须在当次改动中直接对齐 ZoomNotes 的操作逻辑、功能设置与面板结构**，一次改到位。
   - 同一模块结合其依赖验收。Build 48 完成弹窗容器、导入和导出，Build 49 接入画笔和图层，Build 51 接入符号库。
3. **用户最新真机反馈高于一切旧文档**：
   - 优先级固定为：**用户最新实机反馈 > 本交接文档最新规范 > 旧 153 页规格书 > 历史代码**。
   - 特别声明：用户已明确要求**第 22 条（隐藏图层允许设为当前图层，并可正常添加对象与书写；仅锁定才阻止修改）**、**第 11 条（删掉多余新增笔刷，还原原 fork 自带笔刷并降低宽度下限）**、**第 9 条（YouTube 直接默认使用 YouTube 播放器不经内置二次跳转）**。双方后续均须严格执行，不得再按旧规格书改回。
4. **禁止“越改越回去”的四大工程红线**：
   - **iPadOS 16.6 SwiftUI 弹窗红线**：严禁在同一帧内同时关闭一个 popover/menu/sheet 并打开另一个 `fileImporter`/`photosPicker`/`sheet`/`fullScreenCover`（UIKit 会静默丢弃新弹窗，导致导入、插图、导出集体失灵）。必须先完成前一个弹窗关闭，再经统一调度队列延迟/或由稳定顶层容器（或 UIKit `UIViewController` 桥接）弹出。
   - **原版书写与橡皮红线**：改动笔刷或橡皮前必须对照原始基线（`fd0cf76` Build 19），禁止破坏原版压感大小、实时橡皮光标圆圈、禁止在抬笔瞬间篡改笔画宽度或质感造成“书写时与写完后突变”。
   - **触控与布局红线**：所有功能按钮最小触控热区 ≥ 44×44pt 并加 `.contentShape(Rectangle())`；严禁顶部标题/图标被裁切、角落多图标重叠、或透明覆盖层吃掉点击事件（如右上角 `...` 按钮）。
   - **视频浮窗隔离红线**：未点入控制态前，手指拖动浮窗**只允许移动浮窗**，严禁穿透或误触发音量/亮度/进度调节，且不显示底部进度条；四角缩放手势必须独占拦截，严禁穿透到网页误触切集。
5. **合规与边界红线**：
   - YouTube 播放优化仅使用官方支持参数、合法播放器铺满/裁剪与正常会话能力；若服务端对特定视频或 IP 施加人机验证或版权禁止嵌入，必须如实说明并提示，不做任何反机器人/CAPTCHA 违规绕过。

### 二、双 Agent 标准化六步工作流程（每个 Build 阶段强制执行）
1. **第一步 · ZoomNotes 界面结构核对与查账开工**：
   - 开工前必须先列出本阶段每个目标界面在 **ZoomNotes 中的真实分区结构、设置项全集与每步点击响应**（对照 ZoomNotes 手册/67 项规格附册与用户要求）；**凡有不确定的交互细节先向用户简短确认，严禁 Agent 闭门造车自创简陋面板**。
   - 检查文件边界，确保本阶段涉及的界面及上下游依赖一次全部纳入、后续阶段不再回头改同一批文件；在文末日志登记 UTC 时间与方案，新建 `codex/ipad16-buildXX`。
2. **第二步 · 历史基线溯源 + 架构级一次改透**：
   - 涉及原版能力回归（橡皮擦、自带笔刷、双击手势、导入/插图/导出）先对照原始基线（`fd0cf76`）查明破坏点，恢复原版可靠机制后再无侵入叠加新需求。
   - 涉及 iPadOS 16.6 选择器/弹窗（导入、插图、导出、编辑菜单子面板）统一走**顶层串行弹窗调度器**（等待旧 Menu/Popover 收起完成再触发新呈现），根治同帧抢占被吞。
3. **第三步 · 防“假绿灯”的真机契约测试**：
   - 除纯 Foundation 算法单测外，针对曾出现“测试全绿但真机失效”的痛点补强契约断言：① 弹窗调度状态机测试（验证菜单未收起时请求排队不丢失）；② 实时书写 `PKInkingTool` 与落盘 `PKStroke` 宽度/参数一致性测试（防止抬笔跳变）；③ 顶栏按钮最小 44×44pt 热区与布局不重叠源码契约测试；全部接入 `Verify-Portable.sh`。
4. **第四步 · 本地全套验证**：必须全部通过 `git diff --check`、全仓 `swiftc -frontend -parse`、`python3 -B Verification/test_stage_ipa.py`、`bash Verification/Verify-Portable.sh`、`python3 Verification/run_all_j.py`（严格区分 Linux 跳过模拟器的边界）。
5. **第五步 · 公开 Actions 真实编译 + 本机二次验真**：推送 `codex/ipad16-buildXX` 触发 `.github/workflows/build.yml`（默认 `macos-15-intel`），监控直至全部步骤 `success` 发布至 `ipa-build-XX`；本机独立拉取 `ipa-build-XX` 原始字节跑通 `sha256sum -c SHA256.txt` 与 `python3 Verification/verify_release_ipa.py "$IPA" "$BUILD"`。
6. **第六步 · 销账交接与真机交付**：在下方 30 项总账中将本阶段条目更新为 `已修待真机验`（绝不提前标为真机通过），把改动依据、关键取舍与待讨论点写入交接文档并推送 `codex/owlluna-handoff`；向用户输出**中文改动说明 + 真实 IPA 下载链接 + 对应的精简真机复测步骤**，收集实机反馈后再闭环或纠偏。

## 2026-12-23 Build 47 真机实测 30 项问题总账与根因定位

> 状态定义：`待修` → `开发中` → `已修待真机验` → `真机已通过`（仅在用户实机确认后方可标为真机已通过）。
> 新排期覆盖全部 30 个原编号。阶段调整不改变用户描述或验收状态。更早要求及本次新增范围见[文件导入验收与反馈索引](Docs/ZoomNotesParity/Feedback.md)。

| 编号 | 分类 | 用户实机问题与明确要求 | 源码定位 / 待验原因 | 目标版本 | 状态 |
|---:|---|---|---|---|---|
| 1 | 视频截图 | B 站已可截带字幕图，但附着的时间点掉进了截图**内部**遮挡画面；必须还原到截图**左上角外侧（不遮挡）并吸附联动** | **Build 57 新反馈 W57-2 优先，改到图下方 2 点**。旧记录 Build 50（`43c4b06`）已在 `OwlVideoItemPairs.swift` 将 `labelCenter` 改为左上角外侧正上方（`corner.y - 2 - label.height / 2`）并在 `EditorSession.swift` 预留上方高度，拖移/缩放/裁切保持吸附联动 | Build 50 | 已修待真机验 |
| 2 | B 站浮窗 | 左上角现有 3 个图标且重叠难辨，改为**只留 1 个「网页打开」图标**；右下角用**「切换播放器」替换无效的「字幕」按钮**（除非真能直接控 B 站字幕）；并适配**小窗也能看到和操作 B 站控制按钮**（不必先放大） | Build 50（`43c4b06`）在 `OwlVideoPlayer.swift` 将 B 站顶栏精简为仅留 1 个「在 B 站打开」图标、底栏右侧用「切换播放器」替代无效「字幕」按钮，并下调小窗最小尺寸阈值 | Build 50 | 已修待真机验 |
| 3 | B 站手势 | 未点入控制态时手指拖动浮窗虽然能移动，但**仍会误触发音量调节**（尤其 B 站原站播放器下）；必须做到未点入前拖动**只能移动浮窗**，绝不触发音量/亮度/进度 | Build 50（`43c4b06`）在 `HostedPublicPlayer.updateUIView` 中于 `!controlsVisible` 时彻底禁用 `WKWebView.isUserInteractionEnabled`，未点入态拖动 100% 仅移动浮窗 | Build 50 | 已修待真机验 |
| 4 | B 站去重 | B 站播放器拖动进度条显示**两个进度条**、调音量显示**两个音量提示**（与 B 站原站重叠）；在 B 站原生播放器下应协调去重，优先使用原站原生显示/控制 | Build 50（`43c4b06`）在 B 站原站/外链播放器模式下隐藏 OwlLuna 自绘底部进度条，并在 `handlePicturePan` 抑制重复的 seek/volume HUD | Build 50 | 已修待真机验 |
| 5 | B 站缩放 | B 站播放器拖动**四个角放大缩小时常无反应，或误触发自动切换集数**；必须稳定缩放绝不穿透切集 | Build 50（`43c4b06`）在 `OwlVideoCorners.swift` 增加 `0.001` 命中底色与 `contains` 排斥区、`OwlVideoPlayer.swift` 升级 `.highPriorityGesture` 并在画面手势驱动器排斥四角热区 | Build 50 | 已修待真机验 |
| 6 | 视频截图 | 视频截图需**记住用户上一次调整过的截图大小**作为下次默认大小（首次沿用当前默认，按画面比例适配） | Build 50（`43c4b06`）新增 `OwlVideoItemPairs.rememberScreenshotWidth`/`fittedScreenshotSize`，在 `PageStack.swift` 缩放与裁切完成时持久化宽度并于 `EditorSession.swift` 复用 | Build 50 | 已修待真机验 |
| 7 | 视频浮窗 | **未点入控制态前绝不显示底部进度条**，只需要下面这一行控制按钮 | Build 50（`43c4b06`）将 `progressVisible` 严格绑定 `controlsVisible`，未点入控制态前仅显示底部按钮行 | Build 50 | 已修待真机验 |
| 8 | YouTube | YouTube 仍提示“禁止外部播放”并跳网页要求登录验证非机器人；且网页版登录后无法铺满浮窗、露出整张网页和大量无关控件极易误触；要求像 B 站那样纯净铺满播放器画面（合规前提下排查嵌入与全屏铺满，平台级人机验证如实说明） | Build 50（`43c4b06`）在 `OwlVideoPlayer.swift` 新增 `applyYouTubeViewportFraming` 铺满 `#movie_player`/`ytm-player` 并隐藏周边干扰；遇登录或人机验证自动退出铺满并如实提示（不做违规绕过） | Build 50 | 已修待真机验 |
| 9 | YouTube | YouTube **不要先走内置播放器再二次跳转**，直接**默认使用 YouTube 播放器** | Build 50（`43c4b06`）将 `youtubeRoute` 默认改为 `.watch` 且优先解析 `videoID` 直连官方播放页，不再先经内置 iframe 二次跳转 | Build 50 | 已修待真机验 |
| 10 | YouTube | YouTube 截图目前无法截到视频画面，退化为只记录时间点；要求像 B 站一样正常截取视频画面（及可见字幕） | Build 50（`43c4b06`）在 `captureFrame` 的 YouTube 分支接入同源 `webCaptureSample()`（含 `.ytp-caption-segment` 字幕）并补充 `webSnapshotCapture` 播放器裁切选择器 | Build 50 | 已修待真机验 |
| 11 | 笔刷 | 删掉多余的新增笔刷，**完全改回原 fork 软件（原版 OwlLuna）自带的笔刷**；同时**放低笔宽下限**，支持比原自带下限更细的笔宽 | Build 49（`1113caf`）已在 `PenOptions.swift` 恢复原分叉 `PenRoll` 原生画笔选择器，`ToolPreset.swift` 保持放低的最细下限并兼容旧自定义笔种解码 | Build 49 | 已修待真机验 |
| 12 | 笔刷手感 | 从最细到更粗全宽度调整均须保持原版笔刷正常效果，不因调细篡改效果；**严禁书写中是一个宽度/效果、抬笔后突然跳变成另一种宽度/效果**，做到无缝一致 | Build 49（`1113caf`）将 `ToolPreset.isFine` 严格收窄为仅低于系统下限时启用，`fineLanded` 保留原始笔触点尺寸按相似变换等比缩放，消除原生与细笔抬笔跳变 | Build 49 | 已修待真机验 |
| 13 | 导入回归 | **导入功能实机依旧无法导入**（点击无法正常导入文件）。Build 30 已明确为打开笔记后的工具栏或插入菜单，Build 47 再次反馈。另验资料库和系统入口 | Build 47 固定等待后可能丢请求。Build 48（`7fb1623`）已改为 `queuePageFile` → `OwlPresenter` → `receiveFile` 并合入资料库导入串行调度与 `ShelfView.dialogs` 修复，已过 Xcode 编译，待真机验证。见 [文件导入验收与反馈索引](Docs/ZoomNotesParity/Feedback.md) | Build 48 | 已修待真机验 |
| 14 | 图层 UI | 图层面板**上方有很大一块异常空白**，需去除多余空白恢复紧凑布局 | Build 49（`1113caf`）已将 `OwlLayersPanel` 改用 `PanelChrome` 紧凑外壳与受限列表高度，消除顶部大块空白并支持拖动/固定 | Build 49 | 已修待真机验 |
| 15 | 画笔图层 | 参照 ZoomNotes 原生功能，在**画笔设置中增加「指定图层」设置**（跟随当前图层或绑定指定图层，用该笔书写自动写入目标层，含隐藏层） | Build 49（`1113caf`）在 `ToolPreset` 新增 `assignedLayerID`、`PenOptions` 新增「指定图层」菜单并贯通 `PageStack`/`NotebookDocument`/`OwlLayers.reconciled` 落笔归层 | Build 49 | 已修待真机验 |
| 16 | 布局对齐 | 保持 OwlLuna 风格，但**功能位置按 ZoomNotes 排布**——明确将**图层入口移至右侧**（不要放在左边），并核对顶栏主功能入口位置 | `EditorView.swift`、`OwlCollectionStrips.swift`、`ToolTray.swift` 已在 Build 48（`7fb1623`）一次摆正 | Build 48 | 已修待真机验 |
| 17 | 横竖屏 | 竖屏/横屏切换空间不足时，应**优先隐藏中间的笔记本名称（标题）**，而**不要把左侧的功能按钮隐藏掉** | `EditorView.swift` 顶栏窄幅策略已在 Build 48（`7fb1623`）改为优先隐藏标题、保留左侧按钮 | Build 48 | 已修待真机验 |
| 18 | 顶栏触控 | **右侧三个点（`...`）设置/更多按钮极不灵敏**，经常点不到或无反应 | `EditorView.swift`、`OwlChromeMetrics.swift` 已在 Build 48（`7fb1623`）扩至 ≥44pt 热区并清理遮挡 | Build 48 | 已修待真机验 |
| 19 | 常用功能 | 常用功能集合**每项单独占一整行，列表过长**；改为紧凑排布（多列网格/紧凑流式） | `OwlFavorites.swift` 已在 Build 48（`7fb1623`）改为自适应紧凑网格 | Build 48 | 已修待真机验 |
| 20 | 常用功能 | 常用功能集合**不应放在右上角**，应移至**下方工具区** | `EditorView.swift`、`OwlFavorites.swift` 已在 Build 48（`7fb1623`）移至底部可停靠展开 | Build 48 | 已修待真机验 |
| 21 | 自定义工具 | 自定义工具面板里的**「固定工具」目前每项占一整行**，必须改成与下方「撤销、视图、书写…」等分类**一致的紧凑格状排版** | `ShortcutOptions.swift` 已在 Build 48（`7fb1623`）统一为紧凑分类格 | Build 48 | 已修待真机验 |
| 22 | 图层规则 | **隐藏的图层也应允许设为当前图层，并可正常添加对象和书写**，不应受隐藏状态限制（仅锁定限制修改） | Build 49（`1113caf`）已在 `OwlLayerLogic`、`OwlLayers.reconciled`、`PageStack` 拆分锁定与显隐，隐藏未锁层可设为当前并正常写入，仅锁定阻断 | Build 49 | 已修待真机验 |
| 23 | 调色板 | 调色板「从图片提取」**提取颜色不全**（漏掉图片中实际存在的颜色），需提升全图取色准确度与完整度；且「图标 + 从图片提取」折成两行难看，**去掉文字只留图标** | Build 49（`1113caf`）升级 `OwlEyedropper.dominantColours` 至 96×96 / 16 步精细色桶 + 面积主色与高饱和点缀色双阶段提取（12 色），并将 `OwlPenPaletteViews` 按钮改为纯图标 | Build 49 | 已修待真机验 |
| 24 | 橡皮回归 | **原版好用的橡皮擦被改坏**：压感变大变小没了、无法控制大小、擦除时不显示橡皮圆圈光标；必须还原原版正常橡皮体验，仅无侵入保留“抬笔回到上一支笔” | Build 49（`1113caf`）恢复默认局部压感橡皮（24pt 初值）、修复 `OwlPressureProfile.input` 首帧 `force == 0` 退化、为 `pressureRing` 增加最小 6pt 可见圆环并无侵入保留 `returnToPen` | Build 49 | 已修待真机验 |
| 25 | 自定义工具 | **「自定义工具」弹窗顶部被裁切**，图标和「自定义工具」四个字上半部分看不见 | `PanelPresenter.swift`、`ShortcutOptions.swift` 已在 Build 48（`7fb1623`）落地 44pt 独立顶栏与可用高度约束 | Build 48 | 已修待真机验 |
| 26 | 核心原则 | **多个功能弹窗（特别是符号库）未按 ZoomNotes 结构和逻辑移植**；每触达一个界面就直接按 **ZoomNotes 弹窗内容结构、展示区域、操作逻辑 + OwlLuna 视觉配色皮肤**一步到位重构 | 导出由 #28 在 Build 48 一步重做；符号库及插入/页面/表格/形状等核心弹窗已在 Build 51（`0cc7939`）按 4A–4D 集中重做并出包验真 | Build 51 | 已修待真机验 |
| 27 | 插图回归 | **插入图片功能彻底失效，点击没有任何反应** | Build 48（`7fb1623`）已将相册、相机与扫描全部接入 `OwlPresenter` 串行排队并按原页 ID 落页，待真机核验 | Build 48 | 已修待真机验 |
| 28 | 导出重构 | **导出点击无反应/无法导出**，且现在 `EditorView.swift:2270` 仅简陋分为 `This Page` / 整本；**直接在 Build 48 结合顶栏弹窗调度一步重构为完整 ZoomNotes 多设置项导出面板** | `EditorView.swift`、`ExportChoices.swift`、`ExportJob.swift`、`ExportSheet.swift`、`NotebookExporter.swift`、`OwlExportPlan.swift` 已在 Build 48（`7fb1623`）接入完整导出设置与串行调度，待真机核验（ZND 写出仍单列缺口） | Build 48 | 已修待真机验 |
| 29 | 缩放 UI | **取消缩放时上方弹出的「缩放」界面及「缩放」字样显示** | `ToolTray.swift` 已在 Build 48（`7fb1623`）移除缩放提示条 | Build 48 | 已修待真机验 |
| 30 | 画布手势 | 期望双击按 ZoomNotes 逻辑**回到有内容的区域**，且首页设置了**双指双击屏幕**；但目前双击要么无反应、要么**误呼出文字输入和键盘** | Build 49（`1113caf`）移除 `doubleTappedPage` 与旧 `twoFingerDoubleTap` 空白处强弹键盘逻辑，实现 `fitContentOrPage()` 适配内容区并在设置页新增「双指双击」手势项 | Build 49 | 已修待真机验 |

## 最新排期

| 实机录屏重铸阶段 | 核心范围与规格卡 | 当前状态 |
|---|---|---|
| **Z1 + 五大 P0 · Build 60** | [五大 P0 根因与修复](Docs/ZoomNotesParity/cards/Build60-P0五大阻塞Bug根因与强制修复方案.md) + [录屏 Z1 多级壳层、迷你图层窗、触控笔面板与全量指令树](Docs/ZoomNotesParity/Z1-Z5-录屏重铸总计划与Codex汇合指南.md) | [IPA 461cc51](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-60/OwlLuna-Build60-iPadOS16.6-a214ddcab9db-unsigned.ipa) 双 Agent 二次验真通过，[模拟器 cd89572](https://github.com/BEIMUX/owlluna-ipados16/blob/cd89572c880ab64e967ca39d198cecb97a69a997/ci-report-52737972892.md) 10/10 单元 + 3/3 界面 + 17 图全过，待真机验收 |
| **Z2 · Build 61** | **[Build 61 · Z2 实施与验收规格卡](Docs/ZoomNotesParity/cards/Build61-Z2书写图层路由与统一合集Dock.md)**：修复 `08c`/`06` 两处底栏叠压、橡皮 5 项按笔型精细过滤与可选擦对象、画笔/文本按图层名称跨本自动归层+缺失自动/一键建层、统一合集 `Dock` 条（`→N` 免弹窗轮换+JSON 导入导出）、选区对齐吸附虚线与局部抓图「仅底图」 | d88327a 已出包，真机待验 |
| **Z3 · Build 62** | 五合一调色盘 + 剪贴板图片聚类建命名色盘并停靠；单页双倍宽 / 四边百分比外扩留白虚线 / 单页无限白板及网格拆页；大纲拖拽父子嵌套多级目录树（对标图 `16`、`17`） | 12b79d4 已出包，B62-1 修复候选待原生复验 |
| **Z4 · Build 63** | 居中双栏 9 类主设置大卡片 + 搜索 + `基本\|一切`；工作台按功能与 6 大界面区域逐按钮显隐；9 项精细 PDF 导出（含排除指定图层）与导入图片 2048 限幅；**首页仅升级左侧多级文件夹树、彩色标签条与四维排序（右侧书架/日历/打卡/闪卡/日记不改）**（对标图 `01`–`05`、`22`、`23`） | `40b092e` 已拆分侧栏与修复 WebKit 回调，并入 Build 64 统一出包复验 |
| **Z5 · Build 64（当前第一棒）** | **[Build 64–66 收官总计划](Docs/ZoomNotesParity/cards/Build64-66-后续全阶段收官详细实施计划.md)**：形状四角独立圆角九宫格与绑定系统日历/提醒事项、符号库三级文件夹嵌套与形状内自适应（对标图 `13`、`22`） | `224ecbe` 已修妥重复 `@ViewBuilder` 且本地门禁全过，**已授权触发 `[ipa] Build 64` 出包并复验 `B62-1`/Z4/Z5** |
| **深水区清零 · Build 65（第二棒）** | **[Build 64–66 收官总计划 · 第二棒](Docs/ZoomNotesParity/cards/Build64-66-后续全阶段收官详细实施计划.md)**：接通全部残余空开关（触控笔悬停颜色尺寸/5 项非画笔工具分工、画笔自动拉直/箭头线/连接形状、顶栏 0–9 快捷槽位自定义绑定、剩余面板 `ZNPanelFooter`）+ GoodNotes `.events` 二进制真实页序还原 + PDF 导出可搜索识别文本层 + **模拟器截图扩充至 25 张（补齐 Z2–Z5 八张新图）** | 待 Build 64 出包验真后立即推进 |
| **全量终验封板 · Build 66（第三棒）** | **[Build 64–66 收官总计划 · 第三棒](Docs/ZoomNotesParity/cards/Build64-66-后续全阶段收官详细实施计划.md)**：视频课程浮窗 `#1–#10` + `W57-1..4` 端到端联调、大体积 `var body`（如 `OwlExtras.swift`）拆分子视图减重、多图大笔记压测、30 项历史总账 + 专项全矩阵核销候选封板（**录音栏与首页右侧全程不改**） | 待 Build 65 完成后收官 |

### 旧排期

2026-12-28 从 `8db332e` 核对。以本节和当前接力棒交接卡为准。原 30 项实机反馈仍须逐项验收。下面的原始映射保留历史归属。

| 当前阶段 | 已核实的安排 | 状态 |
|---|---|---|
| R1 · Build 54 | 清理弹窗和点击冲突，整合笔、工具、符号、图层、页面与导出，保留首页并纳入侧栏分类 | [源码](https://github.com/BEIMUX/owlluna-ipados16/commit/c32cc4873801b35ffc7320ba7835294b89ffa06a)、[IPA](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-54) 均已上传并复核。模拟器超时，待真机验收 |
| R2 · Build 55 | [单一选区、编辑菜单稳定性、笔与橡皮复核、Apple Silicon 模拟器截图](Docs/ZoomNotesParity/cards/R2-选区与编辑稳定性.md) | [源码](https://github.com/BEIMUX/owlluna-ipados16/commit/e0c5fc61fdc46ab350a655e3b149e2ef45fdddc2)、[IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-55/OwlLuna-Build55-iPadOS16.6-e0c5fc61fdc4-unsigned.ipa) 已上传并核验，真机待验 |
| Build 56 | [Build 56 验收卡](Docs/ZoomNotesParity/cards/Build56-笔记内文件导入.md) | [源码](https://github.com/BEIMUX/owlluna-ipados16/commit/4152691f27193f5adfb5a566dc269c8123827851)、[IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-56/OwlLuna-Build56-iPadOS16.6-4152691f2719-unsigned.ipa) 已核验，真机待验 |
| Build 59 | [Build 59 源码 e48563b](https://github.com/BEIMUX/owlluna-ipados16/commit/e48563bea2c573e22042704ae9d6d09ca9ceaf62) · [Actions 52606245237](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52606245237) | 设备包已回读。系统选择器等待模拟器检查 |
| Build 58 | [Build 58 源码 a496ccf](https://github.com/BEIMUX/owlluna-ipados16/commit/a496ccfc7049d4c03d04b9e9552f1f24cfc8cfd4) · [Actions 52596434691](https://github.com/BEIMUX/owlluna-ipados16/actions/runs/52596434691) | Word 及 PDF 落盘、截图与标题、编辑菜单通过。文件浏览器界面用例未通过。 |
| Build 57 | [最新四项反馈](Docs/ZoomNotesParity/Feedback.md#build-57) | IPA 已核验，模拟器失败，暂勿迁移。由 58 接续验证 |
| R3–R5 | 用户说明 Antigravity 据录屏调整过计划。[录屏拆解、23 张原图与计划核查](Docs/ZoomNotesParity/录屏对照与计划核查.md)收录 P0–P2 建议 | 尚未找到项目分阶段对应原文。#13 仍追踪，文件导入专项为接续建议 |

### 后续接力建议

[Build 55 之后的接力安排](Docs/ZoomNotesParity/Build55之后的接力安排.md)将 30 项反馈、16 条专项和约束、67 项规格与 18 个录屏片段分配到后续工作。已按 [Build 56 验收卡](Docs/ZoomNotesParity/cards/Build56-笔记内文件导入.md)交付笔记内文件导入，待验后单独复核视频交互与截图。此顺序由 Codex 依据现有反馈提出，取得 Antigravity 修订版后对照更新。

### 原反馈的首次排期（保留追踪）

| 阶段 | 范围 | 反馈编号 |
|---|---|---|
| 0 | 建立界面、设置和资料索引，核对反馈 | 全部 |
| Build 48 | **文件导入**、插图、完整导出、弹窗调度、编辑器顶栏与下方收藏 | 13、16–21、25、27–29 |
| Build 49 | 原笔、橡皮、图层、调色板、双击手势 | 11、12、14、15、22–24、30 |
| Build 50 | 视频移动、播放器、截图与跳播 | 1–10 |
| Build 51 | 符号库与其余编辑弹窗 | 26 |
| Build 52 | 设置功能对标，保留现有入口与独有设置 | SET-01 |
| Build 53 | 首页仅增加侧栏分类，原界面回归检查，核验所有历史问题 | HOME-01、HOME-02、全部 |


## 双 Agent 协作复核与讨论（Antigravity ↔ Codex）

### Build 60 界面回归复核

录屏图 14 对应的页条曾挡住常用功能，已为笔栏、页条、常用和回纸单独留位。面板内部注入关闭动作，图层大窗退出后才显示迷你窗。常用栏测试移除写死关闭状态的启动参数。系统文件服务加载可能晚于 UIKit 动画，保留真实点击与取消，先等按钮可点，再查浏览器内容。后续不要把模拟器测试的诊断截图计入验收图，也不要仅凭工作流外层成功关闭真机反馈。

> 协作原则：双方共享同一最终目标（ZoomNotes 的完整功能、弹窗结构与功能位置 + OwlLuna 视觉皮肤与原版笔感 + iPadOS 16.6）。每轮接手先复核前任改动，发现缺陷或偏离目标直接修复并在此记录依据，有设计取舍则列出讨论项由下一任回应。

### 2026-12-28 录屏参考与排期复核

[Codex] 先前查阅交接分支时漏查 [PR #1](https://github.com/BEIMUX/owlluna-ipados16/pull/1) 的独立资料。现已建立[录屏拆解、23 张原图与计划核查](Docs/ZoomNotesParity/录屏对照与计划核查.md)。请 Antigravity 接续时补充依据录屏修改的阶段原文或提交。#13 还要核查工具总表的独立 PDF 和图片入口，不能只测「更多」。图 18 的缺层提示和图 16 的剪贴板取色也应单独核对。保留首页与原有反馈编号。

### 2026-12-23 Build 48 接力复核

- Codex 已将 #13 的问题追踪到笔记内加号、媒体面板与更多，仍需核实实际文件落页。逐项验收见[第 1 棒验收卡](Docs/ZoomNotesParity/cards/1-导入导出与编辑器.md)。首次运行脚本两处固定值与工程脱节，改为校验四个配置和构建分支，先在 Linux 做版本门控。
- 给第 2 棒的原版对照线索。`fd0cf76` 的 `OwlLuna/Canvas/PressureEraser.swift` 与 `PageStack.swift` 可直接查看。该提交的 `ToolPreset.swift` 及 `PenRoll.swift` 在 `owlluna-video16-cn-source.zip`，已核对与当前工作树压缩包的 SHA-256 一致（`c78cd9c409cd5753208b7bfd3fb0e85bd3a82ed85e141e5001359b1a11f562e7`）。先用 `unzip -p` 只读对比，勿整包覆盖或拿后来新增的画笔当原版。
- #28 尚缺经过 ZoomNotes 回读验证的 ZND 写出。现有导入解析部分对象记录，原生整本输出保留 OwlLuna 类型。继续记录缺口，不能将换后缀的归档计为兼容。

### 2026-12-23 早期复盘（历史排期已由最新排期取代）

1. **已推翻的旧假设（必须同步，严禁回退）**：
   - **隐藏图层可写（#22）**：此前 Build 41–47 将 `!layer.visible` 统一算进 `OwlLayerLogic.isProtected` 禁止设为当前层与写入；用户已明确要求**隐藏图层也可以设为当前图层，并可正常添加对象和书写**，仅锁定限制修改。后续在 Build 50 重构 `isProtected` 拆分 `isLocked` 与 `isHidden` 时，相关测试同步更新。
   - **笔刷范围与抬笔重绘（#11, #12）**：此前 C01/C02 新增多类笔刷并在抬笔后通过 `FineInkSample` 改写细笔宽，造成用户实机“多余笔刷难用 + 落笔与抬笔宽度效果跳变”；必须还原原 fork 自带笔刷、降低最小宽度下限并保证写中与写后无缝一致。
   - **视频截图时间卡位置（#1）**：`OwlVideoItemPairs.labelCenter` 把标签放到图片内部左上角（`+6`），实机遮挡截图；必须还原至左上角**外侧**紧贴吸附。
   - **YouTube 默认路线（#9）**：用户明确要求不要再先走内置再二次跳转，默认直接走 YouTube 播放器并铺满纯净视频画面。
   - **ZoomNotes 移植原则（#26, #28）**：不是“保留极简 UI 顺带塞两个开关”，而是**完整移植 ZoomNotes 的功能弹窗结构、中间展示区、设置项与功能位置，仅套用 OwlLuna 视觉皮肤**。

### 2026-12-23 Antigravity 复核与推进（Build 43 → 47，历史记录）

1. **已修正（Build 43）· `OwlSubdocumentCopy.swift` 母版源对象剔除时机导致悬空引用**：改为在 `duplicated()` 前滤除跨页母版源对象（保留 `masterCopy` 本地副本），已在 `Verify-SubdocumentTransferCopy.py` 验证。
2. **已修正（Build 43）· `OwlSubdocumentTree.swift` + `OwlSubdocumentCopy.swift` 嵌套层级防环降级遗漏**：新增 `forbiddenSubpageTargets(from:)` 覆盖父页同组兄弟页与祖先链，统一降级为 `.link`。
3. **已修正（Build 43）· `NotebookManifest.swift` 下沉 `owlPDFNotes` 新 ID 生成到 `duplicated()`**：同步覆盖 B05 与 E06，保留未知字段与坐标。
4. **已修正（Build 43）· `OwlSubdocumentTransfer.swift` 空对象集/空笔画数组误拒绝**：保留已删页校验的前提下按非空页过滤。
5. **已修正（Build 44）· E06 外部 PDF 展开导出 4 处缺陷**：`expandSubdocuments` 默认改为 `false` 并在面板提示未展开子文档；抽离纯 Foundation `OwlSubdocumentExportPlan` 实现全本/部分页深度优先重排、按子文档 ID 去重与深度/页数上限遗漏清单；保留 `NotebookExporter.Input` 全本已加载 `inMemoryInk` 至展开后裁剪；临时入口/返回链接标可见普通层且刷新路径不丢。
6. **已修正（Build 45）· E07/E08 死代码、死开关与跨窗口污染**：
   - `OwlInsertE.swift` 原 `owlRelationNetwork` 先 `guard let link = item.tapLink else { continue }` 导致 `.subpage` 边永远不可达，已重构为 `OwlRelationGraph` 一并收录可见页链接、子文档、穿透窗口与回链；
   - `OwlEHub.swift` 暴露的 `owlLinkBrowseTap`、`owlLinkPenFollow` 此前全项目无读取点，已接入 `PageStack.swift` 并在跳转时压入会话链接栈；
   - 移除全局静态 `OwlLinkStack` 改为 `EditorSession.owlLinkReturnStack`（分屏隔离 + 自动跳过已删页）；
   - `owlAttachLinkE` 与 `owlCreateGrid` 改为单次撤销分组并校验目标页独立可写层；`owlRemoveBacklinks` 保护锁定/隐藏层回链；`owlDirectoryEntries` 与 `OwlShapeE.pagePreviewLines` 均排除隐藏层。
7. **已修正（Build 46）· G02 插入空隙与 B05/B06 页面旋转/搬运**：
   - 抽离纯 Foundation `OwlGapAndRotationLogic.swift`（`OwlPageRotation` + `OwlGapPartition`）；修复上方对象与笔迹一方为空时错误用 `boundaryY` 截断压缩空间的问题；
   - `OwlInsertGap` 改用页级图层表和 `owlInkLayers` 过滤受保护/母版层笔迹，将编组/评论/`OwlVideoItemPairs` 视为原子单元防止拉断配对，同步平移自由连线端点并跳过 `isSetAside`/`damagedPages`；
   - `OwlABPages.rotatePage` 改为对象、自由连线与已加载/按需加载 `PKDrawing` 笔迹同组一次撤销旋转；`movePages` 接入 `OwlSubdocumentTree.removal` 与锁定入口拦截并改走 `owlDeletePages`；`moveSelectionToAdjacentPage` 接入 `owlTargets()`、`OwlSubdocumentMove.movingIDs`、`OwlVideoItemPairs.retargeted` 与相邻页可写层校验。
8. **已修正（Build 47）· Codex Build 40 遗留 Xcode 编译阻断 + D07 公式编辑器 + 日常编辑菜单稳定性**：
   - **Codex Build 40 编译错误修复**：Build 45 在公开 GitHub Actions（`macos-15` / Xcode 26.3，run `51362620031`）真实编译时，暴露 `OwlSymbolShelf.swift:280` 对 `UILongPressGestureRecognizer` 误用了 `press.maximumNumberOfTouches = 1`（全项目唯一编译错误，其余 100+ 文件均零错通过）。已修正为 `press.numberOfTouchesRequired = 1`（并全仓核查其他 `maximumNumberOfTouches` 均为 `UIPanGestureRecognizer`）。
   - **D07 公式编辑器重构**：拆出纯 Foundation `OwlFormulaNode.swift`，修复重开 `$...$`/`$$...$$` 未剥离定界符、缺括号/方括号/行列式解析、连续上下标丢失、嵌套槽位点击结构按钮覆盖整棵树、空槽退格误丢分子且不支持矩阵拆解、以及「下一空槽」停在当前空槽卡死不动的问题；`TypeStrip.swift` 非编辑态重开改为原地替换 `MathRun.range`。
   - **编辑菜单稳定性**：`OwlEditMenu.swift` 修复 `OwlGrabToolView` 插入后未关闭、`onShare` 与 `fullScreenCover` 在 iPadOS 16.6 下互斥锁死、`OwlRecognitionPanel` 回调收起、`onDisappear` 统一清空全部弹窗状态、`handOff` 增加 `isSetAside` 守卫，以及 `owlMergeSelectedText` 补齐只读/锁定/受保护层拦截。
9. **待与 Codex 讨论 · 两项后续交互体验优化**：
   - （1）`owlSubDocFromPDF(allPages: false)` 选页体验：用户停留在第 N 张 PDF 页时，是否应优先转换“当前所在 PDF 页”（非 PDF 页再回退第 1 张）并同步调整文案？
   - （2）长按/高频编辑菜单真机压测：Build 47 已修复全屏抓图与 `.sheet` 互斥及状态残留，待用户在 iPadOS 16.6 真机复测 Build 47 IPA 后，根据实机反馈再做针对性深化。

## 接手续写

**给下一个会话的起始指令**

> 继续维护 BEIMUX/owlluna-ipados16，请先读仓库 codex/owlluna-handoff 分支的 OwlLuna-Codex-Handoff-ZH.md，尤其是首页和最后一条日志。先核对实际工作分支和文件，再从未完成项继续。保留 OwlLuna UI 和笔感，目标 iPadOS 16.6。每步开始前登记要做什么和操作方法，完成后补结果。开发持续推送，每个大阶段仅用公开仓库的免费标准运行器集中编译一次，不补旧包，IPA 发 GitHub 链接。

首次在新目录接手时，可按以下顺序检查。已有工作区时先检查本地状态，只在新目录执行克隆。

~~~bash
git ls-remote --heads https://github.com/BEIMUX/owlluna-ipados16.git 'refs/heads/codex/owlluna-handoff' 'refs/heads/codex/ipad16-build*'
git clone --branch codex/owlluna-handoff https://github.com/BEIMUX/owlluna-ipados16.git OwlLuna-resume
cd OwlLuna-resume
git status -sb
git log -6 --oneline --decorate
tail -15 OwlLuna-Codex-Handoff-ZH.md
git diff --stat origin/codex/ipad16-build47...HEAD
~~~

以固定交接和远端最新工作为准。新阶段在最新交接提交上创建相应工作分支，已有工作分支先比较两侧提交。不要回到 Build 43 的旧工作区继续写。远端有新增提交时先整合，不得覆盖。

**来源和优先级**

- 用户最新反馈优先，其次为本页验收要求与 153 页 `iPadOS16.6-ZoomNotes-Development-Spec-ZH.pdf`。规格书第 2–6 页为索引，7–61 页为功能，62–73 页为工程，第 74 页资料，第 75 页起为手册附册。
- 旧交接文件名为 `OwlLuna-Codex-Handoff-ZH.md`。原文 2026-12-22 的 ZIP 基线现已过时。历史源码包 `OwlLuna-Selection.zip` 的 4d5d497 快照已经纳入 [48eda2f](https://github.com/BEIMUX/owlluna-ipados16/commit/48eda2fef1807d27d79ed08fe94274d054c39dd0)。不要重放旧补丁或重新覆盖分支。
- [ZoomNotes 调研与开发规格书原件（153 页）](iPadOS16.6-ZoomNotes-Development-Spec-ZH.pdf)已随交接分支提供。GitHub 预览不完整时，点击文件页的 Download raw file 下载。原件为 7,357,481 字节，SHA-256 为 `08faa21c3d8748208ee6e9e5319d07b5cae38aefbe36c0fed73fd76f7208953a`。本次未上传 ZIP、真实笔记或私人课程地址。
- 历史 Build 43 中间快照为 [c8a31bc](https://github.com/BEIMUX/owlluna-ipados16/commit/c8a31bc)。[与 42 对照](https://github.com/BEIMUX/owlluna-ipados16/compare/b51cd7e...c8a31bc)。 后续阶段已包含进一步更新。

## 交付与复核顺序

1. **先保护笔记。** 保留原应用和原件。制作项目内可恢复的备份，用副本做大文件导入、数据迁移、降级、恢复和删除试验。检查保存、重开、撤销与重做。禁止把私有笔记或可识别的转换内容提交到仓库。
2. **优先复核用户发现的回归。** 按 [Build 38 复核单](Verification/Build38-ZH.md) 操作。以按下时是否已点入控制态为准。默认直接拖，包括底部进度条位置，应移动浮窗且进度不变。点入后横滑调进度，左竖滑调亮度，右竖滑调音量。换播放器或收起控件后重新点入。截图要有图和可回跳的时间标签，单独记时间才只存标签。遇到平台保护或合成取帧失败，记录具体平台、模式和失败表现，不将仅有时间点判为截图成功。
3. **复核导入和长时间操作。** 笔记内的「＋ → 文件…」「更多 → 导入文件…」和分屏下「更多 → 添加… → 文件…」都要实际弹出系统选择器。测试取消后重入、插入正确页、只读或源页被删除、保存重开和异常文件。反复开关编辑菜单、长按选区、滚动和切换工具，出现闪退须记录复现步骤与脱敏异常栈。
4. **继续 E06。** 先验证 43 的迁移和复制。随后检查 [ExportJob.swift](OwlLuna/Services/ExportJob.swift)、[ExportChoices.swift](OwlLuna/Services/ExportChoices.swift) 和 [NotebookExporter.swift](OwlLuna/Services/NotebookExporter.swift)。规范要求默认仅预览并提示子页未展开，可选按父页后深度优先展开，按子文档 ID 去重，超限列出遗漏，生成入口与返回链接。现有默认值、已选中的全部子页、刷新后丢失临时返回链接均需检查。只选部分页面时不得悄悄扩大导出范围。笔记内「复制到上级」与导出文件是两个操作。
5. **端到端验收。** 导入吉他教程 → 边看边写 → 双击临时擦除并自然续写 → 截图与文字混选 → 保存重开后点击记录跳到同一分集同一时刻 → 外部 PDF 阅读器可跳页。保留原 UI、笔感与用户笔记。未经用户或真机复核的部分持续标记为待验。

## Build 43 文件和检查完成情况

| 路径 | 已完成行为与审查修正 | 当前验证边界 |
|---|---|---|
| [PageStack](OwlLuna/Canvas/PageStack.swift)、[EditorSession](OwlLuna/Editor/EditorSession.swift) | 读取各原页实际选中的笔画序号，核对套索、持笔、笔画预览和失效状态 | 语法解析通过；真机 UIKit 触摸路径待模拟器/真机复核 |
| [OwlSubdocumentTransfer](OwlLuna/Editor/OwlSubdocumentTransfer.swift) | 两个入口共用迁移方法；按原页生成同组子页，保留尺寸与独立图层；规范化空笔画数组/空对象集；成组、评论、截图时间卡与纸外坐标一起迁入 | 已通过 `Verify-SubdocumentTransferCopy.py`（跨页混选、两笔同键、锁定/受保护层/母版/缺关联整体拒绝、一次撤销与重做）；真机待验 |
| [OwlSubdocumentCopy](OwlLuna/Editor/OwlSubdocumentCopy.swift)、[OwlSubdocumentTree](OwlLuna/Editor/OwlSubdocumentTree.swift)、[NotebookDocument](OwlLuna/Editor/NotebookDocument.swift) | 仅取当前层 PDF；`duplicated()` 前先剔除母版源对象防悬空引用；完整祖先链+兄弟页防环降级；支持取消、`inkEditRevision`/页变更/损坏页检查与一次撤销 | 已通过 `Verify-SubdocumentTransferCopy.py` 与 `OwlSubdocumentTreeTests`；大文件内存与真机回跳待真机复核 |
| [NotebookManifest](OwlLuna/Models/NotebookManifest.swift) | 补全表格单元格绑定、图表源、窗口目标、连接线副本映射，并将 `owlPDFNotes` 新 ID 生成统一下沉到 `duplicated()` | 已通过 `Verify-SubdocumentTransferCopy.py` 回归 B05 与内部/外部链接、重复 PDF 底图 |
| [OwlEHub](OwlLuna/Editor/OwlEHub.swift)、[OwlEditMenu](OwlLuna/Editor/OwlEditMenu.swift)、[OwlInsertE](OwlLuna/Editor/OwlInsertE.swift) | 统一菜单和取消入口，移除旧重复逻辑；逐项核对按钮均带中文文字标签，无纯图标按钮 | 静态核对与语法解析通过；窄屏与交互待真机复核 |
| [工程配置](OwlLuna.xcodeproj/project.pbxproj)、[构建脚本](Build-Legacy.sh) | 设备目标和打包校验参数已调到 43 | 工程版本号不代替编译结果；尚无 Build 43 IPA |

## 检查、构建和发包

**可移植检查**在仓库根目录运行。需要 Swift、Python 3、Node.js、Bash。上次 Linux 使用 Swift 6.2，应用脚本的 Swift 语言模式为 5。当前会话若继续使用已有环境，仓库位于 `/workspace/Owl/owlluna-ipados16`，Swift 工具链在 `/workspace/scratch/swift62/usr/bin`。新会话先检查实际路径。

~~~bash
git diff --check
git diff --cached --check
find OwlLuna OwlLunaTests OwlLunaUITests -name '*.swift' -print0 | xargs -0 swiftc -frontend -parse
python3 -B Verification/test_stage_ipa.py
bash Verification/Verify-Portable.sh
python3 Verification/Run-EditorSmoke.py
~~~

解析只能检查语法。可移植测试包含真实逻辑、替身和静态检查。最后一项需要 Xcode 和 iPad 模拟器，输出 SKIP 或 BLOCKED 时不能记为通过。设备包编译、模拟器、签名、安装和真机操作分别记录。检查 [复核脚本](Verification/Run-EditorSmoke.py) 的必跑用例和日志里的断言。

**只用免费编译。** 新阶段沿用交接分支的 [GitHub Actions 工作流](.github/workflows/build.yml)。普通提交、交接和文档不打包。仅在公开的本仓库中，等大阶段完成并验证版本与源码后，向相应的 `codex/ipad16-build编号` 分支推送一次标题以 `[ipa] ` 开头的提交。不要重复发起手动任务。旧分支仍有各自的旧触发器，勿向它们推送。若改用 Codemagic，先核对[免费用量](https://codemagic.io/billing/user)和[工作流](codemagic.yaml)，不并行重复打包，不开启付费。

| 工作流 | 最大分钟 | 用途 |
|---|---:|---|
| ipad16-review | 26 | 设备包和模拟器复核，另核对测试是否实际执行 |
| ipad16-device | 7 | 常规优化的设备包 |
| ipad16-quick-device | 4 | 限时测试包，关闭优化，须另做预检，性能结论有限 |
| ipad-editor-tests | 16 | 编辑器测试，不作为 IPA 交付 |

**发包检查顺序**

1. 从成功构建下载 IPA、release 中的 JSON、source-revision.txt 和构建日志。比对工作流、完整源提交、版本、最低系统、主程序与小组件。使用实际构建号运行 `python3 Verification/verify_release_ipa.py "$IPA" "$BUILD"`。核对 SHA-256，勿将凭据、临时签名链接或日志原件上传。
2. 将通过验证的 IPA、SHA256.txt 和中文 README 单独放在同一仓库的 ipa-build-对应编号 分支，沿用 [38 的示例](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-38)。回读该分支，核对 `sha256sum -c SHA256.txt` 和原始字节。可在文件页选择 Download raw file。
3. 给用户真实 GitHub 下载链接、源码提交、是否签名、未验证项和精简测试步骤。编译失败或没有额度时明确说明，旧包不可改名冒充新版本。不要索取密码、私钥或验证码。
4. 每次工作节点把源码和日志推到对应工作分支，固定交接分支同步快进。只改交接文件时仅推送固定交接分支。逐一核对目标分支和远端提交，遇到分叉先查新增工作，禁止强推。

## 版本记录

各行列的是主要改动提交与对应复核单。部分阶段还有后续修正。历史行仅供查找代码和复现问题，只有已核实的交付才写入首页。

| Build | 主要改动 | 提交 |
|---|---|---|
| [20](Verification/Build20-ZH.md) | 课程播放身份、选区、书写与导入取消 | [81be655](https://github.com/BEIMUX/owlluna-ipados16/commit/81be655) |
| [21](Verification/Build21-ZH.md) | 课程时间、混选、图层副本和页操作 | [4f06d83](https://github.com/BEIMUX/owlluna-ipados16/commit/4f06d83) |
| [22](Verification/Build22-ZH.md) | 笔集合、擦除与滚动、构建核验 | [3d87a61](https://github.com/BEIMUX/owlluna-ipados16/commit/3d87a61) |
| [23](Verification/Build23-ZH.md) | 视频笔记与播放列表切换 | [f4293b3](https://github.com/BEIMUX/owlluna-ipados16/commit/f4293b3) |
| [24](Verification/Build24-ZH.md) | 编辑器入口与选区删除 | [4f34a56](https://github.com/BEIMUX/owlluna-ipados16/commit/4f34a56) |
| [25](Verification/Build25-ZH.md) | 课程笔记导出 | [147137d](https://github.com/BEIMUX/owlluna-ipados16/commit/147137d) |
| [26](Verification/Build26-ZH.md) | 同页套索替换 | [e80bbac](https://github.com/BEIMUX/owlluna-ipados16/commit/e80bbac) |
| [27](Verification/Build27-ZH.md) | 纸外内容导出 | [0579698](https://github.com/BEIMUX/owlluna-ipados16/commit/0579698) |
| [28](Verification/Build28-ZH.md) | YouTube 分集定位与原站播放 | [2ecb655](https://github.com/BEIMUX/owlluna-ipados16/commit/2ecb655) |
| [29](Verification/Build29-ZH.md) | 放大书写与接写 | [1882c10](https://github.com/BEIMUX/owlluna-ipados16/commit/1882c10) |
| [30](Verification/Build30-ZH.md) | 课程笔记导出范围与容量 | [9c8561a](https://github.com/BEIMUX/owlluna-ipados16/commit/9c8561a) |
| [31](Verification/Build31-ZH.md) | 编辑菜单与 YouTube 播放列表 | [2820ea0](https://github.com/BEIMUX/owlluna-ipados16/commit/2820ea0) |
| [32](Verification/Build32-ZH.md) | 中断录音与只读保护 | [4617ad8](https://github.com/BEIMUX/owlluna-ipados16/commit/4617ad8) |
| [33](Verification/Build33-ZH.md) | 页面书签与视图演示 | [d26b6a1](https://github.com/BEIMUX/owlluna-ipados16/commit/d26b6a1) |
| [34](Verification/Build34-ZH.md) | 笔、橡皮和套索的点按 | [66e4b8c](https://github.com/BEIMUX/owlluna-ipados16/commit/66e4b8c) |
| [35](Verification/Build35-ZH.md) | ZoomNotes 底图与导出页序 | [eeda62a](https://github.com/BEIMUX/owlluna-ipados16/commit/eeda62a) |
| [36](Verification/Build36-ZH.md) | YouTube 课程和单集时间点 | [a394f81](https://github.com/BEIMUX/owlluna-ipados16/commit/a394f81) |
| [37](Verification/Build37-ZH.md) | 从视频时间点返回笔记 | [3e13327](https://github.com/BEIMUX/owlluna-ipados16/commit/3e13327) |
| [38](Verification/Build38-ZH.md) | 视频浮窗和笔记内导入 | [82d5797](https://github.com/BEIMUX/owlluna-ipados16/commit/82d5797) |
| [39](Verification/Build39-ZH.md) | 剪辑库与拷贝历史 | [b90c46e](https://github.com/BEIMUX/owlluna-ipados16/commit/b90c46e) |
| [40](Verification/Build40-ZH.md) | 符号库和连续放置 | [3884b4c](https://github.com/BEIMUX/owlluna-ipados16/commit/3884b4c) |
| [41](Verification/Build41-ZH.md) | 页面独立层和母版 | [79ced96](https://github.com/BEIMUX/owlluna-ipados16/commit/79ced96) |
| [42](Verification/Build42-ZH.md) | 嵌套子文档 | [b51cd7e](https://github.com/BEIMUX/owlluna-ipados16/commit/b51cd7e) |
| [43](Verification/Build43-ZH.md) | 子文档跨页混选迁入、PDF 转子文档与笔记内副本 | [99b07bc](https://github.com/BEIMUX/owlluna-ipados16/commit/99b07bc) |
| [44](Verification/Build44-ZH.md) | E06 外部 PDF 展开导出、默认预览保护与 Actions 自动出包 | [9d802cf](https://github.com/BEIMUX/owlluna-ipados16/commit/9d802cf) |
| [45](Verification/Build45-ZH.md) | E07/E08 会话链接栈、开关接线、关系网络与目录网格修复 | [71872ca](https://github.com/BEIMUX/owlluna-ipados16/commit/71872ca) |
| [46](Verification/Build46-ZH.md) | G02 插入空隙原子/图层保护与 B05/B06 旋转/跨本/相邻页修复 | [0e347a3](https://github.com/BEIMUX/owlluna-ipados16/commit/0e347a3) |
| [47](Verification/Build47-ZH.md) | 修复 Xcode 编译阻断、D07 公式树重构与编辑菜单稳定性收口 | [a9ee782](https://github.com/BEIMUX/owlluna-ipados16/commit/a9ee782) |
| [48](Docs/ZoomNotesParity/cards/1-导入导出与编辑器.md) | 导入、导出和编辑器 | [发布分支](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-48) |
| [49](Docs/ZoomNotesParity/cards/2-书写图层与手势.md) | 书写、图层与手势 | [发布分支](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-49) |
| [50](Docs/ZoomNotesParity/cards/3-视频浮窗与截图.md) | 视频浮窗与截图 | [发布分支](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-50) |
| [51](Docs/ZoomNotesParity/cards/4-符号库与编辑弹窗.md) | 符号库与编辑弹窗 | [发布分支](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-51) |
| [52](Docs/ZoomNotesParity/cards/5-外层主设置.md) | 外层主设置 | [发布分支](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-52) |
| [53](Docs/ZoomNotesParity/cards/6-侧栏分类与总回归.md) | 最近打开与未分类，随 54 发布 | [阶段源码](https://github.com/BEIMUX/owlluna-ipados16/commit/65acd61) |
| [54](https://github.com/BEIMUX/owlluna-ipados16/commit/c32cc4873801b35ffc7320ba7835294b89ffa06a) | R1 弹窗、画笔与工具总表 | [发布分支](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-54) |
| [55](Docs/ZoomNotesParity/cards/R2-选区与编辑稳定性.md) | R2 选区、菜单与笔迹 | [发布分支](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-55) |
| [56](Docs/ZoomNotesParity/cards/Build56-笔记内文件导入.md) | 笔记内文件导入 | [发布分支](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-56) |

## 用户使用习惯与验收细节

以下整理自原交接的产品要求。历史代码进度以首页和各版记录为准。
### 先修复影响日常使用的问题

#### 点击“编辑菜单”闪退，长时间使用后按钮无响应

**复现**　打开一本笔记，从“更多 → 编辑菜单”、常用栏快捷键和选区内长按分别进入。覆盖空选、纯笔迹、一张图、混选、锁定对象、长笔记和连续翻页。用户明确反馈点击编辑菜单会闪退，长时间使用后“更多”、画笔、橡皮或浮窗也会偶发失灵。


**验收**　记录设备、系统、版本、异常栈和重现路径。反复开关、滚动到底、切子面板、旋转、分屏、进后台再回来，选择状态仍对，界面无空白整页、遮挡层残留、死按钮或崩溃。脚本超时、跳过与通过分别报告。

#### 套索选中后，所有入口应认同一个选区

**用户的判断标准**　“套索选中了，那我就是选中了这些对象。”不能要求再换工具点一次。选区内打开编辑、常用、快捷或长按菜单，都要对着同一批内容操作。

- 支持手写、图片、截图、文字、录音、视频、时间卡、链接、形状、表格等。矩形、自由套索、拖扫，相交或包含，替换、加选、减选、反选、全选。可按类型、当前图层、锁定状态过滤。
- 单页混选要尽量整体移动、复制、剪切、粘贴、删除、旋转、微移、生成副本、移层和撤销。对齐、排序、组合、解组、锁定、缩放、透明度、翻转、链接和图片编辑按类型启用。只适用于图片的命令面对笔迹时，应说明具体限制。不得把“选了但不适用”显示成“未选择”。
- 连续阅读时，让选区持有的页 ID 决定处理对象。跨页能力不足时明确提示分页面操作并保留原内容。支持的混合操作尽量一次撤销全部恢复。受保护对象不能被误删，不能悄悄只处理一半。
- 复制截图和时间卡时保留相互引用，副本生成新 ID。删除一个副本不损坏原图或原时间点。拖动截图时绑定时间标记一起走，锚点按左上角方案核对。

重点查看 `PageStack.swift` 中的 `setInkSelection`、`catchInk`，`EditorSession.swift` 中的 `owlLassoObjects`、`owlHasLasso`，`OwlEditMenu.swift` 中的 `owlTargets()`、`owlFilterSelection`、`owlPaste`，以及 `OwlFavorites.swift`、`NotebookDocument.swift`、`OwlVideoItemPairs.swift`。当前可解析的同页对象、纯笔迹、跨页集合走不同路径，不能只检查一个入口。

#### 原笔手感、实时笔迹和双击手势

| 动作 | 期望 |
|---|---|
| Apple Pencil 双击 | 从当前笔临时转橡皮。实际擦完一笔、笔尖离开后自动回到前一支笔，恢复笔种、粗细、颜色、透明度及所属集合。单独点橡皮保留持续擦除，避免误切回。 |
| 手指双击画布空白 | 设置中可选“整页回正（适合页面）”或显示工具栏等。回正时当前纸张完整居中，不改变尺寸、内容或历史。若要把所有纸外内容也纳入视野，提供独立的“适合全部内容”逻辑，避免混淆。 |
| 双击播放器 | 播放与暂停。文字、工具格、子页、网页、画布各自消费自己的手势。保留原有双击并补三击配置，明确手指书写模式和不支持 Pencil 双击的设备如何操作。 |
| 落笔、连写、抬笔、重新打开 | 笔尖、颜色、宽度、压感、边缘与透明度连续一致。用户反复强调不能在抬笔时突然变粗、变细或换风格。复查实时绘制、最终存储、缩放、重新载入和导出是否共用同一算法。 |

保留原有笔，补齐制图笔、毡尖、斜尖、荧光笔、中性笔、笔尖笔、铅笔、水彩笔等真实差别。用同一段慢写、快写、轻重压和转折轨迹做对照，录制抬笔前后帧。笔宽下限希望可调到 0，定义零值的可见极细线语义。宽度、透明度均应支持点击数值精确输入。压感橡皮从约 0.1 起调，重压扩大，擦到即消失。重开面板与反复切换后也要可用。


### 界面和操作习惯

**保留 OwlLuna 现有中文界面、配色、图标比例和浮窗风格。** 参考 ZoomNotes 的操作习惯、功能层级、快捷调用和面板关系。新增工具放进现有笔刷工具区，服从原来的显隐控制。避免再加常驻顶栏，也不要用满屏空白页替代小弹窗。

| 区域 | 用户最终要求与验收重点 |
|---|---|
| 标签与工具栏 | 笔记标签与工具栏同色。恢复左上角标签控制器，点标签一次直达，不被吸附栏挡住。图层入口按后续要求放功能区最左，统一写“图层”。顶部提供删除。 |
| 拖动与停靠 | 长按后直接拖动、换序。靠近顶栏贴合吸附，无缝隙，布局让出空间。拖离后恢复紧凑浮窗。去掉多余三横线、前移和后移按钮，保留明确的移除入口。保留对象层级的置顶、置底等命令。 |
| 自定义工具 | 恢复方块网格。固定项和可选项要能区分，下面的候选工具应能点按添加、放进指定工具格、移除、重新加入和排序，重启保留。为空、重复、固定不可移除时有解释。逐个验证 27 项命令及其子功能，入口存在还不够。 |
| 笔集合 | 更换与图层过于相似的图标，右上“更多”里去掉重复入口。点集合打开独立浮窗，长按进入管理，另保留易找的“管理”。按顺序列名称和笔数，拖动排序、左滑重命名或删除。小左右箭头切换集合，“＋”加入上次用笔。管理时浮窗保持可见，切组不自动关闭。 |
| 文字与键盘 | 点哪里就在那里新建文字框，点空白不擅自结束编辑。四角及四边都能拉伸，支持移动。顶部唯一可拖动和吸附的格式浮窗，移除底部重复栏，沿用现有“完成”键。还原用户提过的缺失按钮行，原话“空摘钮”含义待对照旧版或截图，不凭猜测更名。浮窗避让键盘和笔集合。 |
| 页面设置 | 补齐新建与修改已有页面、纸张尺寸和方向、自定义 mm／英寸／pt、背景色与模板、图片或 PDF 纸张、连续翻页、横向、对页、封面单列、分页吸附、回正与书签。应用前显示范围和效果，改变方向不应悄悄移动、裁剪或拉伸笔迹。 |
| 画布与导航 | 纸外当作白板，能书写、放图和选取。默认导出仅纸面，可另选含纸外内容。书签支持长按改名，区分内容撤销、视图回退与链接返回。保留目录、页缩略图、页间链接、子页和返回位置。 |

代码入口集中在 `ToolTray.swift`、`ShortcutOptions.swift`、`OwlABWorkspace.swift`、`OwlWorkspaces.swift`、`OwlLunaSettingsView.swift`、`PaperDrawer.swift` 与 `PaperTemplates.swift`。逐条检查显示、点击、状态更新、撤销、落盘、重启，尤其检查已有设置升级后是否被默认值覆盖。

### 音视频课程是核心功能

#### 一条必须完整跑通的使用路径

打开笔记 → 插入本地视频或课程网址 → 在浮窗播放 → 边听边写 → 记一个时间点或截一张带时间的图 → 拖动、复制和保存 → 退出并重开笔记 → 点击记录 → 自动找回同一视频、分集和时间，尽可能续播。播放器未就绪时保留待跳转位置，避免先跳回 0 秒。字幕、倍速、切换视频和连续点击不得把时间记到上一个视频。

- **插入和本地播放**　“添加照片”附近增加视频入口。拍照保存后图片应出现在预期页面。支持相册、本地文件、录音及画布内播放，避免把整个网页误当作本地播放器。
- **浮窗**　默认只保留下部控制，点按显示上方与中部操作，双击播放暂停。能顺畅拖动和全屏返回。去掉左侧多余最小化和移动按钮。展开顶部放“打开网页”和“切换到 B 站播放器”。底部左侧放倍速，时间记录用图标，保留截图，降低黑底遮挡。只有先点入控制态才允许横滑进度、纵滑音量或亮度，注意与移动浮窗、网页滚动和系统手势互斥。
- **B 站**　偏好简洁原生播放外观、分集、字幕和全屏。现有反馈包括加载停滞、侧栏、“进入哔哩哔哩观看”、全屏或拖动失效。测试普通链接和分集定位。平台允许时提供 AI 字幕选项、开关和带字幕截图。平台限制导致不可用时应明确提示，给出可继续观看的入口。
- **YouTube**　用户曾遇到嵌入失败和所有者播放限制。分清实现错误、嵌入限制、登录、网络等情况。检查官方嵌入、播放器就绪、列表与单集 ID、时间参数、回调、错误提示和重试。受限视频提供带时间点的网页或官方应用打开方式，保留笔记与定位。遵守平台权限。此前仅测了模拟 IFrame 回调，未确认真实播放成功。
- **录音**　录音对象用图标，结束后以小浮窗回听，时间标记紧贴文字。重开后可播放、跳转，检查权限拒绝、中断、缺失文件和多资源错配。

优先查 `OwlVideoPlayer.swift`、`OwlYouTubeEmbed.swift`、`OwlVideoModels.swift`、`OwlVideoItemPairs.swift`。为本地视频、允许嵌入、禁止嵌入、断网及资源缺失分别留存验证结果。

### 旧笔记与其他文档导入

#### ZoomNotes 原格式迁移

用户希望无损迁移，保留可编辑笔迹、图片、音视频、链接、时间、页序、图层和纸外位置。曾经点击导入按钮没有反应。请在“文档库 → 新建 → 导入 ZoomNotes 笔记”与侧栏、系统打开文件等入口逐一验证，确保文件选择器确实出现。选择、解析、进度、取消、失败清理、保存、重开和导入报告都要测试。原件始终保留，只在副本上试。

测试多份底图、同一 PDF 页复用、多媒体时间点、纸外轨迹、跨页目标与失效引用。静态阅读副本不等于可编辑迁移。真实样本和带标识的统计记录仅在用户授权的环境中核对。

主要文件为 `OwlLuna/Library/OwlZNDPackage.swift`、`ZoomNotesImport.swift`、`OwlZNDImport.swift`、`LibraryStore.swift`、`ShelfView.swift` 和 `OwlLuna/Storage/NotebookPackage.swift`。

#### Word、PPT、Excel、Markdown

在文档库新建菜单、侧栏和系统打开文件入口验证。目标为每个文件生成一本可批注笔记，并保留原件副本，提供系统预览和导出原件。分享或备份整本笔记可能带出文档原件、备注或隐藏工作表，界面应明确告知。

| 格式 | 行为及限制 |
|---|---|
| DOCX | 正文重排、基本表格、内嵌图片与链接。复杂排版、页眉页脚和精确分页仍要比对。 |
| PPTX | 按放映顺序生成静态页面。母版、动画、嵌入媒体和复杂图表不承诺完整还原。 |
| XLSX | 处理可见工作表，按列分组分页，保留行号列标。公式优先采用缓存值。检查合并单元格、日期、长表和隐藏工作表。 |
| Markdown、CSV、TSV | 核对标题、列表、代码、链接、表格、中文编码、引号及跨行字段。远程图片不自动下载。 |
| DOC、PPT、XLS | 现阶段依赖系统可用的原件预览并配批注页，未实现完整逐页转换。需要原版面时可建议 PDF 副本。 |

检查 `OwlDocumentImport.swift`、`OwlDocumentReader.html`、`Config/Info.plist` 和 `OwlLunaTests/DocumentFixtures/`。以真实文档验证中文字体、离线读取、超大文件、空文档、加密或损坏文件、取消后无残留。模型测试不能证明 iPad 上的排版、截图或实际导入成功。

#### 导出、同步与备份

- PDF 需在外部阅读器中仍能点目录、内部目标和网页链接。测试只导出部分页、目标页不在范围、对页旋转和纸外内容。不可静默跳错页。
- 用户要求一个独立的 `.html` 文件，能点击跳转、显示图片、回听和播放可合法内嵌的本地媒体，尽量保留时间点。外部平台视频依赖网络及平台策略，必须区分可离线内容和联网内容。
- 保存、同步、重命名、复制、撤销、迁移和备份恢复均需保护对象 ID、图层、媒体及链接。文件写到一半失败、存储空间不足或取消时保留原笔记并清理临时副本。

## 规格书逐项核验

55 个功能项和 12 个工程项。页码对应原 PDF 正文。每行是接手后需要验证的动作，不能按行数计算完成率。入口文件来自 Build 22 的对照表，E06 和较新改动另看上面的阶段记录。

| 编号 | 页 | 项目 | 待核验动作 | 代码入口 |
|---|---:|---|---|---|
| A01 | 7 | 编辑器的五个区域 | 逐一点击标签、工具、画布、浮窗、导航，确认各区互不抢触摸 | [`EditorView`](OwlLuna/Editor/EditorView.swift) |
| A02 | 8 | 横屏主界面与显隐 | 横屏切换标签和重启后工具显隐一致 | [`OwlABWorkspace`](OwlLuna/Editor/OwlABWorkspace.swift) |
| A03 | 9 | 单排、双排与停靠 | 单双排切换、拖离、靠边吸附及换行都能用 | [`OwlTrayPlacement`](OwlLuna/Editor/OwlTrayPlacement.swift) |
| A04 | 10 | 设置面板与自定义工具格 | 逐个验证 27 个命令、替换、移除与重新加入，重启保留 | [`ShortcutOptions`](OwlLuna/Editor/ShortcutOptions.swift) |
| A05 | 11 | 工作区与设置优先级 | 更换工作区，验证全局、笔记和会话偏好优先级 | [`OwlWorkspaces`](OwlLuna/Settings/OwlWorkspaces.swift) |
| A06 | 12 | 窄屏、键盘与浮窗避让 | 分屏与软键盘同时出现，工具和文字框仍能触达 | [`PanelPresenter`](OwlLuna/Design/PanelPresenter.swift) |
| B01 | 13 | 文档库、文件夹与批量操作 | 批量移动、重命名、取消导入及恢复队列 | [`ShelfView`](OwlLuna/Library/ShelfView.swift) |
| B02 | 14 | 空白本、纸张与模板 | 自定义纸张、旋转后核对原始坐标及比例 | [`PaperDrawer`](OwlLuna/Editor/PaperDrawer.swift) |
| B03 | 15 | 导入 PDF 的七处分流 | 从库和已打开笔记分别导入 PDF，含密码、选页、取消与旧目标页失效 | [`LibraryStore`](OwlLuna/Library/LibraryStore.swift) |
| B04 | 16 | 文档属性、只读与定位 | 只读后尝试写擦、导入、撤销，再检查定位和文档属性 | [`NotebookDocument`](OwlLuna/Editor/NotebookDocument.swift) |
| B05 | 17 | 页面栏、缩略图与大纲 | 调序、剪切、重复粘贴后检查大纲、缩略图、关联 ID 及撤销 | [`PageSelection`](OwlLuna/Editor/PageSelection.swift) |
| B06 | 18 | 纸外书写、连续阅读和分窗 | 纸外书写、放图、连续滚动和分窗，比较两种导出范围 | [`PageStack`](OwlLuna/Canvas/PageStack.swift) |
| C01 | 19 | 八种笔尖与原有手感 | 八种笔尖同轨迹比较，放大检查落笔、抬笔、保存和重开 | [`FineInkSample`](OwlLuna/Canvas/FineInkSample.swift) |
| C02 | 20 | 精确线宽、不透明度与连点 | 直接输入极细线、零宽、透明度并快速连点 | [`OwlPenPreferences`](OwlLuna/Editor/OwlPenPreferences.swift) |
| C03 | 21 | 调色、吸管与色板 | 取色与画面比色，重开核对色板顺序和透明度 | [`OwlEyedropper`](OwlLuna/Editor/OwlEyedropper.swift) |
| C04 | 22 | 笔集合、上一组和管理 | 删除与撤销集合，核对笔序、上一组、颜色及精确宽度 | [`OwlExtras`](OwlLuna/Editor/OwlExtras.swift) |
| C05 | 23 | 集合浮窗与管理并存 | 管理时保持集合浮窗可见，连切三组并拖动两个面板 | [`CollectionToolTray`](OwlLuna/Editor/CollectionToolTray.swift) |
| C06 | 24 | 压感橡皮与即时擦除 | Pencil 双击擦一笔自动回原笔，手选橡皮持续擦除，验证压力 | [`PressureEraser`](OwlLuna/Canvas/PressureEraser.swift) |
| C07 | 25 | 放大书写窗与换行 | 放大接写、边距、换行和末行保护，观察下一笔起点 | [`ZoomWindow`](OwlLuna/Canvas/ZoomWindow.swift) |
| C08 | 26 | 尺规、识形与笔手势 | 尺规、识形及多击配置不能触发另一个工具 | [`OwlRulerTools`](OwlLuna/Editor/OwlRulerTools.swift) |
| D01 | 27 | 套索、矩选与拖扫 | 纯笔、纯对象和跨页混选，菜单、常用栏与长按作用于同一批内容 | [`PageStack`](OwlLuna/Canvas/PageStack.swift) |
| D02 | 28 | 选区几何与拖动手柄 | 拉伸八个手柄、旋转和跨页移动后检查选框与实际内容 | [`PageStack`](OwlLuna/Canvas/PageStack.swift) |
| D03 | 29 | 长按菜单与剪贴板 | 复制、剪切、替换和撤销时保持截图与时间卡关系 | [`OwlEditMenu`](OwlLuna/Editor/OwlEditMenu.swift) |
| D04 | 30 | 属性、排序、拆解与对齐 | 成组对象排序、对齐、拆分、微移，受保护内容不动 | [`OwlObjectOps`](OwlLuna/Editor/OwlObjectOps.swift) |
| D05 | 31 | 文字框与唯一的完成键 | 文字就地点入，点空白不退出，只有一个完成键 | [`TextPlacement`](OwlLuna/Editor/TextPlacement.swift) |
| D06 | 32 | 排版、绕排和文字浮窗 | 排版、绕排、键盘避让及浮窗吸附，验证文字未截断 | [`TypeStrip`](OwlLuna/Editor/TypeStrip.swift) |
| D07 | 33 | 公式输入与结构导航 | 公式结构导航、删除和恢复后检查光标位置 | [`OwlFormulaEditor`](OwlLuna/Editor/OwlFormulaEditor.swift) |
| E01 | 34 | 直线、箭头与连接关系 | 连线随对象移动，复制两端后关联副本，删端点再撤销 | [`OwlShapeSession`](OwlLuna/Editor/OwlShapeSession.swift) |
| E02 | 35 | 形状、填充与布尔运算 | 布尔运算、填充和透明度，保存后仍可编辑 | [`OwlShapeE`](OwlLuna/Editor/OwlShapeE.swift) |
| E03 | 36 | 表格、数字与三类图表 | 数值、三类图表、合并单元格和表格绑定，复制后编辑副本 | [`OwlTableE`](OwlLuna/Models/OwlTableE.swift) |
| E04 | 37 | 符号库、剪辑与重复使用 | 剪辑库和符号连续放置三次，分别编辑，核对几何和媒体授权 | [`OwlClipboardLibrary`](OwlLuna/Editor/OwlClipboardLibrary.swift) |
| E05 | 38 | 图层、页独立层与母版 | 共用层与独立层往返，检查母版排除、锁定与撤销 | [`OwlLayerLogic`](OwlLuna/Editor/OwlLayerLogic.swift) |
| E06 | 39 | 嵌套子文档和返回栈 | 甲页 230% 到乙第 2 页再到丙，逐层返回，删入口再撤销，验证展开 PDF | [子文档导航](OwlLuna/Editor/OwlSubdocumentNavigation.swift) |
| E07 | 40 | 链接、日期与穿透窗口 | 页内、区域、书签、日期与穿透窗口，目标删除和恢复 | [`LinkSheet`](OwlLuna/Editor/LinkSheet.swift) |
| E08 | 41 | 目录、页网格与关系网络 | 更新目录、页网格和关系网络，核对调序与反向导航 | [`NotebookOutline`](OwlLuna/Editor/NotebookOutline.swift) |
| F01 | 42 | 插入照片、视频和扫描件 | 笔记内导入照片、视频和扫描件，取消与翻页不插错页 | [`PhotoRun`](OwlLuna/Editor/PhotoRun.swift) |
| F02 | 43 | 页面抓图与连续裁切 | 连续抓图与裁切，保存后边界和分辨率一致 | [`OwlVideoGrab`](OwlLuna/Editor/OwlVideoGrab.swift) |
| F03 | 44 | 透明、蒙版、透视与压缩 | 验证透明、蒙版、透视、压缩与编辑可逆性 | [`OwlVideoImageEdit`](OwlLuna/Editor/OwlVideoImageEdit.swift) |
| F04 | 45 | 录音栏、声音列表与回听 | 录音中断后找回各段，回听、拖动和时间标记重开有效 | [`NotebookRecorder`](OwlLuna/Editor/NotebookRecorder.swift) |
| F05 | 46 | 画布内视频与浮动播放 | 直接拖浮窗不调节，点入后才调进度、亮度和音量 | [`OwlVideoPlayer`](OwlLuna/Editor/OwlVideoPlayer.swift) |
| F06 | 47 | 一键记录、截图和点笔记跳播 | 截图带图与时间卡，复制后仍能跳到正确分集，单删不影响另一份 | [`OwlVideoIntegration`](OwlLuna/Editor/OwlVideoIntegration.swift) |
| F07 | 48 | 本地取帧、字幕与定位精度 | 本地逐帧检查暂停、字幕切换、播放中取帧和点击时间 | [`OwlVideoCaptions`](OwlLuna/Editor/OwlVideoCaptions.swift) |
| F08 | 49 | B 站分集、起播与降级 | B 站第 2 集切换自带、网页和外链，检查进度、字幕、截图与失败恢复 | [`OwlBilibiliAPI`](OwlLuna/Editor/OwlBilibiliAPI.swift) |
| F09 | 50 | YouTube 与普通网页课程 | YouTube 单集、播放列表、受限嵌入和断网，网页回退保留定位 | [`OwlYouTubeEmbed`](OwlLuna/Editor/OwlYouTubeEmbed.swift) |
| G01 | 51 | 搜索、标签、手写与 OCR | 中文、手写和 OCR 搜索，跳转及重开定位 | [`HandwritingIndexer`](OwlLuna/Services/HandwritingIndexer.swift) |
| G02 | 52 | PDF 选字、批注与插入空隙 | PDF 选字、批注、插入空隙后核对坐标和原文 | [`PDFText`](OwlLuna/Canvas/PDFText.swift) |
| G03 | 53 | 数字手账与 PDF 日期映射 | 数字手账日期映射，跨月和重复 PDF 底图检查 | [`OwlABPages`](OwlLuna/Editor/OwlABPages.swift) |
| G04 | 54 | 事件、提醒与双向返回 | 事件、提醒权限拒绝和双向返回，删除后不留失效操作 | [`OwlEvents`](OwlLuna/Services/OwlEvents.swift) |
| G05 | 55 | 书签、视野和演示时间轴 | 书签视口、演示顺序、时长与停止后的视图恢复 | [`OwlBookmarkPlayback`](OwlLuna/Editor/OwlBookmarkPlayback.swift) |
| G06 | 56 | 外接屏、遮挡和影片通道 | 外接屏演示及遮挡，核对影片通道和隐私内容 | [`ExternalDisplay`](OwlLuna/Editor/ExternalDisplay.swift) |
| H01 | 57 | 分享面板、格式与范围 | 全部、当前、范围、离散页和点击顺序，确认导出不扩大选择 | [`ExportChoices`](OwlLuna/Services/ExportChoices.swift) |
| H02 | 58 | 外部 PDF 仍可点击跳页 | 外部 PDF 阅读器检查目录、内部跳转、展开入口与返回，目标缺失提示 | [`ExportLinks`](OwlLuna/Services/ExportLinks.swift) |
| H03 | 59 | 单个 HTML 文件的离线能力 | 单文件 HTML 离线开启，验证图片、音视频、时间点与容量估算 | [`NotebookHTML`](OwlLuna/Services/NotebookHTML.swift) |
| H04 | 60 | 同步、冲突与共享副本 | 多端编辑及冲突副本，核对链接、图层和媒体 | [`LibrarySync`](OwlLuna/Services/LibrarySync.swift) |
| H05 | 61 | 自动备份与恢复演练 | 用可丢弃副本实做一次备份、删除和恢复，比较内容 | [`LibraryBackup`](OwlLuna/Services/LibraryBackup.swift) |
| J01 | 62 | 开发范围和交付顺序 | 阶段交付同时列出源码、产物、验证范围和后续缺口 | [`OwlCommandRouter`](OwlLuna/Services/OwlCommandRouter.swift) |
| J02 | 63 | 视觉变量与响应式布局 | 对照原版配色、图标尺寸、窄屏、横屏及键盘布局 | [`OwlTrayPlacement`](OwlLuna/Editor/OwlTrayPlacement.swift) |
| J03 | 64 | 触摸分发与手势冲突表 | 手指、Pencil、视频、网页和画布互斥，按下后不应改变手势归属 | [`OwlGestureArbiter`](OwlLuna/Services/OwlGestureArbiter.swift) |
| J04 | 65 | 交互状态与撤销边界 | 取消不改变原文档，一次撤销恢复关联对象与笔迹 | [`OwlUndoPolicy`](OwlLuna/Services/OwlUndoPolicy.swift) |
| J05 | 66 | 工程分层与接口边界 | 核对命令分发、文档存储、媒体适配和 UI 边界 | [`OwlDocumentStore`](OwlLuna/Services/OwlDocumentStore.swift) |
| J06 | 67 | 对象模型与关系约束 | 同一对象多份副本，核对页面、分组、链接和媒体 ID | [`OwlModelSchema`](OwlLuna/Services/OwlModelSchema.swift) |
| J07 | 68 | 几何、渲染与性能预算 | 大笔记持续书写、缩放、切页，记录真机延迟、峰值内存和帧率 | [`OwlPerformance`](OwlLuna/Services/OwlPerformance.swift) |
| J08 | 69 | 保存、迁移与故障注入 | 注入写入失败、中断和空间不足，恢复后查原件与临时文件 | [`OwlOperationLog`](OwlLuna/Services/OwlOperationLog.swift) |
| J09 | 70 | 媒体能力判定与失败文案 | 网页受限、网络断开或取帧失败时提示具体原因和可行操作 | [`OwlMediaAdapter`](OwlLuna/Services/OwlMediaAdapter.swift) |
| J10 | 71 | 跨功能样本与验收记录 | 用合成数据与获准的本地副本跨功能验收，结果去标识化 | [`OwlJEngineeringTests`](Verification/OwlJEngineeringTests.swift) |
| J11 | 72 | 首轮联调与长时间回归 | 反复开关菜单和切换工具并长时间书写，记录异常栈与重现条件 | [`OwlEditorTouchSmokeTests`](OwlLunaUITests/OwlEditorTouchSmokeTests.swift) |
| J12 | 73 | 待验证差异与收口清单 | 逐项核对实测、未决差异、源码 SHA、IPA 版本、签名和安装结果 | [`Run-EditorSmoke`](Verification/Run-EditorSmoke.py) |

## 操作日志

按 UTC 顺序追加。最后一行是中断后优先核对的动作。首版以前的时段根据代码和测试记录回填。

| 时间 | 操作和方法 | 结果与下一步 |
|---|---|---|
| 2026-12-23 11:56–12:00，事后补记 | 从 Build 42 新建 codex/ipad16-build43，核对 E06、选区、笔迹、撤销、PDF 和导出实现。 | 发现两条迁移路径分裂、跨页按笔画标识删笔有误、PDF 副本重分配对象 ID 后关联失效。 |
| 12:00 前，事后补记 | 统一编辑菜单与 E06 的迁移入口。PageStack 校验原选区与笔画序号。新增 OwlSubdocumentTransfer，分原页生成子页，先验证全部关联对象再写入。 | 代码已写，尚缺专项验证，仍需复核受保护图层和撤销。 |
| 12:00 前，事后补记 | 新增 OwlSubdocumentCopy，复制当前层 PDF 或将子文档复制到上级。NotebookManifest 补表格、图表、窗口与连线映射。NotebookDocument 增加墨迹修改计数。更新工程和脚本到 43。 | 需验证异步取消、重开与映射。现有笔记内复制和文件导出分开处理。 |
| 12:00，事后补记 | 执行 git diff --check、全项目 Swift 语法解析、Verification/test_stage_ipa.py 和 Verification/Verify-Portable.sh。 | 差异检查、语法解析、两项打包脚本测试已过，整套测试在运行。测试用模拟包不作交付。 |
| 12:01 | 按用户最新要求暂停新功能，查原始交接、Git 历史、私库构建配置、包校验值和各阶段复核单。 | 原交接仍以旧 ZIP 为基线。先保存本页和当前代码，再追加完整范围、恢复及构建流程。 |
| 2026-12-23 12:02 | 已提交交接首版 8168027。按清单单独暂存 Build 43 改动，检查差异并建立可回退的开发快照。 | 准备核实私库权限并同步工作分支与固定交接分支。 |
| 2026-12-23 12:02 | 开发快照 c8a31bc 已分开提交，11 个源文件及配置文件。用 git push --atomic 同步两个分支，用 git ls-remote 回读。 | 工作分支与固定交接分支须指向同一提交，禁止强推。 |
| 2026-12-23 12:02 | 远端确认私有，工作分支和固定交接分支已同步至 87171d9，已发用户固定链接。现在核对旧文档的需求、阶段复核单、验证结果和构建脚本。 | 将敏感样本及会话信息留在仓库之外，补接手步骤与阶段索引。 |
| 2026-12-23 12:02 | 已设置工作分支跟踪远端，确认 Build 38 的签名状态和 3 条 IPA 工作流。核对原交接 4–7、9 节中可能过时或具有识别性的条目。 | 准备按需求分类保留行为与验收标准，删去私人文件名、样本指纹和课程地址。 |
| 2026-12-23 12:03 | 旧文档中私人样本数据已划为不入库。检查仓库内 67 项对照表、实际构建触发分支、IPA 校验参数与历史提交。 | 为避免跨会话丢失，提供 GitHub 网页与原始文件两条路径。 |
| 2026-12-23 12:03 | 确认旧 ZIP 已在 48eda2f 纳入历史，Build 22 有可复用的验收表。统计 67 个编号和路径，检查源代码分支能否安全同步。 | 将以源码文件和新复核单为准更新条目，旧的通过状态不沿用。 |
| 2026-12-23 12:03 | 已逐项统计 55 项功能和 12 项工程要求，旧索引引用的文件均存在。新增接手约定，制作版本沿革、恢复指令和测试发布流程。 | 将 38 的设备包和 39–43 的源码状态分开列明，并保留旧包校验值。 |
| 2026-12-23 12:04 | 开始写仓库根目录 AGENTS.md，并合并交接正文。按既有测试脚本和 Codemagic 配置整理可重复的命令。 | 记录接手人可以直接执行的步骤及成功判据。 |
| 2026-12-23 12:04 | 接手约定和构建说明初稿已写好。回收正在运行的可移植测试进程，核对退出码和输出结尾。 | 区分现有套件和 43 尚缺的专项用例。 |
| 2026-12-23 12:04 | 可移植测试正常退出，退出码 0，打包脚本两项通过。合并版本记录及原交接的产品验收要点，检查文件路径和可能过时的说明。 | 更新首页状态与测试边界，保留需求，不写入私人材料。 |
| 2026-12-23 12:05 | 已逐段核对原笔双击、界面、B 站、YouTube 和文件导入要求。编写从 20 到 43 的逐阶段索引，补充 67 个规格编号对应源文件与验收动作。 | 按原编号校验每行，下一步检查文档链接、敏感信息与分支状态。 |
| 2026-12-23 12:06 | 已整合 24 个版本和全部 67 个规格条目。检查 Markdown 链接、真实文件、提交祖先、隐私关键字、章节锚点和 Git 差异。 | 若校验异常先更正再推送。 |
| 2026-12-23 12:06 | 首次本地校验将没有末尾斜杠的仓库首页误判为异常。将校验规则改为也允许完全匹配的私库首页，重跑。 | 确认所有相对链接与提交能够从项目定位。 |
| 2026-12-23 12:06 | 文档本地复核通过，67 个编号覆盖第 7–73 页，147 处链接已核查本地路径、锚点、提交祖先或目标域名，Build 38 文件名、大小、SHA-256 匹配。 | 整理格式，提交完整交接与接手约定，同步两个私库分支并回读。若中断，先看远端 HEAD，再补 Build 43 专项测试。 |
| 2026-12-23 12:07 | 完整版交接和 AGENTS.md 已推送至 adb8f7e。两条远端引用一致，使用 GitHub 文件接口重新读取，两个文件的 Git 对象哈希均与本地相同。 | 交接优先任务完成。仅追加此核验记录并同步，最新提交以分支历史为准。下次先读本行，从 c8a31bc 的混选、PDF 和撤销测试继续。没有启动付费服务或新设备构建。 |
| 2026-12-23 14:08–14:15 | [Antigravity] 接手项目，在 `codex/ipad16-build43`（`268b386`）安装本地 Linux Swift 6.2.4 与 Python 文档依赖，执行全项目 `swiftc -frontend -parse`、`Verification/test_stage_ipa.py`、`Verification/Verify-Portable.sh`，并逐文件审查 Build 43（`c8a31bc`）及 E06 外部 PDF 展开导出源码。 | 既有语法解析、打包脚本 2 项测试及整套可移植测试均通过（退出码 0）。审查发现 Build 43 存在 4 处实现缺陷（母版剔除顺序导致悬空引用、嵌套子文档防环遗漏、`owlPDFNotes` ID 未下沉到 `NotebookPage.duplicated`、空笔画数组误拒绝）及 E06 外部导出 4 处缺陷。下一步先修复 Build 43 代码并补齐专项测试。 |
| 2026-12-23 14:16 | [Antigravity] 修复 Build 43 审查出的 4 处代码问题：`OwlSubdocumentTree.swift` 新增 `forbiddenSubpageTargets(from:)`，`OwlSubdocumentCopy.swift` 改为在 `duplicated()` 前剔除母版源对象并用完整祖先链防环降级，`NotebookManifest.swift` 将 `owlPDFNotes` 新 ID 生成下沉到 `duplicated()`，`OwlSubdocumentTransfer.swift` 规范化非空选区页与空笔画数组边界。 | 4 个源文件修改完成。下一步编写 Build 43 可移植专项测试 `Verification/Verify-SubdocumentTransferCopy.py`、扩展 `OwlSubdocumentTreeTests.swift` 与 `OwlSelectionEditingTests.swift`，并接入 `Verify-Portable.sh`。 |
| 2026-12-23 14:18–14:23 | [Antigravity] 编写 `Verification/Verify-SubdocumentTransferCopy.py`（接入 `Verify-Portable.sh`）、扩展 `OwlSubdocumentTreeTests.swift`、新增 `OwlSelectionEditingTests.testSubdocumentTransferAndPDFCopyRoundTrip`（登记到 `Run-EditorSmoke.py`）及 `Verification/Build43-ZH.md`；随后运行 `git diff --check`、全项目 `swiftc -frontend -parse`、`test_stage_ipa.py`、`Verify-Portable.sh` 与 `Run-EditorSmoke.py`。 | 首次试跑测试桩补齐 `ManifestCodec` 替身、`SubReturn` 结构体与 `-parse-as-library` 后全量通过：差异检查 0 错误、全项目 Swift 语法解析通过、打包脚本 2 项通过、`Verify-Portable.sh` 全部通过（含 Build 43 专项）；Linux 无 `xcrun`，`Run-EditorSmoke.py` 输出 `SIM_EDITOR_SMOKE=SKIP`（未计通过）。 |
| 2026-12-23 14:24 | [Antigravity] 更新 `AGENTS.md` 与 `OwlLuna-Codex-Handoff-ZH.md`（补充双 Agent 协作复核与讨论区、修正 Build 42 链接、登记 Build 43 完成状态），准备提交并以 `--atomic` 同步推送至私有 `codex/ipad16-build43` 与 `codex/owlluna-handoff`，推后核对远端提交号。 | 已完成提交（`c690689`、`99b07bc`）并原子推送，远端双分支均核对为 `99b07bc5bceaafd7d6f3a3e5d619aad1b9f24e1c`。 |
| 2026-12-23 14:46–14:53 | [Antigravity] 按用户批准计划与“改为公开仓库并用 GitHub Actions 编译 IPA”的新指令：先扫描无敏感密钥后将 `BEIMUX/owlluna-ipados16` 改为公开；基于 `99b07bc` 创建 `codex/ipad16-build44`，新增 `OwlSubdocumentExport.swift`，修复 `ExportJob.swift`、`ExportChoices.swift`、`NotebookExporter.swift`（默认不展开+未展开提示、全本/部分页深度优先去重+超限遗漏清单、可见层临时链接、未保存墨迹保留），升级 `.github/workflows/build.yml` 自动在 `macos-15` 编译校验并发布 IPA 至 `ipa-build-XX`，新增 `Verify-ExportSubdocumentExpansion.py`、`testExportSubdocumentPreviewExpandAndInkPreservation` 与 `Build44-ZH.md`。 | 已提交（`e20458a`、`9d802cf`）并原子推送至 `codex/ipad16-build44` 与 `codex/owlluna-handoff`；GitHub Actions 已自动排队编译 Build 44（run `51361592824`）。 |
| 2026-12-23 14:55–14:58 | [Antigravity] 基于 `9d802cf` 新建 `codex/ipad16-build45`，完成阶段二（E07/E08）：新增 `OwlLinkGraph.swift`（会话隔离返回栈 + 修复 `.subpage`/穿透窗口边与隐藏层过滤的关系网络），更新 `EditorSession.swift`、`OwlInsertE.swift`、`OwlShapeE.swift`、`PageStack.swift`、`OwlEHub.swift`（接线 `owlLinkBrowseTap`/`owlLinkPenFollow`、双向回链与网格分页一次撤销、防删锁定回链、目录与穿透窗口隐藏层过滤），新增 `Verify-LinksAndDirectory.py` 与 `Build45-ZH.md`。 | 已提交（`486023c`、`71872ca`）并原子推送至 `codex/ipad16-build45` 与 `codex/owlluna-handoff`（`71872cab`），触发 GitHub Actions 编译 Build 45。 |
| 2026-12-23 15:00–15:09 | [Antigravity] 基于 `71872ca` 新建 `codex/ipad16-build46`，完成阶段三（G02 插入空隙保护 + B05/B06 旋转与跨本搬运修复）：新增 `OwlGapAndRotationLogic.swift`，更新 `PDFText.swift`、`OwlABPages.swift`、`Build-Legacy.sh`、`project.pbxproj`，编写 `Verify-GapAndPageOps.py`（接入 `Verify-Portable.sh`）与 `Build46-ZH.md`。验证期间测试抓出上方对象/笔迹一方为空时 `aboveBottom` 误回退 `boundaryY` 截断压缩空间的缺陷，以及静态核对排除 `Removal` 不存在属性调用，均即时修复。 | 已通过 `git diff --check`、全项目 `swiftc -frontend -parse`、`test_stage_ipa.py`（2/2）与完整 `Verify-Portable.sh`（退出码 0）。代码已提交至 `0e347a3`，已原子推送至 `codex/ipad16-build46` 与 `codex/owlluna-handoff`（`9642351`）。 |
| 2026-12-23 15:11–15:18 | [Antigravity] 完成阶段四 Build 47：根据 Build 45 公开 Actions（run `51362620031`，Xcode 26.3）真实编译日志定位并修复全项目唯一编译阻断错误（`OwlSymbolShelf.swift:280` `UILongPressGestureRecognizer.numberOfTouchesRequired`）；拆出纯 Foundation `OwlFormulaNode.swift` 并修复 D07 公式编辑器 6 项缺陷及 `TypeStrip.swift` 原地替换；加固 `OwlEditMenu.swift`（抓图插入/分享与全屏弹窗互斥、识别关窗、`onDisappear` 清理、`handOff` 守卫、`owlMergeSelectedText` 只读/锁定/受保护层校验）；版本号升至 47，新增 `Verify-FormulaAndStability.py`（接入 `Verify-Portable.sh`）与 `Build47-ZH.md`。取消排队中的 Build 46 任务释放免费队列。 | 已通过 `git diff --check`、全项目 `swiftc -frontend -parse`、`test_stage_ipa.py`（2/2）、完整 `Verify-Portable.sh` 及 `run_all_j.py`（7/7）；`Run-EditorSmoke.py` 输出 `SIM_EDITOR_SMOKE=SKIP`。代码提交 `a9ee782`、交接提交 `3c8c196` 已原子推送。 |
| 2026-12-23 15:33–16:04 | [Antigravity] Build 47 首次排队 `macos-15`（run `51366883886`）因 GitHub macOS arm64 队列拥堵 15 分钟自动取消；尝试 `macos-14` 确认该镜像已退役；`macos-26` 同属 arm64 拥堵池。随即将 `.github/workflows/build.yml` 默认切换为独立 4 核 `macos-15-intel`（保留 `inputs.runner` 手动切换，`cd0511a`），3 秒内秒分配节点并触发 run `51372756602`，约 17 分钟后全部步骤 `success`，自动发布至 `ipa-build-47`。本机独立 `git fetch origin ipa-build-47` 并执行 `sha256sum -c SHA256.txt` 与 `python3 Verification/verify_release_ipa.py "$ipa" 47` 二次验真。 | 验真全部通过：`OwlLuna-Build47-iPadOS16.6-cd0511a18f3a-unsigned.ipa`（`28,036,115` 字节，SHA-256 `12290c87b6ca38f880c18b1fcced292a761e31e3dccd6de1d0529c856012dc00`），主程序与小组件均为 `iOS 16.6 / ARM64 / build 47`（未签名）。仅推送本条最终交接记录至 `codex/owlluna-handoff` 以保持 `codex/ipad16-build47` 严格停留在出包提交 `cd0511a`。下一步待用户 iPadOS 16.6 真机安装复测后开启 Build 48（或由 Codex 接手响应本页讨论项）。 |
| 2026-12-23 17:57–18:01 | [Antigravity] 完整记录用户对 Build 47 的 30 项真机实测反馈，并通过只读代码勘察核实核心根因（`OwlVideoItemPairs.labelCenter` 图内坐标、`ToolPreset`+`FineInkSample` 抬笔跳变、`EditorView` 同帧弹窗关闭抢占导致导入/插图/导出失灵、`OwlLayerLogic.isProtected` 误禁隐藏层写入、`ShortcutOptions.fixedSection` 逐行排版等）；在 `AGENTS.md` 与 `OwlLuna-Codex-Handoff-ZH.md` 中固化「ZoomNotes 结构逻辑/功能位置 + OwlLuna 视觉皮肤」最高原则、四大防退化红线、六步双 Agent 工作流程、30 项实机总账表及 Build 48→52 五阶段排期。 | 已同步写入 `AGENTS.md` 与 `OwlLuna-Codex-Handoff-ZH.md` 并推送至 `codex/owlluna-handoff`（`78b80a2`）。 |
| 2026-12-23 18:20–18:23 | [Antigravity] 按用户进一步指示“每修改一个界面或问题就必须直接一步到位对标 ZoomNotes 操作逻辑，杜绝先修旧版后续推翻重做引发二次回归”，在 `AGENTS.md` 与 `OwlLuna-Codex-Handoff-ZH.md` 中写入「单次触达即对标 ZoomNotes，严禁二次返工」铁律，并将排期合并精简为无返工的 **Build 48 → Build 51 四阶段一步到位排期**。 | 已提交推送至 `codex/owlluna-handoff`（`7984b44`）。 |
| 2026-12-23 18:24–18:28 | [Antigravity] 应用户要求结合源码对排期与工作逻辑做深度自检，查出并修正 4 处隐患：① **消除依赖倒置**：将 `#22 隐藏图层可写` 与 `#14 图层去空白` 提前至 Build 48，为同阶段 `#15 画笔指定图层` 提供正确底座；② **消除跨阶段重复改同一界面**：将 `EditorView` 顶栏全部改动（`#16 右置图层/#17 竖屏藏标题/#18 三点热区/#20 常用功能下移`）与 `ToolTray`（`#19/#20/#29 去缩放条`）、`ShortcutOptions`（`#21/#25`）及统一弹窗调度（`#13 导入/#27 插图/#28 完整导出`）全部集中到 Build 49 一次封板，把 `#23 调色板取色与去文字` 归入 Build 48 画笔面板一次封板，实现 4 个阶段文件域完全正交（8+11+10+1=30 项零重零漏）；③ **补上 ZoomNotes 界面结构先行核对与有歧义先问机制**；④ **补上防静态测试假绿灯契约**（串行弹窗队列单测、实时与落盘线宽同源单测、≥44pt 热区断言）。 | 已更新 `AGENTS.md`、`OwlLuna-Codex-Handoff-ZH.md` 并推送至 `codex/owlluna-handoff`。待用户确认后立即开工。 |
| 2026-12-23 18:32–18:36 | [Antigravity] 应用户“使用 ZoomNotes 布局/逻辑/全部功能 + 保持 OwlLuna 皮肤与额外功能，并出多 Agent 详细指导”的要求，新增 [OwlLuna-MultiAgent-Guide-ZH.md](OwlLuna-MultiAgent-Guide-ZH.md)（上位协作文档）：①诚实结论——旧四舱只覆盖 30 个已知 bug，**未覆盖**外层设置界面、全弹窗系统性对标、首页/书架对标、多 Agent 协作；②新流程：阶段0基线采集→G0地基（OwlPresenter串行呈现器、面板注册表、皮肤Kit、测试基建）→A–G七车道文件互斥并行→集成IPA→真机回归；③规格卡模板、变更请求、分支/合并顺序、门禁、启动指令模板、M0–M5里程碑（Build 48=G0+A+C，49=B+E，50=D+F，51=余下弹窗+回归）；④待用户提供 ZoomNotes 截图/录屏与优先级。本次仅文档，无源码改动。 |
| 2026-12-23 12:07 | 收到新的构建安排。停止补编旧版，大阶段集中一次编译。核对 Codemagic 额度、GitHub 工作流及公开源码的影响。 | 用户要求免费额度不足时转为公开构建，后续按最新要求修订旧交接条款。 |
| 2026-12-23 12:08 | 已核实 Codemagic 剩余免费额度不足一次正常构建。读取 GitHub 仓库权限、公开影响和现有构建运行状态。 | 未启动构建。按新的大阶段频率安排。 |
| 2026-12-23 19:31 | 用户询问 153 页规格书。此前命令行查询因自动审批服务不可用未执行，恢复后通过 GitHub 连接器回读仓库状态为 public。 | 不再更改可见性。核对规格书文件、页数、可能的私人信息和最新远端版本，防止覆盖他人提交。 |
| 2026-12-23 19:31 | 两份 PDF 附件 SHA-256 一致。pdfinfo 确认 153 页、7,357,481 字节，抽取文本未命中私人样本名或账户标识。 | 通过 git ls-remote 核对固定交接分支、主分支和开发分支，查明公开后的更新情况。 |
| 2026-12-23 19:31 | 沙箱网络代理未连接，首次读取远端引用失败。按网络权限要求重新申请只读访问。 | 只查询分支名和提交号，不修改项目设置。 |
| 2026-12-23 19:31 | 远端显示已推进到 Build 47，固定交接也有新提交，本地 43 记录不作当前版本依据。 | 读取远端新分支与全部 PDF 路径，保留其他人提交及本地记录。 |
| 2026-12-23 19:31 | 已获取远端分支，检查 fd2732d 交接说明、Build 47 和该 PDF 原件的 Git 对象记录。 | 仅按远端最新交接更新资料。 |
| 2026-12-23 19:32 | 确认公开远端已包含 Build 47 和后续交接修订，所有已拉取分支历史未找到该 PDF 文件。 | 检查最新交接及协作指南对规格书来源、存放与发包的说明，单独核对原件 Git 对象。 |
| 2026-12-23 19:32 | 规格书的 Git 对象 a255bca 不在本地已获取历史，最新版交接第 175 行也记明原件未附。 | 补查 GitHub Releases 附件和标签，排除单独发在发布页的情况。 |
| 2026-12-23 19:32 | GitHub Releases 未查到 PDF，远端没有标签。因公开仓库将允许所有人保存原件，已询问用户是否公开发布该规格书。 | 为避免旧工作区覆盖其他人新增的交接，单独检出最新远端交接快照，核对文档与工作流并在本地准备已验原件。 |
| 2026-12-23 19:32 | 最新工作流会在推送 codex/ipad16-build* 时自动编译。此次仅基于固定交接分支整理资料，避免触发旧版本构建。 | 建立独立工作树，保留之前的操作记录。 |
| 2026-12-23 19:32 | 已在 fd2732d 上建立独立工作区。核对新分支发布条件、自动发包逻辑及旧文档中互相冲突的构建指令。 | 计划仅大阶段集成完成后显式启动一次免费编译，文档和日常提交不启动 macOS。 |
| 2026-12-23 19:33 | 已确认新工作流在 build 分支成功后自行发布 IPA。检查脚本原文和协作指南，为显式触发条件选取一致的标记。 | 不会重推历史版本或重跑旧任务。 |
| 2026-12-23 19:33 | 开始更新后续阶段的编译规则。在工作流里给 macOS 作业加公开仓库、分支与大阶段标记判断，并把并发控制移入作业。 | 普通推送不消耗 macOS 分钟，也不打断已开始的大阶段构建。同步修订旧交接中关于 43 和私库的过时命令。 |
| 2026-12-23 19:33 | 检查了 build.yml 与现有手动运行选项。设置推送提交标题前缀 [ipa]，手动启动保留显式选择，限标准 macOS 运行器。 | 在 codex/owlluna-handoff 上修改，不回写历史构建分支。 |
| 2026-12-23 19:34 | 已修改工作流、AGENTS.md、交接与协作指南。准备运行 YAML 解析、分支和事件条件模拟、Git 差异检查。 | 仅在本地模拟触发条件，未占用云端编译分钟。原 PDF 在本地准备并核对字节。 |
| 2026-12-23 19:34 | YAML 解析、10 组本地条件模拟和 git diff --check 均通过。已在仓库外准备并核验同一份 PDF。整理公开日志中的账号信息。 | 只提交构建条件与交接说明到固定交接分支。PDF 暂不纳入公开提交，等待用户确认。 |
| 2026-12-23 19:34 | GitHub 已回读固定交接分支 ef6c0db，与本地提交一致。检查该提交有无关联的 Actions 运行以及远端文件版本。 | 本次未补编历史版本。 |
| 2026-12-23 19:34 | GitHub 文件接口回读工作流和交接文档，两个对象哈希均与本地一致。ef6c0db 的 push 工作流运行数为 0。 | 资料核对与大阶段打包开关已完成。下一步待明确是否公开原 PDF，再更新交接首页的规格书入口。 |
| 2026-12-23 19:35 | 用户已明确同意将 153 页 PDF 原件公开到 GitHub，供 Antigravity 和 Codex 共同参照。核对工作区、原件、最新远端与交接规则。 | 仅发布用户确认的规格书和协作说明，不包含笔记样本，不运行构建。 |
| 2026-12-23 19:35 | 远端 205518c 与本地一致，仓库公开可写。拷贝原件到交接分支根目录，用 cmp 和 SHA-256 校验。读取附册目录与协作指南，找出需要更正的旧说明。 | 将页码直接标在协作指南中，便于两方使用同一份原图。 |
| 2026-12-23 19:37 | 已核对原件大小和 SHA-256。复查 PDF 原件与附件、目录页和协作分工。 | 以 PDF 阅读器的实际页码为准。 |
| 2026-12-23 19:37 | 附件与工作区 PDF 逐字节一致，共 153 页、7,357,481 字节。更新首页、协作指南、AGENTS.md 和 README 的相对链接。 | 保留原件及历史日志。标注功能页码、操作附册、截图与项目设计图的区别，并沿用用户最新反馈优先的规则。 |
| 2026-12-23 19:37 | 四个文档入口已写入，git diff --check 通过。暂存五个指定文件，核对文档链接、PDF 对象、提交范围和工作流触发条件。 | 文档提交不使用打包前缀。 |
| 2026-12-23 19:38 | 暂存检查误把 PDF 的交叉引用表当作文本，报告行尾空格。仅为这份原件增加 Git 二进制标记，重新检查链接与暂存字节。 | 保留 PDF 内部格式，阻止自动换行转换。 |
| 2026-12-23 19:38 | 暂存区四处链接、原件字节与格式检查通过。提交规格书和协作入口，快进推送固定交接分支，再从 GitHub 回读 PDF 和工作流状态。 | 仅含原件、对应的二进制标记及四份说明文档。 |
| 2026-12-23 19:38 | GitHub 已收到 03b0f11。按该提交的公开原件链接下载，cmp 逐字节一致，153 页、7,357,481 字节，SHA-256 与首页记录一致。该提交的 push 工作流运行数为 0。 | 将已验证的固定版本下载链接加到两个首页，提交并同步验证记录，再核对远端分支和构建状态。 |
| 2026-12-23 19:41–19:45 | [Antigravity] 拉取远端 `codex/owlluna-handoff`（`7feb456`），完整保留 Codex 刚刚合入的 153 页 `iPadOS16.6-ZoomNotes-Development-Spec-ZH.pdf`（含 85 张参考截图）及 `.github/workflows/build.yml` 的 `[ipa] ` 大阶段单次编译门控；同时按用户关键纠偏（“多 Agent 配合是接力型的配合，而不是同时来修改”），废除上一版过度设计的“7 车道并发分支 + 集成分支合并 + 变更请求单”设置（此前并发拉起 3 个研究子 Agent 亦触发第三方模型 5 小时额度上限中断），将 [OwlLuna-MultiAgent-Guide-ZH.md](OwlLuna-MultiAgent-Guide-ZH.md) 与 [AGENTS.md](AGENTS.md) 重写为**单主线接力制**（同一时刻仅 1 个 Agent 修改仓库、禁并发子 Agent 抢额度、日常小步保存不带 `[ipa] `、每棒收口以 `[ipa] ` 触发一次编译），并在本页首页增设顶置「当前接力棒交接卡」，确立零交叉单次封板的 **第 0～6 棒排期**（覆盖 30 项已知 bug + 全编辑弹窗 + 外层设置界面 + 首页书架）。 | `git diff --check` 通过，快进推送至 `codex/owlluna-handoff`，未触发云端编译。待用户确认棒次顺序与保留功能边界后立即单线程启动第 0 棒。 |
| 2026-12-23 19:49–19:58 | [Antigravity] 按用户要求核验 153 页 `iPadOS16.6-ZoomNotes-Development-Spec-ZH.pdf`（全文 153 页与内嵌 85 张参考截图均完整可读），进一步从官网获取最新版 `ZoomNotes9_5_0.pdf`（134 页、232 张完整原图，补齐 153 页手册缺失的外层主设置界面 p.126 等截图）与 `ZoomNotes_9_1_5.pdf`（136 页），并实测打通 YouTube 教程口播字幕搜索引擎检索 + 官网帮助页 24 个官方视频 + Paperless X 图文教程三渠道；经三源交叉审查揪出此前偏离 ZoomNotes 的总病根（153 页手册第 7–61 页混有 14 张“项目设计图”及自创文字约定，如图层置最左、隐藏层禁写等，与同页上方 ZoomNotes 真图直接相反）及排期中的 7 处耦合隐患，新增 [Docs/ZoomNotesParity/README-资料与去伪存真规范.md](Docs/ZoomNotesParity/README-资料与去伪存真规范.md) 并全面修订 [OwlLuna-MultiAgent-Guide-ZH.md](OwlLuna-MultiAgent-Guide-ZH.md)、[AGENTS.md](AGENTS.md) 与本页接力卡（将串行弹窗底座 + 标准四段式弹窗外壳 + 顶栏底栏 + 内外导入插图 + 完整导出面板提前至第 1 棒 Build 48，使第 2/4/5 棒所有弹窗直接套用同一外壳零返工；第 4 棒拆 4A–4D 子组防额度中断）。 | `git diff --check` 通过，快进推送至 `codex/owlluna-handoff`（不带 `[ipa] ` 前缀，未触发云端编译）。待用户确认后立即单线程启动第 0 棒与第 1 棒。 |
| 2026-12-23 20:11 | [Codex] 按用户要求复核 Antigravity 最近工作。对照 GitHub 分支、7feb456 至 a5bbcc0 的差异、Build 47 源码与 IPA 分支、Actions 和最新交接卡。 | 7b25017、a5bbcc0 共改 4 份文档，均无 push 构建。交接分支相对 Build 47 未改应用源码。继续核对排期冲突及最新发布记录。 |
| 2026-12-23 20:11 | [Codex] 已核对发布说明及排期。仅追加本次复核日志，推后检查文件和 Actions。 | 最新未签名 IPA 仍为 Build 47（cd0511a），暂无 Build 48 分支或安装包。注意首页「当前工作」与旧四阶段表仍将书写列为 Build 48，最新交接卡和协作指南提议先盘点，再由 Build 48 处理弹窗、导入、插图与导出，Build 49 处理书写和图层，Build 50 处理视频，后续至 Build 53。顺序及额外入口去留仍待确认。本次未启动开发或编译。 |
| 2026-12-23 20:16 | [Codex] 用户确认按最新顺序执行，保留现有首页，仅增加侧栏分类并对标设置。已快进到 b64c16f。核对总账、旧计划与早期文件导入要求，准备第 0 阶段。 | 按反馈来源分别跟踪，不启动打包。 |
| 2026-12-23 20:16 | [Codex] 锁定第 13 项和早期迁移、通用文件两组独立需求。下载 9.5.0 官方参考手册到仓库外，仅用于核对页码。 | 检查中文手册和官方文档的对应关系。 |
| 2026-12-23 20:16 | [Codex] 官方手册已取得 134 页。核对源码入口、设置分区、支持格式及已知限制，按新顺序统一 30 项编号。 | 第 13 项在旧表中仍排 49，调整为 48，区分打开选择器和实际导入成功。 |
| 2026-12-23 20:16 | [Codex] Build 47 的 EditorView 已有 420 ms 固定等待，随后先清空请求再判断能否展示。旧表的同帧推断未经真机确认。同步首页、交接卡、30 项表和指南，增加文件导入独立验收表。 | 首页原布局、卡片、入口全部保留。开发顺序按第 0 阶段到 Build 53，首页范围按本次用户要求收窄。 |
| 2026-12-23 20:18 | [Codex] 已建立 Feedback.md 和编号检查脚本，保留 30 项原文和旧版验收细节。执行编号、版本归属、链接与差异检查，提交第一个可恢复节点。 | 文件导入细分 IMP-01 至 IMP-08，实际功能尚待验证。 |
| 2026-12-23 20:18 | [Codex] 首次检查发现 #26 原跨阶段单元在批量调整时被错误合并。拆清 #28 导出归 48、#26 其余弹窗归 51，复测并推送。 | 不删除历史描述，检查全部旧编号与当前表唯一对应。 |
| 2026-12-23 20:19 | [Codex] 6cd7f4f 已推送并回读。30 个原始编号和 16 条专项记录检查通过。第 0 阶段扫描 SwiftUI 展示入口及自定义面板，提取两份手册目录。 | 区分静态入口数量、动态面板种类与实际设备行为。 |
| 2026-12-23 20:19 | [Codex] 基础扫描得到 102 处（含封装、确认框和系统选择器）。继续查自定义菜单、动态请求与设置分区，渲染导入、顶栏、导出和主设置原图抽查。 | 按源码文件和行号映射功能，明确自有功能不冒充官方截图。 |
| 2026-12-23 20:19 | [Codex] 已查看官方手册 18、37、120、126 页原图，确认 PDF 七条分流和主设置分类。补查官方帮助页教程目录、导入分流实现与开关，核实自有功能边界。 | 未获取字幕的条目不据此断言实际交互。 |
| 2026-12-23 20:19 | [Codex] 官网帮助页已下载，环境无 bs4，改用 Python 标准库提取公开演示标题与链接。补查停靠浮窗和自有设置。 | 源码已有 7 种 PDF 目的地、文件夹、智能书架和标签，需按入口测试，后续侧栏避免重复功能。 |
| 2026-12-23 20:20 | [Codex] 从官网帮助页取得 24 个教程标题与视频 ID。按第 0 阶段写静态入口清单、24 个编辑器动态请求及 16 个设置区域，关联官方页码、中文参考与演示入口。 | 手册中只有项目示意的条目注明边界。新增分类利用既有 LibrarySidebar，不重做首页。 |
| 2026-12-23 20:21 | [Codex] 第 0 阶段已列 102 处基础调用、39 处自定义调用和 24 种动态路由。核对资料库和编辑器导入链、导出格式及原设置项，写 REF-A/B/C。 | 保留未验证限制，说明设备验证与资料来源。 |
| 2026-12-23 20:22 | [Codex] 三份主题索引已写。验证 141 条链接的源码文件、行号和类型，16 个设置区、24 个教程地址、30 项反馈和未改动的历史日志。同步接力卡。 | 第 0 阶段仅做盘点，明确未逐个运行页面或核验视频字幕。 |
| 2026-12-23 20:22 | [Codex] 历史原文比对发现 #28 描述内也有旧版号。确认仅目标版本由 49 调至 48，保留变更依据后复核其余文字及链接。 | 执行台账校验和导入路由基线测试。 |
| 2026-12-23 20:22 | [Codex] 第 0 阶段验收通过。30 项描述核对仅 #13 扩展复现、#28 同步版号，历史日志保留。141 处源码定位、16 个设置分区、24 个教程地址、本地链接和导入路由基线通过。提交推送。 | 继续 Build 48 先查 #13 选择器挂载生命周期。当前无新 IPA。 |
| 2026-12-23 20:23 | [Codex] fdf702a 已快进推送。Build 48 WIP 开始。查看原版和现有的菜单、文件、相册、书架展示逻辑及 iPadOS 兼容桥。 | 优先用可测试的串行调度替代固定延时，保留单一系统文件选择器和原有文件路由。 |
| 2026-12-23 20:24 | [Codex] 核查 fd0cf76 旧压缩包及 Build 47。当前编辑器有单一文件选择器，但相册直接同帧触发。书架三个选择器分散，取消后去向标志可能残留。实现 OwlPresenter 和独立状态机回归。 | 只安排请求被挡住时等待，连续可用后才提交。重复点击不可覆盖首个目标。超时应告知用户。 |
| 2026-12-23 20:25 | [Codex] 新增 OwlPresenter.swift 以请求 ID 和宿主窗口转场状态调度。接入编辑器工具栏、插入面板、相册和文件来源，按原页 ID 保存目标，处理删除或只读。 | 旧版 fd0cf76 展开源码无 fileImporter 调用可直接恢复。复用现有导入及图片写入路径。 |
| 2026-12-23 20:26 | [Codex] 编辑器文件及相册入口已改为等待宿主可用，图片按原页 ID 定位。接入资料库和侧栏四类选择器，按单次请求区分普通 PDF、选页和选去向，并串行打开后续面板。 | 不更改首页视觉或原有入口。PDF 取消后不应残留去向标记。 |
| 2026-12-23 20:26 | [Codex] 首轮语法检查通过。补测重复请求、旧回调、取消、超时、PDF 模式和目标页。复查系统打开 Office 文档与并发遮挡的情况，避免待确认文件被覆盖。 | 将纯 Swift 状态机回归接入 Verification/Verify-EditorImport.py。 |
| 2026-12-23 20:27 | [Codex] 全项目 swiftc 语法解析、git diff --check、文件扩展名路由和新调度状态测试均通过。执行 Verify-Portable.sh 和工程验证，复查新增交接项。 | Linux 未实测 SwiftUI/UIKit 或设备导入，状态保持开发中。 |
| 2026-12-23 20:27 | [Codex] 运行原有工程验证时用独立副本，防止覆盖 Git 中跟踪的 j-output 历史报告。复查新增 SwiftUI 依赖与 iPadOS 16.6 兼容性。 | 已检查原生文件入口、LibraryRail 请求和编辑器悬浮面板分支。 |
| 2026-12-23 20:28 | [Codex] J 工程组快速检查 7/7 通过。补充 iPad UI 测试，验证两个编辑器入口打开系统文件选择器、点取消、立即再打开和回到编辑器。 | 仅使用隔离的种子库，不读取用户文件。UI 测试在当前 Linux 环境只能做语法检查。 |
| 2026-12-23 20:28 | [Codex] 全量 Swift 语法复核完成。完善原生笔记包导入错误提示和 UI 用例的紧凑布局分支，检查新文件自动编入规则。更新交接卡，#13、#27 标为开发中。 | 保留原生安装包与源码状态区分，不改版本号，不使用打包前缀。 |
| 2026-12-23 20:29 | [Codex] Verify-Portable.sh 全部通过，含 DOCX、PPTX、XLSX、Markdown、CSV、TSV 文档模型以及空文件和损坏输入。复查首页、交接卡、原始编号和待推送范围。 | 模型结果不代表真机排版或文件导入成功。尚未 Xcode 编译，不产生 IPA。 |
| 2026-12-23 20:29 | [Codex] 将反馈检查接入日常可移植回归，在隔离副本中模拟遗漏、重复和错排第 13 项，确认三种错误均会使检查失败。补正 #27 的旧原因表述。 | 校验只保护已登记的反馈。新反馈仍须在接手时主动登记。 |
| 2026-12-23 20:29 | [Codex] 基准检查通过，删除、重复或错排 #13 均按预期失败。提交 Build 48 文件导入 WIP 和测试，快进同步 codex/owlluna-handoff 并核对远端提交与构建状态。 | 第 0 阶段已完成。下次从 #13、#27 继续，未经真机验证不要销账。 |
| 2026-12-23 20:38 | [Codex] 确认本地与 GitHub 均为 122be90，未见新接力提交。继续单主线 Build 48，查 #13、#27 相机和扫描权限，#28 导出面板与实际格式支持。 | 继续保留首页。尚未打包。 |
| 2026-12-23 20:39 | [Codex] 导出入口仍延迟 0.4 秒，页面管理部分格式直接生成。将相机、扫描、编辑器与资料库导出纳入串行展示。检查原始页面，避免删除后把照片或扫描件插到其他页。 | 编辑器只读时允许导出。保留真机确认项。 |
| 2026-12-23 20:40 | [Codex] 相机、扫描、编辑器、资料库及页面多选改为排队展示，集中处理文件生成前的选项。检查页选、格式、外部目标、文件名及现有格式写入器。 | 原格式只有 ZND 读取代码，不输出伪 ZND。保留原生 OwlLuna 整本导出，单列兼容缺口。 |
| 2026-12-23 20:42 | [Codex] 导出模型增加四种范围、文件名、格式切换和纸张格线、图片像素倍率。接入设置与目标界面、原件提示、系统文件导出。 | 检查空选、子集导出、媒体隐私、播放影片与整本导出的边界。 |
| 2026-12-23 20:44 | [Codex] 导出设置界面已接入文件、打印、系统分享目标。继续实现 PDF 适配纸张、实边笔迹、可见图层筛选，并同步变换原 PDF 链接、内部跳转和批注坐标。 | 仅影响导出副本。对中文第 57 页及官方第 120–121 页的选项做功能验证。 |
| 2026-12-23 20:44 | [Codex] 项目语法检查通过。增加导出范围、空选、命名和 PDF 适配几何的可执行测试。复跑 PDF 链接、跨页展开、HTML 预算和导入验证。 | 设置开关已接入生成过程，外部阅读器与打印仍须 Apple 设备验证。 |
| 2026-12-23 20:45 | [Codex] 导出范围与 PDF 坐标测试、PDF 导航、子文档、HTML、文件路由和弹窗状态测试通过。更新交接与 EXP-01，提交不触发编译的 WIP 节点。 | 仅完成部分 Build 48。下一项为统一面板、顶栏和收藏。保留原生整本导出提醒，ZND 写出仍待解决。 |
| 2026-12-23 20:45 | [Codex] 远端 1038de2 已核对。进入 #16–21、#25、#29。查编辑器顶栏各宽度分支、下方区域、缩放提示、常用项目和工具格的布局、命中区。 | 仅编辑器界面，保留 OwlLuna 首页和手写引擎。 |
| 2026-12-23 20:47 | [Codex] 确认顶栏原有宽度阈值优先折叠了左侧，固定工具、已选收藏各占整行，工具内容写死 460pt，更多标签仅 24pt。先做面板几何与固定机制。 | 使用真图 9.5.0 p.10/37/56 与反馈。顶栏和底部独立布局，内容滚动。钉住时允许在卡外继续触控同窗口画布。 |
| 2026-12-23 20:48 | [Codex] 已实现 44pt 标题与完成按钮、受可用高度限制的卡片、编辑器可完成浮窗底部拖柄和固定开关。检查宿主传递及现有路由。 | 固定只转交同一窗口卡外触摸，需设备验证。接着消除自定义工具固定高度，复用 fixedTile，保留替换、拖动和辅助功能。 |
| 2026-12-23 20:49 | [Codex] 固定工具已共用分类格，收藏面板已选和可选均用自适应网格，替换工具纳入同一滚动区，移除缩放提示。核查顶栏的按钮目标、文档标题附带操作和收藏入口。 | 在竖屏保留编辑器左侧，极窄分屏保留更多菜单副入口。 |
| 2026-12-23 20:50 | [Codex] 已改顶栏左右组、更多、下方可停靠收藏、标题收起时的文档动作。执行语法和差异检查，核对新代码中设置与视频等入口和模拟器用例。 | 记录待验证的实际命中、收起转场和触摸穿透。 |
| 2026-12-23 20:50 | [Codex] 全工程 Swift 语法与 git diff --check 已通过。补齐窄卡和控制区最小尺寸、页码触控及横竖屏回归用例。 | 更新 Build 48 应用与组件四处版本号。运行 Linux Swift 实际逻辑测试、IPA 门控和 UI 用例语法检查。 |
| 2026-12-23 20:51 | [Codex] 几何测试和点击序列通过，全量套件仍在跑。导出作业与应用版本复核。按当前暂存树在独立目录运行 J 工程测试。 | 隔离 j-output，避免生成样本进入公共分支。 |
| 2026-12-23 20:52 | [Codex] J 工程组快检 7/7 通过。复核发现影片切回原格式只还原了页集合，连续范围和点击顺序可能变化。检查选页结构、图层计算成本与 ZND 支持证据。 | 根据实际读写能力处理，不生成改扩展名的伪 ZND。 |
| 2026-12-23 20:52 | [Codex] 已用 SelectionSnapshot 还原页序与范围，按单次任务缓存图层定义。核对远端交接基线、Build 48 构建和产物分支有无他人推进。 | ZoomNotes 读入支持部分私有记录。缺少可验证写出规范或往返样本，EXP-01 暂不关闭。 |
| 2026-12-23 20:52 | [Codex] 远端交接仍为 1038de2，尚无 Build 48 分支。暂存检查发现新增测试和几何文件末尾各一空行，去掉并重跑差异检查。复核版本门控和当前 UI 变更。 | 同步 WIP 前核对所有受影响的测试。 |
| 2026-12-23 20:53 | [Codex] 暂存差异复检通过，IPA 门控 2/2 通过（错误版本和模拟器包的拒绝属预期）。检查编辑器导入排队后的启动目标并添加真实导出范围切换回归测试。 | 使用实际 Swift 选页状态和导出范围逻辑，确认多选和原点击顺序恢复。 |
| 2026-12-23 20:53 | [Codex] 全量 Verify-Portable.sh 退出 0，补充的影片返回选页回归测试也已通过。复核应用与组件均为 48，复跑全源语法、台账和隔离 J 测试。 | 仅 Linux 验证。下一步发布整棒到指定构建分支，未运行 UI 自动化或 iPad 实测。 |
| 2026-12-23 20:53 | [Codex] 最终差异、语法、30+16 台账和 J 工程 7/7 通过。提交 [ipa] Build 48，原子推送同一版本到交接和指定构建分支，查回远端。 | 仓库已公开，工作流限制 public 和指定标题。本次仅请求 Build 48，等待 Xcode 结果。 |
| 2026-12-23 20:54 | [Codex] 18a8b11 两个远端分支均已核对，GitHub Actions 51435798409 已进入执行。准备验真命令和给 Antigravity 的下棒交接依据。 | 等待设备构建。核查发布目录、版本校验、接力卡和第 2 棒原始笔刷/橡皮基线文件。 |
| 2026-12-23 20:54 | [Codex] 发现构建脚本末尾两条 IPA 校验仍硬编码 47。18a8b11 的应用、组件均为 48，当前构建无法通过末尾打包校验。检查脚本、旧基线和规格卡路径。 | 当前尝试保留 Xcode 诊断，等现有任务结束再做同版本纠错。后续从工程提取唯一版本号并核对分支，消除双写。 |
| 2026-12-23 20:54 | [Codex] 核对四个主目标配置分别有 Config/Info.plist 与 Config/OwlLunaWidgets-Info.plist。加入 build_version.py，先检查四个配置和分支，再进入 xcodebuild，两处打包共用其结果。 | 补测版本不匹配、测试 target 排除、分支不一致及脚本参数传递，避免后续消耗免费编译。 |
| 2026-12-23 20:55 | [Codex] 构建脚本语法及新版 IPA 门控 3/3 通过。审查 REF-A/B/C 来源并将已有内容整理为第 1 棒快速规格卡，整理第 2 棒交接检查点。 | 保留用户首页偏好和 #13 专项；仅做下棒只读核查，等待 Xcode。 |
| 2026-12-23 20:56 | [Codex] 核对中文第 7/9/10/15/57 页真实截图编号，补齐 cards/1-导入导出与编辑器.md，明确 ZND 限制。fd0cf76 的 ToolPreset、PenRoll 源码在归档，橡皮在树内，核对归档同源。 | 提交门控与交接快照到单主线，构建分支仍是 18a8b11。检查 Xcode 结果后再统一重试。 |
| 2026-12-23 23:25–23:37 | [Antigravity] 接手 Codex 进度（`codex/owlluna-handoff` @ `6a222f2`、`codex/ipad16-build48` @ `18a8b11`），调取 Build 48 首次 GitHub Actions 运行 `51435798409` 的失败报告（`origin/ci-reports:ci-report-51435798409.md`），确认全项目仅有一处真实 Xcode 编译阻断：`OwlLuna/Library/ShelfView.swift:314:9` 单链 25 个修饰符导致 Swift 类型推导超时（其余 Editor/Services/Design 新改动均已编译通过）。基于 `6a222f2`（已含自动版本门控 `build_version.py`）将 `ShelfView.dialogs` 拆分为 `notices`/`sheets`/`stateObservers`/`importRequestObservers` 四个短链函数并清理 `ShelfView.bars` 重复的 `navigationBarTitleDisplayMode(.inline)`。 | 全套本地门禁全过：`git diff --check`、`GITHUB_REF_NAME=codex/ipad16-build48 python3 -B Verification/build_version.py`（输出 `48`）、全项目 `swiftc -frontend -parse`、`test_stage_ipa.py`（3/3）、`check_feedback.py`（30+16）、完整 `Verify-Portable.sh`、隔离目录 `run_all_j.py`（7/7）。提交 `[ipa] Build 48` 原子推送至 `codex/ipad16-build48` 与 `codex/owlluna-handoff`，等待云端真编译出包并二次验真。 |
| 2026-12-23 23:51–23:55 | [Antigravity] Build 48 云端编译任务 `51465099011`（`macos-15-intel`，源码 `7fb162320c9f`）全部步骤 `success` 并自动发布至 `ipa-build-48`。本机独立拉取 `origin/ipa-build-48` 执行 `sha256sum -c SHA256.txt` 与 `python3 Verification/verify_release_ipa.py "$IPA" 48` 二次验真全部通过。 | 验真结果：`OwlLuna-Build48-iPadOS16.6-7fb162320c9f-unsigned.ipa`（大小 `28,138,471` 字节，SHA-256 `527806d957f22897ee084dde5a81e9ba01cdaf532c312527828e20f1a676fac0`），主程序与小组件均为 `iOS 16.6 / ARM64 / build 48`（未签名）。已更新本页首页、接力棒交接卡、30 项总账中 Build 48 全部 11 项及 `Docs/ZoomNotesParity/Feedback.md` 对应专项为 `已修待真机验`。仅推送至 `codex/owlluna-handoff`（保持 `codex/ipad16-build48` 严格停留在出包提交 `7fb1623`，未触发云端编译）。下一步交付 Build 48 真机复测并启动第 2 棒 Build 49。 |
| 2026-12-24 05:58 | [Antigravity] 启动第 2 棒 Build 49（分支 `codex/ipad16-build49`，基于 `codex/owlluna-handoff` @ `5c76004`）。已创建规格卡 `Docs/ZoomNotesParity/cards/2-书写图层与手势.md`，按三组推进 8 项：组 1（#11 画笔恢复原生 `PenRoll`、#12 细笔无跳变、#24 压感橡皮擦与圆形光标）、组 2（#22 隐藏图层可写、#14 图层面板去空白、#15 画笔指定图层）、组 3（#23 提色升级与纯图标按钮、#30 双击适配内容区与双指双击手势）。 | 仅开工具备单主线接力分支；暂不触发云端编译，待全部本地门禁与版本号 49 校验通过后一次推送 `[ipa] Build 49`。 |
| 2026-12-24 06:52–06:55 | [Antigravity] 第 2 棒 Build 49 全部 8 项（#11、#12、#14、#15、#22、#23、#24、#30）完成编码与 7 项本地门禁校验；首次云端编译 run `51524240178` 仅报 1 处 `PageStack.swift:1048` `PageItem.frame` 错误，修复为 `center`/`size` 后重推 `[ipa] Build 49`（`1113cafeaecd`），run `51526695086`（`macos-15-intel`）全绿通过并发布至 `ipa-build-49`（`33a2095`）。本机独立拉取 `ipa-build-49` 执行 `sha256sum -c SHA256.txt` 与 `verify_release_ipa.py "$IPA" 49` 二次验真全过。 | 验真结果：`OwlLuna-Build49-iPadOS16.6-1113cafeaecd-unsigned.ipa`（大小 `28,157,025` 字节，SHA-256 `0245b88c5a336eea766786bab5a5a985a5312f2323c07ec97e28aaff2fa5c030`），主程序与小组件均为 `iOS 16.6 / ARM64 / build 49`（未签名）。已更新首页、交接卡（指向 Build 50）及 30 项总账中 Build 49 全部 8 项为 `已修待真机验`。仅推送交接文档更新至 `codex/owlluna-handoff`（保持 `codex/ipad16-build49` 严格停留在出包提交 `1113caf`）。下一步交付 Build 49 真机复测，下一棒进入第 3 棒 Build 50（视频浮窗与截图 #1–#10）。 |
| 2026-12-24 07:58 | [Antigravity] 启动第 3 棒 Build 50（分支 `codex/ipad16-build50`，基于 `codex/owlluna-handoff` @ `b11b6c4`）。已创建规格卡 `Docs/ZoomNotesParity/cards/3-视频浮窗与截图.md`，按三组推进 10 项：组 1（#1 截图时间标签移回左上外侧吸附联动、#6 记住上次截图尺寸）、组 2（#2 B 站顶栏仅留网页打开+底栏切换播放器+小窗可用、#3 未点入态禁 WKWebView 交互纯移动、#4 B 站原生进度与音量去重、#5 四角缩放防穿透切集、#7 未点入不显示底部进度条）、组 3（#9 YouTube 默认直接进官方播放器、#8 合规铺满视口、#10 YouTube 截帧+字幕捕获）。 | 暂不触发云端编译，待全部 10 项、版本号 50 与 7 项本地门禁全绿后一次推送 `[ipa] Build 50`。 |
| 2026-12-24 08:31–08:34 | [Antigravity] 第 3 棒 Build 50 全部 10 项（#1–#10）完成编码与 7 项本地门禁校验；首次云端前检 run `51542144800` 在 macOS 专有单测 `OwlLassoObjectsTests.swift:149` 命中旧内嵌标签坐标断言，更新为外侧正上方坐标并补充记住截图尺寸断言后重推 `[ipa] Build 50`（`43c4b060904b`），run `51543600218`（`macos-15-intel`）全绿通过并发布至 `ipa-build-50`（`366bc12`）。本机独立拉取 `ipa-build-50` 执行 `sha256sum -c SHA256.txt` 与 `verify_release_ipa.py "$IPA" 50` 二次验真全过。 | 验真结果：`OwlLuna-Build50-iPadOS16.6-43c4b060904b-unsigned.ipa`（大小 `28,164,989` 字节，SHA-256 `0add6836713980a2fcfc7563a00b9f3b1c4a3a6d36dd1ed47355a2de221bd0fb`），主程序与小组件均为 `iOS 16.6 / ARM64 / build 50`（未签名）。已更新首页、交接卡（指向 Build 51）、30 项总账中 #1–#10 与 `Feedback.md` 中 `VID-01` 为 `已修待真机验`。仅推送交接文档更新至 `codex/owlluna-handoff`（保持 `codex/ipad16-build50` 严格停留在出包提交 `43c4b06`）。下一步交付 Build 50 真机复测，下一棒进入第 4 棒 Build 51（#26 符号库与其余编辑弹窗）。 |
| 2026-12-24 10:57 | [Antigravity] 经用户批准，正式将单主线接力体系扩展为 **Antigravity ↔ Codex ↔ Muse（Muse Code）三方单主线接力**，同步更新 `AGENTS.md` 与 `OwlLuna-MultiAgent-Guide-ZH.md`，约定日志前缀 `[Antigravity]` / `[Codex]` / `[Muse]`。 | 严格维持同一时刻仅 1 个 Agent 修改仓库、仅在 `codex/ipad16-buildXX` 整棒完成时以 `[ipa] ` 前缀触发编译。下一棒第 4 棒 Build 51（#26 符号库与 4A–4D 编辑弹窗重构）随时可由 Muse / Codex / Antigravity 任一方从 `codex/owlluna-handoff` 切出 `codex/ipad16-build51` 接棒。 |
| 2026-12-24 11:17 | [Muse] 接手第 4 棒 Build 51（单主线接力）。`git fetch` 复核 `origin/codex/owlluna-handoff` 仍为 `dc9411b`，`cards/` 仅 1/2/3 号卡、远端无 `codex/ipad16-build51` 分支，**远端未见 Antigravity 规格卡**，故按官方 ZoomNotes 9.5.0 手册真图（下载至 /tmp 核对 p.40/58–65/74–82/88–96/103–118，未入仓）与去伪存真规范自撰验收卡，后续若其规格卡推送再对账合并。已按序读 `AGENTS.md`、首页交接卡与文末日志、去伪存真规范、`INV` 盘点、`REF-B.md`、`Feedback.md`；本地切 `codex/ipad16-build51`，新建 `Docs/ZoomNotesParity/cards/4-符号库与编辑弹窗.md` 写清 4A–4D 范围与证据缺口。 | 按 4A→4B→4C→4D 小步推进，每子组普通提交（不带 `[ipa]`）；整棒完成升 4 处版本号 51、跑通 7 项本地门禁后才以 `[ipa] Build 51` 触发一次 Actions 并二次验真。#26 保持「待修/开发中」，出包后才标「已修待真机验」。 |
| 2026-12-24 11:15 | [Antigravity · Gemini 4 (档位 Low / Effort 0.15)] 启动第 4 棒 Build 51（分支 `codex/ipad16-build51`，基于 `codex/owlluna-handoff` @ `dc9411b`）。已完成全部目标弹窗源码与官方真图盘点，创建规格卡 `Docs/ZoomNotesParity/cards/4-符号库与编辑弹窗.md`，按 `4A → 4B → 4C → 4D` 四子组串行推进（中间提交不加 `[ipa] ` 前缀）。 | 严格保留 OwlLuna 首页布局、`Tokens.swift` 配色与 `PanelChrome` 外壳，不触碰 Build 43–50 已封板逻辑。 |
| 2026-12-24 11:20 | [Antigravity · Gemini 4 (档位 Low / Effort 0.15)] | 第一阶段（官方调研+规格卡）已推送；Muse 请从 4A 接棒，未改任何 Swift 源码。 |
| 2026-12-24 11:21 | [Muse] 对账合并：复核 `codex/owlluna-handoff` 已前进至 `aafeb3c`（Antigravity 规格卡），远端 `codex/ipad16-build51` @ `398f4ff` 确为 [Muse] 所推；验收卡改以 Antigravity 规格卡为底稿并附 [Muse] 真图细节，交接日志补录其两行记录，不覆盖、不强推。 | 从 4A 开始施工。 |
| 2026-12-24 11:29 | [Muse] 4A 完成：符号库按 9.5.0 p.82 重构为 `符号 \| 暂存` 分段（暂存=剪辑库）、420pt 宽、双列预览方卡（名称+创建时间+分组/对象数、选中芥末黄描边）、底部 `+ \| ≡ \| 选择` 操作栏与多选批量（放置所选/导出归档 JSON/收藏/删除确认），保留盖章拖放、持续放置、分组与旧符号/内置字形条带；工具总表加命令搜索与分类跳转并去除双标题；贴纸抽屉全中文化。改动文件语法解析与 `git diff --check` 通过。 | 继续 4B；真机待验符号拖放落位、多选批量与暂存分段呈现。 |
| 2026-12-24 11:32 | [Muse] 4B 完成：`PaperDrawer` 顶栏统一 `Color.primaryCloth`+完成按钮、新增 `纸张模板 \| 尺寸与边距 \| 线条与阅读 \| 默认与子页` 四段跳转条（单滚动不隐藏功能）、自备纸张相关文案中文化；文档属性新增「结构概览」（子页面/书签计数、图层自定义状态、日程入口）。页面管理器已有 `页面 \| 书签 \| 目录 \| 子页面` 分段、页码直达、网格/列表与底部批量操作，文案走既有 zh-Hans 本地化，未改本地化键。语法解析与 `git diff --check` 通过。 | 继续 4C；真机待验纸张四段跳转与属性概览计数。 |
| 2026-12-24 11:35 | [Muse] 4C 完成：编辑菜单新增分类筛选条与按分类即时搜索（全部+16 分类，选区不变）；对象枢纽去除 E01–E08 编号泄漏改为纯中文图标页签（44pt、芥末黄选中态）；文字「更多格式」接入 `PanelChrome` 顶栏与完成按钮、控件升 44pt（未改 `OwlFormulaNode.swift`）；形状面板新增实时形状预览与「填充/描边与几何」分段标题；表格六标签升 44pt、面板宽收至 440pt。语法解析与 `git diff --check` 通过。 | 继续 4D；真机待验筛选后命令可用性与形状预览同步。 |
| 2026-12-24 11:38 | [Muse] 4D 完成：图片蒙版面板补 `PanelChrome(done: close)` 并分段整理「蒙版/透明/透视/压缩」、四角手柄升 44pt 热区；抓图底部工具条统一 OwlLuna 配色（board 底+hairline 描边、芥末黄选区框）；视图书签顶栏统一 primaryCloth；放大窗设置与识别面板接入 `PanelChrome`；录音列表全面中文化。语法解析与 `git diff --check` 通过。 | 整棒收口：升版本号 51 并跑全部本地门禁；真机待验蒙版四角拖动、抓图落位、书签演示与录音定位。 |
| 2026-12-24 11:42 | [Muse] 第 4 棒 Build 51 整棒完成，4 处 `CURRENT_PROJECT_VERSION` 升至 51。本地门禁全过：`git diff --check`、`GITHUB_REF_NAME=codex/ipad16-build51 python3 -B Verification/build_version.py`（输出 51）、全仓 `swiftc -frontend -parse`（Swift 6.2；6.0.3 下仅 2 个既有文件因 6.2 语法失败，非本棒改动）、`test_stage_ipa.py`（3/3）、`check_feedback.py`（30+16）、完整 `Verify-Portable.sh`（退出 0）、隔离副本 `run_all_j.py`（7/7）。 | 以 `[ipa] Build 51` 推送 `codex/ipad16-build51` 触发一次 Actions，同一最终树同步 `codex/owlluna-handoff`；出包后拉取 `ipa-build-51` 做 SHA-256 与 `verify_release_ipa.py` 二次验真，#26 届时标「已修待真机验」。 |
| 2026-12-24 11:47 | [Muse] Actions run `51578014077` 失败：仅 1 处真实编译错误 `OwlEditMenu.swift:3646 cannot find type 'SectionID' in scope`——4C 给编辑菜单加的筛选状态被同名声明误加到 `OwlEditorWiringHost`。已删除误加声明（编辑菜单内筛选状态保留），语法解析复过。 | 以 `[ipa] Build 51` 修复提交重推两分支再触发一次编译。 |
| 2026-12-24 12:07 | [Muse] Build 51 云端编译 run `51578920348`（`macos-15-intel`，源码 `0cc79398a8f7`）全部步骤 `success` 并发布至 `ipa-build-51`（`24447d9`）。本机独立拉取执行 `sha256sum -c SHA256.txt` 与 `verify_release_ipa.py "$IPA" 51` 二次验真全过。 | 验真结果：`OwlLuna-Build51-iPadOS16.6-0cc79398a8f7-unsigned.ipa`（大小 `28,287,158` 字节，SHA-256 `9455638afd91aebf7c70ffb0f0fac95318eb511b90e0ded8de2e6b2a625481d6`），主程序与小组件均为 `iOS 16.6 / ARM64 / build 51`（未签名）。已更新首页、交接卡（指向 Build 52）及 30 项总账 #26 为 `已修待真机验`。仅推送交接文档更新至 `codex/owlluna-handoff`（保持 `codex/ipad16-build51` 严格停留在出包提交 `0cc7939`）。下一步交付 Build 51 真机复测，下一棒进入第 5 棒 Build 52（外层主设置）。 |
| 2026-12-24 12:19 | [Muse] 接手第 5 棒 Build 52（外层主设置，SET-01，单主线接力）。用户 20:18（CST）决定：Build 51 #26 保持「已修待真机验」不先真机验、直接开本棒后面合并一起测；Switch 暂缓不动、符号导出维持 JSON 归档、编辑菜单逐命令全文检索为顺手项不阻塞主线。`git fetch` 复核 `origin/codex/owlluna-handoff` 仍为 `3d66083`、远端无 `codex/ipad16-build52`；已按序读 `AGENTS.md`、首页交接卡与文末日志、去伪存真规范、`REF-C.md`、`INV` 盘点、`Feedback.md` 与 MultiAgent Guide 第 5 棒排期，并下载官方 9.5.0 手册至 /tmp 核对 p.126 主设置真图（未入仓）。本地切 `codex/ipad16-build52`，新建 `Docs/ZoomNotesParity/cards/5-外层主设置.md` 写清 5A/5B 子组与证据缺口。 | 按 5A→5B 小步推进，每子组普通提交（不带 `[ipa]`），顺手项独立提交；整棒完成升 4 处版本号 52、跑通 7 项本地门禁后才以 `[ipa] Build 52` 触发一次 Actions 并二次验真。SET-01 出包后标「已修待真机验」，#26 状态不变。 |
| 2026-12-24 12:31 | [Muse] 5A 完成：外层主设置按 9.5.0 p.126 改为 Done 顶栏+「分类」列表（通用/防误触/触控笔/界面/绘图/工作区/自动备份/关于，图标瓷砖+`>`、行高 ≥52pt、工作区行显示当前名），点行进分类子页；既有 16 区按 REF-C 迁移表归类（通用=纸张/录音/日记/历史/最近删除/搜索/iCloud，防误触=输入+手指手势，触控笔=Apple Pencil 双击/捏合，绘图=平滑/形状/圈选/涂抹擦除自原笔区拆分），设置项、存储键与 accessibilityIdentifier 一项不改。改动文件语法解析与 `git diff --check` 通过。 | 继续 5B；真机待验分类导航、设置保存与重开。 |
| 2026-12-24 12:34 | [Muse] 5B 完成：界面（外观/笔托盘/App 图标）、自动备份（既有备份/恢复/自动备份全集）、关于（版本/隐私/支持/源码/致谢）随 5A 分类骨架归类保留；工作区列表按 9.5.0 p.126 下图拆「主工作区/工作区」两分区，当前项 ✓、编辑改 ⓘ 44pt 热区、点名切换与左滑删除规则不变（主工作区不可删、当前先切走才能删），新建/预设区保留。改动文件语法解析与 `git diff --check` 通过。 | 做顺手项（编辑菜单逐命令全文检索）独立提交；真机待验工作区切换/编辑/删除与备份恢复。 |
| 2026-12-24 12:36 | [Muse] 顺手项完成：编辑菜单搜索由按分类标题匹配改逐命令全文检索（每分类建实际命令名索引，命中命令名显示所属分类，分类标题仍可搜），占位文案改「搜索编辑功能（命令或分类）」。Switch 未动、符号导出维持 JSON（用户决定）。语法解析与 `git diff --check` 通过。 | 整棒收口：升版本号 52 并跑全部本地门禁。 |
| 2026-12-24 12:42 | [Muse] 第 5 棒 Build 52 整棒完成，4 处 `CURRENT_PROJECT_VERSION` 升至 52。本地门禁全过：`git diff --check`、`GITHUB_REF_NAME=codex/ipad16-build52 python3 -B Verification/build_version.py`（输出 52）、全仓 `swiftc -frontend -parse`（Swift 6.2 临时工具链）、`test_stage_ipa.py`（3/3）、`check_feedback.py`（30+16）、完整 `Verify-Portable.sh`（退出 0，补装 python-pptx/docx 后）、隔离副本 `run_all_j.py`（7/7）。 | 以 `[ipa] Build 52` 推送 `codex/ipad16-build52` 触发一次 Actions，同一最终树同步 `codex/owlluna-handoff`；出包后拉取 `ipa-build-52` 做 SHA-256 与 `verify_release_ipa.py` 二次验真，SET-01 届时标「已修待真机验」，#26 状态不变。 |
| 2026-12-24 12:59 | [Muse] Build 52 云端编译 run `51586704142`（`macos-15-intel`，源码 `fc2e1d6924fc`）全部步骤 `success` 并发布至 `ipa-build-52`（`20ab4e5`）。本机独立拉取执行 `sha256sum -c SHA256.txt` 与 `verify_release_ipa.py "$IPA" 52` 二次验真全过。 | 验真结果：`OwlLuna-Build52-iPadOS16.6-fc2e1d6924fc-unsigned.ipa`（大小 `28,360,150` 字节，SHA-256 `634c2ce194f4e581b60daf4a25ff89358e40016d4f83bd30f8dd680c108c980d`），主程序与小组件均为 `iOS 16.6 / ARM64 / build 52`（未签名）。已更新首页、交接卡（指向 Build 53）及 `Feedback.md` 中 SET-01 为 `已修待真机验`（#26 状态不变，合并一起测）。仅推送交接文档更新至 `codex/owlluna-handoff`（保持 `codex/ipad16-build52` 严格停留在出包提交 `fc2e1d6`）。下一棒进入第 6 棒 Build 53（首页侧栏分类+总回归）。 |
| 2026-12-24 13:50 | [Muse] 接手第 6 棒 Build 53（首页侧栏分类+总回归，HOME-02，单主线接力）。用户 21:49（CST）下令开始第六棒。`git fetch` 复核 `origin/codex/owlluna-handoff` 仍为 `217cac2`、远端无 `codex/ipad16-build53`；已按序读 `AGENTS.md`、首页交接卡与文末日志、去伪存真规范、`REF-A.md`、`INV` 盘点、`Feedback.md` 与 MultiAgent Guide 第 6 棒排期，并下载官方 9.5.0 手册至 /tmp 核对 p.7–21 首页真图（未入仓）。既有侧栏已具备全部/收藏/最近删除/书架/智能书架/标签，本棒仅补「最近打开」「未分类」两分类（只读筛选、不动归属），本地切 `codex/ipad16-build53`，新建 `Docs/ZoomNotesParity/cards/6-侧栏分类与总回归.md`。 | 按 6A 侧栏分类→6B 总回归核对小步推进，普通提交不带 `[ipa]`；整棒完成升 4 处版本号 53、跑通 7 项本地门禁后才以 `[ipa] Build 53` 触发一次 Actions 并二次验真。HOME-02 出包后标「已修待真机验」，#26/SET-01 状态不变，51/52/53 合并真机测。 |
| 2026-12-24 13:58 | [Muse] 6A 完成：侧栏第一区在「全部笔记」后新增「最近打开」（`lastOpenedAt != nil`）与「未分类」（`folder == nil`）两分类，含计数、图标、空状态与窄栏 ThumbIndex 同步页签；`LibraryScope` 新增 `.recent`/`.unfiled` 并贯通 `ShelfFilter` 筛选、标题、showsFolder 与收藏优先分组。筛选只读记录字段，切换不移动文件、不改归属，点「全部笔记」返回全部；首页布局、卡片与原入口未动（HOME-01）。改动 6 文件语法解析与 `git diff --check` 通过。 | 继续 6B 总回归核对；真机待验分类切换、返回全部、重开与归属不变。 |
| 2026-12-26 18:44 | [Antigravity · 具体模型名未注入环境 (档位 High / Effort 1.00)] 用户批准净室重铸五阶段规划后完成阶段 R1：新增云端 iPad 模拟器 zh-Hans 全界面自动点击截屏流水线（`OwlVisualAuditTests.swift` + `Run-VisualAudit.py`）与零英文漏译门禁（`check_chinese_ui.py`，补齐 44 条中文翻译）；解除 `PanelChrome` 完成按钮 `TrayHoldGate` 吞点击拦截，修复 `OwlPresenter` 分屏阻塞与残留气泡清场及编辑器选择器入队前主动清场；将分享导出与页面管理升级为锚定紧凑 Popover；按 ZoomNotes 9.5.0 真图重铸 5 列方块网格 `ToolsCard`、五合一 `PenOptions`（样式/自定义/图层/尺规/收藏）、紧凑四段式 `OwlLayersPanel` 与双列白底大方卡符号库。全套 7 项本地门禁全过。 | 升版本号 54 并推送 `codex/ipad16-build54` 触发 Actions 真 Xcode 编译与 iPad 模拟器真图走查。 |
| 2026-12-26 18:57 | [Antigravity · 具体模型名未注入环境 (档位 High / Effort 1.00)] 首轮 Actions 编译抓出 `EditorView.swift` 漏落盘 `fileprivate func closeFloatingPanelsBeforeSystemPicker()`（其余全部重铸文件零错误通过）；已补齐函数并清理 `Verification/j-output` 缓存，重推触发 Build 54 真编译与 iPad 模拟器真图走查。 | 等待 `ipa-build-54` 与 `ci-reports` 模拟器截图回传。 |
| 2026-12-26 19:13 | [Antigravity · 具体模型名未注入环境 (档位 High / Effort 1.00)] 第二轮 Actions 编译仅剩唯一 1 处重载错误 `ToolsCard.swift:134 extra argument width in call`（`EditorView` 等其余 355 个文件全部通过）；已拆分为标准 `.frame(width: 392).frame(idealHeight: 500, maxHeight: 580)` 并全仓排查无同类混用，重推触发 Build 54 出包与 iPad 模拟器真图走查。 | 等待 `ipa-build-54` 与 `ci-reports` 模拟器截图回传。 |
| 2026-12-27 08:10 | [Antigravity · 具体模型名未注入环境 (档位 High / Effort 1.00)] 第三轮 Actions 编译至最后一批仅剩唯一 1 处 `PenOptions.swift:346 tint is a get-only property`（其余 14 个编译批次全部通过）；已修正为 `$0.setTint(preset.tint)` 并重推触发 Build 54 IPA 打包与 iPad 模拟器真图走查。 | 等待 `ipa-build-54` 与 `ci-reports` 模拟器截图回传。 |
| 2026-12-27 08:46 | [Antigravity · 具体模型名未注入环境 (档位 High / Effort 1.00)] Build 54（净室重铸阶段 R1，源码 `c32cc4873801`）云端 Actions run `52079472741`（`macos-15-intel` / Xcode 26.3）全部步骤 `success` 并发布至 `ipa-build-54`（`4abf5a3`）。本机独立拉取执行 `sha256sum -c SHA256.txt` 与 `verify_release_ipa.py "$IPA" 54` 二次验真全过：`OwlLuna-Build54-iPadOS16.6-c32cc4873801-unsigned.ipa`（大小 `28,530,943` 字节，SHA-256 `4c179149465e5ad21958f0bad60c067fbba236a3544bfa28a6a4f827796ce2bc`，主应用与小组件均为 `iOS 16.6 / ARM64 / build 54` 未签名）。已为 `Run-VisualAudit.py` 补齐 `TimeoutExpired` 部分截图回收容错，更新首页、交接卡与 `Feedback.md`（HOME-02 标 `已修待真机验`），快进推送至 `codex/owlluna-handoff`。 | 交付 Build 54 真机测试；下一阶段进入净室重铸 R2（单一选区状态机 + 编辑菜单拆解防闪退 + Apple Silicon `macos-15` 快速模拟器真图回传）。 |
| 2026-12-28 08:51 | [Codex] 用户要求核对最新规划和成果并接手。已保留旧目录三行未提交日志，另从远端 8db332e 建立单一 Build 55 工作树。核对交接、分支、仓库计划、Build 54 发布及校验。 | 不补编 48–53，不修改旧目录。只基于最新 R1 继续 R2。 |
| 2026-12-28 08:51 | [Codex] 已核验 54 源码 c32cc48、运行 52079472741、产物 4abf5a3。主程序及组件 iOS 16.6 / ARM64，28,530,943 字节，SHA-256 与远端一致。仅交接首页列有 R1 和 R2，检查远端其它记录及本地选区同步点。 | R3–R5 尚无可执行分项，不冒填。GitHub 署名 BEIMUX，日志为 Antigravity。 |
| 2026-12-28 08:52 | [Codex] 复查 R1 后的选区，发现 PageStack 保有两份字典，EditorSession 另发多个计数与 ID，多选过滤后 clearInkSelection 可能清掉新状态。查手册、编辑菜单稳定性测试和归档。 | 先建立 R2 验收卡、单一选区测试及分阶段记录。 |
| 2026-12-28 08:53 | [Codex] 比对现行排期与交接卡发现排期仍止于 53、R1–R5 仅在首页出现。为 R2 建验收卡，补齐最新排期与反馈指针，保留旧编号及未获知的阶段。 | 以官方 60–65 页、中文 27/29/30 的参考图为依据。测试先验证选区转换与同数量换页、清空、过滤和恢复。 |
| 2026-12-28 08:54 | [Codex] 计划与验收卡已入仓，30+16 条检查通过。编写纯 Swift 状态转换测试，随后收敛 EditorSession、PageStack、OwlABWorkspace 与编辑命令。 | 事件遵守单选、多选、套索互斥，单独清理其中一路不清另一条，恢复时剔除不存在的对象。 |
| 2026-12-28 08:55 | [Codex] Swift 状态测试已通过 10,000 轮转换。接入会话、画布、过滤、组与标签恢复。更新旧检查中的分散赋值断言为同源读取校验。 | 验收目标包括同计数换对象、页删除、重开、键盘删除和复制。 |
| 2026-12-28 08:55 | [Codex] 工作树、可查 GitHub 提交与近期议题、会话附件和可访问云端 Pages 中均未找到后续三阶段细则。已接入选区，运行全仓语法、跨页与剪贴板测试、历史检查。 | 个人电脑无本地连接，云端文档为早期交互参考。单一选区节点通过后保存到交接分支。 |
| 2026-12-28 08:56 | [Codex] 全仓 Swift 语法、交互检查、跨页混选、剪贴板复制、历史公式与菜单约束通过。提交并推送 R2 选区工作节点。 | WIP，尚无 Build 55 安装包。下一项拆分编辑菜单并消除弹窗延迟回调。 |
| 2026-12-28 08:56 | [Codex] 远端交接已核对 1ce26e5。检查菜单的各 sheet、抓图后分享、跨面板切换与长按动作，核对控制器的关闭回调。 | 保留命令与搜索。运行时需防止全屏抓图导致母面板消失时清空在途请求。 |
| 2026-12-28 08:57 | [Codex] 定位到编辑菜单同时绑定七个 sheet 和全屏抓图，抓图后用固定 350ms 弹分享，母视图消失还会清空抓图。先给弹窗切换写可执行测试。 | 将七个 sheet 收拢到一个项目枚举，分享和剪辑库由 onDismiss 串行交接，异步任务跟随菜单取消。 |
| 2026-12-28 08:58 | [Codex] 菜单弹窗流程已通过 5,000 轮测试。将 3,782 行文件拆为对象命令、页面命令、菜单主视图、子面板、图像编辑和接线宿主。核查跨文件私有方法、协议接线与旧检查。 | 抓图后分享和长按菜单转剪辑库用关闭回调，子面板直接在同宿主切换。 |
| 2026-12-28 08:58 | [Codex] 旧交互检查在拆分后未读 OwlEditorWiringHost，找不到剪贴板来源校验。补读六个文件，保持原断言不变。 | 复跑交互、视频面板、剪贴板、中文门控，检查模拟器截图真实命中条件。 |
| 2026-12-28 08:58 | [Codex] 菜单、跨页、剪贴、视频面板与 1622 词条测试通过。复核 Build 54 笔感、压感橡皮、截图采集、工程配置。 | 目标为 12 个核心场景，另保留指定写入图层附图。须能识别零图、缺图、运行超时及裁顶。 |
| 2026-12-28 08:59 | [Codex] 核对笔层：普通宽度走原生 PencilKit，极细笔按比例变换，橡皮在 PageStackViews 根据触压调光圈。记录菜单分拆及 5,000 轮结果，推送第二个恢复点。 | 下一项执行实际线宽代数与橡皮轨迹验证，修补模拟器审计。仅推源码和记录。 |
| 2026-12-28 09:04 | [Codex] 恢复 R2。GitHub 与本地同为 4b3c001，确认没有并行接棒。检查线宽计算、压感控制、截图路径、导入和页面标识。 | 先做笔迹验证和模拟器采集修正。仅在本阶段集成后编译。 |
| 2026-12-28 09:05 | [Codex] 极细笔预览已保存触摸样本，但丢失原始笔设置。补充实际 ToolPreset 宽度公式、原始笔尖列表、橡皮压力上下限回归，再修复落笔取值。 | 验证普通笔不做缩放，极细笔使用落笔快照。保留原压力识别器和纹理算法。 |
| 2026-12-28 09:06 | [Codex] 原包笔尖及 48,006 组宽度数学测试通过。新增橡皮回归在第 28 行复现旧最小宽度高于新最大宽度时，实际擦除宽度越界。 | 压力与速度路径均约束最小值，细线落盘复用预览时笔参数，包括指定图层。 |
| 2026-12-28 09:08 | [Codex] 复核修正后的橡皮压力与速度测试通过。检查落笔透明度和切笔路径、视觉审计的可用入口与工作流。 | 防止原生笔切到细笔后误做缩放，检查本次运行的 12 张中文实图。 |
| 2026-12-28 09:08 | [Codex] 细笔缩放增加透明墨迹条件。工作流拟改用标准 macos-15 并将审计结果写入 ci-reports。 | 复查分支与标签、测试方法名、中文入口及日志。实现按本次生成时间、截图清单与真实控件核查。 |
| 2026-12-28 09:11 | [Codex] 恢复 Build 55，检查 GitHub 并对照工具栏的长按、插入菜单和文件选择器真实标识。 | 本次优先恢复截图与交互测试。仅在集成后启动一次设备构建。 |
| 2026-12-28 09:12 | [Codex] 远端仍为 4b3c001，Build 55 未创建。工程版本更新为 55，审计脚本只接受单次运行的清单，分开判断截图完整性和 XCTest 结果。 | 修正测试入口，逐张保存结果，增加旋转、文件浏览器与分段选择验证。 |
| 2026-12-28 09:12 | [Codex] 更新 OwlVisualAuditTests，去除不可点控件的盲点和错误工具页兜底。长按打开笔页，符号库经插入菜单打开，导入须同时命中浏览位置与取消按钮。 | 使用临时文件组合核验过期、缺图、裁顶和双目录混图，运行 Swift 解析与预检。 |
| 2026-12-28 09:12 | [Codex] Swift 6.2.3 全工程语法、中文 1622 词条、反馈 30+16、Build 55 版本及三组截图脚本测试通过。 | 在隔离目录运行 run_all_j、打包回归和完整 Verify-Portable，避免改写仓库内原有报告。更新交接并推送第三个源码恢复点。 |
| 2026-12-28 09:13 | [Codex] 修掉新增测试末尾空行，git diff --check 通过。隔离目录打包负例测试、J 工程组通过，完整可移植测试正在运行。复查编辑菜单跨文件引用、关联视频卡与图层锁保护。 | 保存笔迹和界面测试恢复点到交接分支，验证标准 macos-15 工作流更新权限。 |
| 2026-12-28 09:14 | [Codex] 第三个恢复点 da08b21 已推送，远端一致。全量 Verify-Portable、J 工程组与打包回归通过，覆盖菜单、选区、宽度、压力、剪贴、视频手势、文件模型。 | 核对公开仓库与目标分支后将 Build 55 集成提交同时快进交接与构建分支。仅触发这一阶段的免费标准 macOS 构建。 |
| 2026-12-28 09:14 | [Codex] Build 55 源码 41970006ed09 两分支已核同。GitHub Actions 运行 52263972561 已入队。 | 检查设备编译和 IPA 发布结果。独立复核架构、版本、大小、SHA-256、分支来源。模拟器测试另行记录。 |
| 2026-12-28 09:15 | [Codex] 核对接力 SOP，旧段落仍写默认 Intel。检查反馈索引与 Build 55 专项关联。 | 同步现行 runner 和截图验收方法，记录 55 本地证据与待真机操作，保留历史发行环境和各项原编号。 |
| 2026-12-28 09:16 | [Codex] 更新协作指南、R2 验收卡、REG-01。check_feedback.py 仍为 30 项原始反馈与 16 条约束，git diff --check 通过。 | 运行 52263972561 正在等待 GitHub 分配机器。核对调度标签和状态，不重复派发。 |
| 2026-12-28 09:20 | [Codex] GitHub 公开接口确认 labels 为 macos-15，runner_name 暂空，Actions 状态页正常。核对仓库测试样本与排期。 | 记录排队期间的恢复链接，交接分支先保存验收卡与反馈索引，不再申请构建。 |
| 2026-12-28 09:30 | [Codex] 交接推送 2014150 已核实。09:30 发现 52263972561 从 queued 转为 cancelled，未返回编译步骤。 | 先核查取消原因、分支状态和是否已有协作者触发构建，避免重复。 |
| 2026-12-28 09:30 | [Codex] GitHub 明确报告 hosted runner 多次未接单及 macOS arm64 容量不足，实际设备编译 0 次。复核远端无他人改动、无 IPA。Build 54 Intel 设备编译耗时 16 分 46 秒，模拟器在 900 秒超时。 | 本轮 Build 55 自动构建改用标准 macos-15-intel，其他阶段与手动选择仍可使用 Apple Silicon。将模拟器预算调到 1800 秒、任务上限 55 分钟。复测脚本和工作流，再触发同阶段构建。 |
| 2026-12-28 09:31 | [Codex] 工作流 YAML、版本 55、三组审计回归与变更格式检查通过。 | 仅调整本轮调度与截图超时。应用代码与 41970006ed09 相同。 |
| 2026-12-28 09:31 | [Codex] e0c5fc61fdc4 两分支已核对。运行 52266719832、任务 161633421367 已于 09:31 UTC 获得标准 macos-15-intel。 | 跟踪首次实际 Xcode 编译，分别检查 IPA 和模拟器结果。 |
| 2026-12-28 09:48 | [Codex] 09:48 检查，Xcode 设备编译、发布 ipa-build-55、上传安装包与日志均已成功，模拟器正在执行。 | 从 GitHub 拉取成品，在新目录独立验签名状态、版本、主程序及组件架构和哈希。 |
| 2026-12-28 09:48 | [Codex] ipa-build-55 @ 947f7b63cb4b，源 e0c5fc61fdc4，28,533,997 字节。sha256sum 与 verify_release_ipa.py 均通过，主程序、小组件同为 iOS 16.6 / ARM64 / 55。已给用户 GitHub 下载直链。 | 另经匿名 HTTP 验证用户下载路径。更新首页与交接卡，保持模拟器和真机状态独立。 |
| 2026-12-28 09:49 | [Codex] 匿名访问下载直链与分支的 SHA-256 一致，包内 DTXcode 2630，无签名目录与描述文件。发现版本记录止于 47，按 Git 历史与原交接核对 48–55。 | 补历史分支和验收卡索引，53 为 65acd61 阶段性源码、由 54 带入。设备通过与真机待验分开。 |
| 2026-12-28 09:50 | [Codex] 远端 48–52、54、55 各发布分支可查，未发现 53 单独 IPA。已补 8 行版本记录并更新交接卡。 | 交接仍是 e0c5fc6。推送下载与双重校验结果，继续跟踪模拟器。 |
| 2026-12-28 10:19 | [Codex] 交接 e540fb9 已核同。10:18 模拟器审计结束，正在上传 CI 报告。该步骤允许失败，必须以实际日志为准。 | 核对 VISUAL_AUDIT、XCTest 报错、设备包与截图清单。 |
| 2026-12-28 10:19 | [Codex] 读取任务 161633421367 详细日志。模拟器约 26 分钟后才进入用例。10:14:44–10:17:58 编辑菜单三轮开关滚动、固定标题、切橡皮和画笔通过（193.946 秒）。导入测试刚找到 editor.more 就超时。截图用例未开始，0/12。 | 下一大阶段先跑截图并即时收集，随后 test-without-building 复用已编译的 UI 测试目标。为模拟器编译和测试合计留 45 分钟上限，报告中列出用例结果。仅更新后续脚本，不重打 55。 |
| 2026-12-28 10:20 | [Codex] 截图先行和测试复用已实现，单个模拟器预算共用，超时按进程组结束。增加 Actions 警告与报告单项结果。 | 用本地临时测试命令模拟成功、失败和超时，核对截图收集时机、返回码和工作流脚本。 |
| 2026-12-28 10:20 | [Codex] 工作流 YAML 与 bash -n、截图三组回归、模拟成功/失败/超时及收图先后顺序通过。交接仍为 e540fb9，源码 e0c5fc6，IPA 947f7b6。 | R2 设备交付完成，模拟器菜单已过，导入未完成，截图 0/12。将实测和后续测试脚本同步到交接分支，勿补编。下一棒先复核真机和 R3 原始范围。 |
| 2026-12-28 15:37 | [Codex] 用户要求继续下一阶段。已同步 GitHub，交接 1e8152c，暂无 56 分支。新建独立工作树。 | 查最新规划和反馈、官方参考卡、文件导入实现与测试。R3 未见正式细目时，按用户既有优先项及上轮断点推进。 |
| 2026-12-28 15:37 | [Codex] 未收到 R3–R5 原规划。检查发现编辑器依赖 showingFilePicker 单一布尔值，OwlPresenter 取走请求后未确认系统窗口出现，且 fileTarget 可变。插入菜单中部的文件行距顶较远。 | 本轮按 #13 与 IMP-01/02/06/07 执行，保留原首页、七种资料库去向、相册和视频手势。评估 UIKit 回调、PDF 实际插页与持久性测试。 |
| 2026-12-28 15:51 | [Codex] 用户补充曾提供 ZoomNotes 录屏拆分资料，Antigravity 据此调整规划。 | 复查资料出处、GitHub 全部分支与历史、云端附件和旧排期。文件导入为既有 #13，暂不认定为原定 R3。 |
| 2026-12-28 15:52 | [Codex] 找到独立资料分支 docs/zoomnotes-reference @ 29cc129，含《ZoomNotes 产品功能与交互参考规格书》和 23 张 JPG，交接主线未直接包含。 | 核对来源、阶段划分、各图与现行源码，查明和 Antigravity 改动的关系。 |
| 2026-12-28 15:52 | [Codex] 确认规格书源于 20:24 录屏，含 18 段索引、8 项重点与 §6.3 P0–P2。资料提交时间为 12 月 27 日 15:12 UTC，晚于 08:46 UTC 的 R2 交接。 | 核看 23 张参考图、完整规格、分支提交与本项目实现。确认是否存在另行上传的调整计划，不将录屏中的工具栏行号当阶段。 |
| 2026-12-28 15:53 | [Codex] PR #1 指向 main，未合并、无讨论。核对全部 23 张图的总览，放大 07、18、19，并对照 ToolExtra、EditorView、OwlLayerLogic、OwlLassoOptions。 | 补核调色盘、工作台、页面与停靠实现，建立固定链接和核验清单。区分原录屏行为、规格建议、实际代码与接手建议。 |
| 2026-12-28 15:54 | [Codex] 核实图 07 导入 PDF 与导入图片是独立工具，图 16 为剪贴板取色，图 18 为缺失目标层提示，图 19 为选区选项及操作停靠。现有代码与这些画面存在差异。 | 建立 18 段索引和 23 张原图的永久链接，把核对结论写入交接首页、参考库和协作指南。只推送文档至交接分支。 |
| 2026-12-28 15:55 | [Codex] 18 段录屏时间索引与 23 个 JPG 链接逐项匹配，反馈台账 30+16 完整。已更新协作指南、资料库、交接卡和 #13 索引。 | 仅推交接分支文档，保留 PR #1 原始状态。后续按图 07 查工具入口，待取得改版排期原文再确认阶段对应。 |
| 2026-12-28 16:21 | [Codex] 用户询问接手安排。远端交接仍为 e5e5104，最新设备源码 e0c5fc6，录屏资料 29cc129。 | 核对历史反馈、录屏索引、现有入口与测试证据，制定可交接的后续工作顺序，注明哪些属于接手建议。 |
| 2026-12-28 16:22 | [Codex] 发现中断恢复说明仍指向 Build 50。复核 Build 55 的命令目录、工具总表过滤、图片跳转相册、通用导入和现有模拟器用例。 | 修正恢复指针，提供接手建议及 Build 56 验收卡。校验反馈、专项、规格与录屏段号覆盖，避免把建议覆盖为原规划。 |
| 2026-12-28 16:23 | [Codex] 已拟定接力安排和 Build 56 验收卡，区分入口缺失、点击无响应和选后未写入。保留视频独立验收，首页和笔刷按用户要求保护。 | 同步首页、最新排期与协作指南，核对各表覆盖和新链接。只做交接规划，不触发编译。 |
| 2026-12-28 16:23 | [Codex] 按编号逐一对照，30 项反馈、16 条专项及约束、67 项规格、18 段录屏均有对应项，未发现漏项或重复分配。链接目标存在，check_feedback.py 和差异格式检查通过。 | 推送规划与恢复入口至交接分支。最新设备包仍为 55，56 为待开发验收卡。 |
| 2026-12-28 17:14 | [Codex] Build 56 开工。GitHub 交接仍为 3e56cb7，构建和 IPA 分支未建立。已读验收卡与录屏图 07。 | 先查命令目录、自定义栏、工具表、弹窗与权限，添加入口和目标分流回归。 |
| 2026-12-28 17:15 | [Codex] 已确认 .picture 走相册，工具表从 OwlCatalogueCommandID 和 ToolExtra 读取，旧入口只改布尔值。 | 为 PDF 和文件图片增加稳定命令 ID。先写可执行请求测试，覆盖重复点击、旧回调、未显示超时、已显示等待、取消重开与类型限制。 |
| 2026-12-28 17:16 | [Codex] 新请求状态测试已通过，含 200 次取消重开。增加系统 UIDocumentPickerViewController 封装确认实际挂窗。 | 接通独立工具命令、原页与类型过滤，补齐单选、取消、失败提示与关闭时清理。 |
| 2026-12-28 17:18 | [Codex] 已接入工具目录和插入面板。核对编辑器持有的选择器状态与原页保护。 | 将文件请求、取消、挂窗超时和类型过滤接入编辑器。 |
| 2026-12-28 17:18 | [Codex] 已接通独立的文件选择器，文件类型跟随请求，目标页失效保护及超时复位已接线。 | 执行文件路由、命令表、中文界面、全 Swift 语法检查。 |
| 2026-12-28 17:19 | [Codex] Swift 全量语法、文件分流与呈现、29 个命令、中文 1622 项均通过。 | 保存第一个开发断点并推送交接。继续查异步写入、目标失效和撤销。 |
| 2026-12-28 17:19 | [Codex] GitHub 已核对交接分支 63d6595，未触发编译。 | 核对图片异步存储、PDF 导入、实际导出及模拟器覆盖。 |
| 2026-12-28 17:19 | [Codex] 找到现有 testEditorFilePlacementAndScreenshotPair，保留视频配对覆盖。 | 单独增加笔记包重开、撤销重做、失败清理与 PDFKit 读取导出文件测试。 |
| 2026-12-28 17:20 | [Codex] 文件回读测试语法通过，测试数据在临时目录生成。 | 确认更多、插入、工具总表可见性与按钮尺寸，调整模拟器用例和截图执行顺序。 |
| 2026-12-28 17:21 | [Codex] 插入的文件行仍排在五个页面动作和媒体行后，窄窗可见性不足。 | 移到添加面板第一行，保持 44 pt。扩展总表两入口及取消重开，优先跑文件回读和导入，再截图与菜单。 |
| 2026-12-28 17:21 | [Codex] 入口已前置，总表宽度可收缩，模拟器先测导入，截图每张采样 4 个标签。四处版本更新为 56。 | 本地检查导入与交互、全量语法、版本、反馈和审计脚本；隔离目录执行完整门禁。 |
| 2026-12-28 17:22 | [Codex] 本地分流、交互、中文、反馈、Swift 语法、3 项审计脚本自测及 Build 56 校验通过。 | 从暂存树导出独立测试目录，按顺序执行打包脚本、run_all_j、Verify-Portable。 |
| 2026-12-28 17:22 | [Codex] 打包脚本三测和 J 工程组通过，Verify-Portable 在运行。 | 集成前用 GitHub 核对交接分支没有被其他开发者推进，构建和产物分支无冲突。 |
| 2026-12-28 17:23 | [Codex] 完整 Verify-Portable 通过，远端交接仍为 63d6595，未发现 56 分支冲突。 | 同步反馈、验收卡、当前断点。提交第二个普通源码节点。 |
| 2026-12-28 17:23 | [Codex] GitHub 已核对第二节点 17f891b，未触发编译。 | 两分支原子推送一次 Build 56 集成。按公开仓库标准 macOS 免费工作流执行，设备包只构建一次，模拟器复用测试产物。 |
| 2026-12-28 17:24 | [Codex] 两分支已核验 bb4875b15766，首次读取 Actions 尚无记录。 | 轮询本次 push 和设备打包步骤，禁止重推同一版本。 |
| 2026-12-28 17:24 | [Codex] Actions 52346926194 / job 161904325096 已排队。 | 把可恢复的运行链接写到交接分支，后续仅查询运行、回取产物和核对报告。 |
| 2026-12-28 17:27 | [Codex] 交接运行链接 d1c9038 已推送。17:27 检查 Actions 状态仍 queued，无开始时间。 | 保持原任务排队，若平台明确取消且实际构建为零，再核对原因和免费备选。 |
| 2026-12-28 17:39 | [Codex] 17:39 GitHub 将 52346926194 标为 cancelled，job 无步骤无开始时间。 | 检查 GitHub 取消注解与远端 SHA，确认无编译或发布后才考虑免费标准 Intel。 |
| 2026-12-28 17:39 | [Codex] GitHub 公开注解确认 macOS arm64 容量不足、hosted runner 多次未接单。实际设备编译 0 次，交接 d1c9038、设备源码 bb4875b、无 56 IPA。 | 只将 56 定向至公开标准 macos-15-intel。保留公开仓库、分支、触发与构建次数限制。 |
| 2026-12-28 17:40 | [Codex] 两分支均为 4152691f2719。标准 Intel 运行 52349704903，job 161913912274 已接单。 | 跟踪首次实际编译，发布后核对 IPA 分支、版本、架构、哈希与直链，再独立追踪模拟器。 |
| 2026-12-28 17:58 | [Codex] 交接 aa167eb 已核对，17:40 到 17:58 持续轮询，Xcode 设备编译和校验步骤仍在运行。 | 不另开任务，等待发布并复验。 |
| 2026-12-28 18:04 | [Codex] 18:04 确认设备打包和发布成功。 | 拉取 ipa-build-56 到独立临时目录，核对发行包和未登录 HTTP 访问。 |
| 2026-12-28 18:04 | [Codex] 已核验 ipa-build-56 @ 593dafd129e8，28,566,355 字节，主程序与小组件 16.6 / ARM64 / 56。GitHub 匿名直链哈希与 SHA256.txt 完全一致，已向用户发送下载链接。 | 更新首页、接力卡、版本记录、专项与验收卡，模拟器仍在运行，暂不判通过。 |
| 2026-12-28 18:05 | [Codex] Build 56 已登记，check_feedback.py 确认 30 项反馈与 16 条专项保留，git diff --check 通过。 | 推送发行记录到交接分支。保持应用和构建分支不变，继续轮询模拟器。 |
| 2026-12-28 18:23 | [Codex] GitHub 已核对交接 29a9fd9。18:10 至 18:23 四轮轮询均在同一次模拟器步骤。 | 等待 XCTest 最终结果，区分构建、浏览器出现、实际落盘和截图证据。 |
| 2026-12-28 18:49 | [Codex] 运行中日志接口曾返回 404。18:49 模拟器与上传步骤结束，开始推送报告。 | 查测试原始日志与 ci-reports，单独核实每个已执行的用例，避免误读 continue-on-error。 |
| 2026-12-28 18:50 | [Codex] 报告分支 11194c9，Xcode 26.3。iPad Pro 11 英寸 M4 模拟器只记录 ATTEMPT=more，45 分钟总预算到期，无 VISIBLE、无 XCTest 通过记录、无截图。 | 待日志归档后排查超时点，保留全部未验证项。复查脚本如何避免下次模拟器构建挤占用例。 |
| 2026-12-28 18:51 | [Codex] GitHub 已列出大小为 38,060 字节的模拟器审计压缩包，作业尚在收尾。 | 仅查看 visual-audit.log 尾段，检查首次点击发生在何时。 |
| 2026-12-28 18:51 | [Codex] 归档日志确认 18:46:45 才启动 UI 测试，启动后 142.05 秒点示例笔记，150.81 秒查找 editor.more 时耗尽总预算。未点击更多或导入，不能判定按钮成功或失败。 | 只在交接分支调整下一阶段 CI，模拟器产物只编一次，编译、落盘、浏览器、截图、编辑菜单各自动计时。先写模拟调度测试，禁止重打 56。 |
| 2026-12-28 18:52 | [Codex] 旧脚本未通过三项新增调度测试，确有共用截止时间问题。 | 改为一次 build-for-testing，按用例 test-without-building。总作业上限 110 分钟，测试使用公开标准免费机器，失败后无自动重试。 |
| 2026-12-28 18:52 | [Codex] 6 项审计脚本测试通过，模拟有单项超时仍保留其他结果、编译失败停止、全程仅编译一次。Actions 整体显示 cancelled，各发布及归档步骤成功。 | 查公开注解记录最终原因，核实 SHA、档案和三个分支再推送交接。 |
| 2026-12-28 18:52 | [Codex] 公开注解确认作业超过 70 分钟，IPA 发布及核验不受影响。已标记模拟器未验，截图 0/12，三个远端分支与记录一致。 | 复跑反馈台账、调度及截图自测、版本、应用源码同一性和格式检查，通过后只推送交接及下一阶段测试脚本。 |
| 2026-12-29 17:41 | [Codex] 核对 GitHub 交接分支与本地均为 7fc8f0c，读取交接与导入台账，创建 codex/ipad16-build57。 | 登记用户实测与两项功能要求，查 Word 文件筛选、转换、截图和时间标布局、播放列表与目录。 |
| 2026-12-29 17:43 | [Codex] 463ca30 经授权网络推送成功。核对现有 DOC 只生成一页说明，DOCX 依赖 WebKit，工具总表只有 PDF 和图片。时间标按上方 44 点框排布，实际绘制高 15 点。 | W57-1 为笔记增加 Word 专用入口和通用文件类型兼容。旧 DOC 读取正文，DOCX 对控件、图片和排版失败分开处理。W57-2 统一落点、缩放和旋转规则。 |
| 2026-12-29 17:46 | [Codex] 已接通独立 Word 入口，加入本机 DOC 解析和 DOCX 降级正文分页，保留原件。截图改为下方 2 点。Swift 缓存默认目录只读，改用工作区缓存后正文模块类型检查成功。 | 分别验证 Word 正文、图文和目录控件、无效输入、截图旋转几何及插入后读回。 |
| 2026-12-29 17:47 | [Codex] DOC 规则与小扇区、混合中文、损坏和加密拒绝、DOCX 正文及图文六页、工具 30 项、入口路由和截图几何通过。离线浏览器首次因沙箱无法启动，授权后跑到 Markdown 断言失败。 | Markdown 实际三页，改为验证链接命中含复习标题和末尾的真实目标页，复跑。检查播放器续播与标题目录。 |
| 2026-12-29 17:48 | [Codex] 修正测试中误替换的缩进与 Markdown 分支，复跑全部离线图文排版通过。新增 iOS Word 入页、原件、重开断言和 UI 入口测试，尚未在苹果环境运行。 | 先保存 W57-1/2，续做 W57-3/4。历史仅存本机，沿用原时间与集身份校验，标题复用粗体文本和标题目录。 |
| 2026-12-29 17:49 | [Codex] 3b5a311 已推送交接。W57-3 新增本机播放记录，区分看完及续播点，切集、暂停、关闭和切后台检查进度。 | W57-4 接到浮窗控制栏，按当前可视区域及指定落点写可编辑标题，目录按标题对象 ID 定位，检查原页面跳转兼容。 |
| 2026-12-29 17:51 | [Codex] 全项目 Swift 语法分析及视频模型 Swift 6 类型检查通过。补入历史、标题选取、目录与撤销重开用例。 | 运行全套可移植测试和工程门禁。复查视频记录时序、目录跳转及 Word 原件安全边界。 |
| 2026-12-29 17:53 | [Codex] Verify-Portable 全部通过，J 工程组 7 项与 9 项打包及审计自测通过，版本 57。补齐大图降级、同集重开、标题触控区与截图回读断言。 | 最后复核语法、分支、中文、视频控件、Word 及反馈门禁。选用此前能出包的公开标准 Intel 机器，整合后仅触发一次。 |
| 2026-12-29 17:53 | [Codex] 确认远端交接仍为 3b5a311，公开仓库，57 源码及产物分支均不存在。最终本机检查通过。 | 将同一提交快进到交接并创建构建分支，查 Actions 和 GitHub 产物，分别记录设备包和模拟器。 |
| 2026-12-29 17:54 | [Codex] 源码 123dd893094c 已原子推送到交接与构建分支。Actions 52579642971 启动，作业 162692891516 已开始。 | 记录分项验收卡，持续观察此次构建，产物分支发布后从 GitHub 直链回读核验；不自动补编。 |
| 2026-12-29 17:54 | [Codex] 上游 checkout、Xcode 选择及资源提取通过，设备包编译中。更新首页、反馈与 Build 57 验收卡。 | 推送仅文档交接，监看同一作业的编译、发布和检查结果。 |
| 2026-12-29 18:02 | [Codex] 6aa1c60 已推送。Actions 52579642971 失败，Xcode 26.3 在 OwlVideoIntegration.swift 第 1457 行对列表 body 类型检查超时，未发布 IPA。 | 分离视频列表与历史数据，拆解分集行，核查新增 SwiftUI 表达式。修正后只为本阶段产物重提。 |
| 2026-12-29 18:04 | [Codex] 视频列表分为历史数据与来源分区、时间点列表、工具栏和警告框，分集行独立，历史改为带具体类型的单次遍历。 | 复查删除使用同一排序快照；执行 Swift 全量解析、视频面板、中文界面、反馈索引及差异检查。 |
| 2026-12-29 18:05 | [Codex] 全量 Swift 解析、视频面板回归、1622 条中文词条、四项反馈登记及 git diff --check 通过。 | 提交拆分后的列表到交接和构建分支，仅触发修正后的 Build 57。 |
| 2026-12-29 18:05 | [Codex] 90bb3fa 已原子推送到交接及构建分支；GitHub Actions 52581686686 作业 162699948564 已启动。 | 同步首页和验收卡，复跑本地可移植回归，核对视频与导入实际路径，跟踪设备编译与模拟器。 |
| 2026-12-29 18:05 | [Codex] 作业通过资源提取，设备包正在编译。核对播放器实际时钟、集号及 Word 文件筛选、正文回退分支。 | 用本地 LibreOffice 将公开测试讲义导出成旧 DOC，直接运行产品 Swift 正文读取器核对中文、表格文字和尾段，临时产物仅在 /tmp。 |
| 2026-12-29 18:06 | [Codex] LibreOffice 导出 24064 字节 DOC，Swift 成功提取第一课、数学及 test 109。首次数量脚本漏补 0，编号 000 被按 0 查找，计数无效。 | 改为三位编号完整行，逐一核对 110 段的内容、顺序和数量，另测短篇、长篇导出。 |
| 2026-12-29 18:07 | [Codex] 三份 LibreOffice 导出的 DOC 经产品读取器逐行核对，讲义 110 段及中英混排 1 与 1500 段均一致。修正版全套 Verify-Portable.sh 退出 0，含播放、截屏布局、导入和标题等回归。 | 记录样本范围并推送交接，不触发新构建。监看同一设备构建与发布步骤。 |
| 2026-12-29 18:19 | [Codex] 按用户指示恢复，交接 502d2e2 已推送，本地工作区干净，同一作业 162699948564 仍在编译设备包。 | 检查 GitHub 交接、源码版本及验收范围。只跟踪本次作业，发布后核对 README、SHA256、直链下载包和模拟器分项。 |
| 2026-12-29 18:25 | [Codex] 核对 GitHub 交接及构建提交一致，Xcode 设备包编译及 CI 设备校验已成功。 | 核对发布分支、源码提交、大小和哈希，下载 GitHub 直链检查主程序、扩展及 Word 离线资源。 |
| 2026-12-29 18:25 | [Codex] GitHub 发布分支 ipa-build-57 指向 84a060c836dc。直链返回 HTTP 200，28640764 字节。SHA256.txt 与回读一致，verify_release_ipa.py 检查主程序及扩展为 ARM64、16.6、57；包内 OwlDocumentReader.html 与源码逐字节一致。 | 更新首页、验收卡和反馈索引后推送。已发给用户直链，等待同一作业的模拟器分项，未做真机确认。 |
| 2026-12-29 18:26 | [Codex] 交接 5bff3fc 已核对远端。设备包和日志均已上传，模拟器步骤开始。 | 待 ci-reports 生成后逐项确认编译、存储及 Word 末段、文件选择器、图集和编辑菜单；不以工作流整体状态代替测试。 |
| 2026-12-29 19:06 | [Codex] 用户询问进展，已即时复核。同一作业模拟器步骤仍在运行，GitHub 日志暂报 404 BlobNotFound，归档只有设备包和设备编译日志，无法确定测试分项。 | 继续核对该作业的报告与归档。设备包已经可用，不等待模拟器才交付，不发起新构建。 |
| 2026-12-29 19:21 | [Codex] 报告 aa31e763fa37 显示模拟器编译成功，四项测试实际都报 65，截图 2/12，首次尝试更多后未记录可见。 | 查 XCTest 原始日志定位每一项停止点，复查源码与测试，不将作业成功标记作为通过。 |
| 2026-12-29 19:22 | [Codex] XCTest 原始日志显示存储测试在 OwlFileImportTests.swift:64 两页 PDF 插入数量异常即返回，尚未走到 Word。DOC 和 DOCX 有未声明导入类型警告。三个 UI 用例都在查询界面快照超时。 | 核实整本 PDF 和 Word 的插页、选择类型初始化和工具栏；拆开互相阻塞的测试。保留已交付设备包，后续集中验证。 |
| 2026-12-29 19:22 | [Codex] 定位到 LibraryStore.swift 中 CGPDFDocument.page(at:) 使用零基序号，导致单页为空、多页丢页。officePages 校验页数必然失败，直接影响两处 Word 导入。其他 PDFKit 接口及落盘序号仍应从 0 开始。 | 从最新交接 5bff3fc 创建 Build 58 修复分支，只修正 Core Graphics 取页、Word 类型查找，拆分导入与视频测试，检查编辑器超时。 |
| 2026-12-29 19:23 | [Codex] 修正 CGPDFDocument 页码偏移，PDFKit 与保存索引保留零基。移除未声明类型的 importedAs 初始化，改用系统标识及扩展名，稳定筛选顺序。 | 隔离 PDF、Word、标题与截图测试，各用独立临时笔记，验证 PDF 原始索引与倒序尺寸、Word 全页与原件。 |
| 2026-12-29 19:24 | [Codex] PDF、Word、标题、截图四个 XCTest 独立，保留旧断言，增加页序和类型检查。确认 DOCX 样例已打入测试包。 | 更多按钮先定向查找导航栏，保留完整查询回退。单验更多中的 Word，截取编辑器初始诊断图，独立于验收图计数。配置 58 版本与标准公开构建。 |
| 2026-12-29 19:25 | [Codex] 已改为先查导航栏，回退原查询，优先测试 Word 按钮，额外诊断图不计入 12 张。主程序与小组件升至 58。 | 执行 Swift 语法、版本、全部可移植测试、打包和模拟器调度自测。增加生产分页函数配合一基页号替身的本地回归。 |
| 2026-12-29 19:25 | [Codex] 版本 58、Swift 全工程解析、9 个调度与打包自测通过。生产分页循环搭配模拟一基系统接口，通过 1 页、2 页、乱序含重复页、无效页检查。 | 将 Build 57 的真实失败原因与风险同步至首页、验收卡、反馈索引。检查 58 远端是否存在并等待完整回归。 |
| 2026-12-29 19:27 | [Codex] Verify-Portable.sh 完整通过。远端交接 5bff3fc，无 58 构建与产物分支。57 风险已写入首页及验收卡。 | 将 58 修正及各自独立的验收测试原子推送至交接和构建分支，用公开标准机验证一次。 |
| 2026-12-29 19:27 | [Codex] GitHub 两分支均已核对 a496ccf，Build 58 Actions 52596434691 作业 162750875370 已接单。 | 更新交接链接。跟踪设备包并独立复核测试。 |
| 2026-12-29 19:43 | [Codex] 交接 6e7ee02 已回读。Build 58 设备编译、校验、公开发布和日志上传通过，进入模拟器阶段。 | 核对 58 发布分支、SHA256.txt 与 README，直链下载回读主程序、扩展和排版文件。 |
| 2026-12-29 19:44 | [Codex] ipa-build-58 @ a65713fc8a2b，直链 HTTP 200，28,640,806 字节，哈希与发布清单一致。已回读主程序和扩展 ARM64、16.6、58，离线排版资源逐字节一致。已发 58 下载链接。 | 更新版本表、交接首页及反馈卡。继续等待同一作业的模拟器报告，保留真机验收。 |
| 2026-12-29 19:44 | [Codex] 51c52c5 已同步回读结果，首页原句使用“和”，脚本按“与”匹配未写入直链。 | 按现有行更新三份文档，核对直链确实出现在全部文件后推送。 |
| 2026-12-29 20:17 | [Codex] 交接 30eb770 已核对。模拟器报告 cfc1252：PDF 与图片、Word、截图时间标、标题四个存储用例及编辑菜单通过；选择器尝试 Word 时未发现取消按钮，图集 4/12。 | 核对 XCUITest 点击真实记录、选择器宿主与超时，区分选择器未弹出和界面控件名称不符。 |
| 2026-12-29 20:19 | [Codex] 原始日志显示导航菜单与 editor.more.word 已实际点击，接着只查询取消 8 秒，未见按钮。无法据此判断文件视图是否出现，未见 Word 类型警告。 | 集中处理笔记内系统选择器。保留 OwlPresenter 与原页 ID，移除 SwiftUI sheet 对 UIDocumentPicker 的包裹，改由同窗口直接弹出。验证浏览器语义和取消重开，失败时单独留出模拟器诊断图，避免只按按钮名称误判。 |
| 2026-12-29 20:20 | [Codex] Build 58 结果 5f8777a 已推送，新分支 codex/ipad16-build59。编辑器使用同一窗口的原生 UIDocumentPicker，启用交互式关闭回调，保留文件页号、取消清理和超时。 | 检查新选择器的单次回调、转场竞争和模拟器证据。单独模拟用户点 Word 后的浏览器内容，避免仅凭取消按钮判定。 |
| 2026-12-29 20:20 | [Codex] 已加入应用内 Word 选择器的模拟器画面采集，验证要求浏览器内容和可点击关闭按钮同时存在，再实际取消重开。截图不计作自动通过。 | 执行 59 的版本、Swift、9 个测试、完整可移植回归与分支检查。 |
| 2026-12-29 20:21 | [Codex] 远端 5f8777a 已核验，Build 59 未存在。Swift 解析、版本号和 9 个调度与打包自测通过。 | 同步系统选择器验收范围与现版风险，下一次公开构建只对已合并的编辑器全部文件入口提交。 |
| 2026-12-29 20:22 | [Codex] 59 全部可移植检查通过。文件选择器路由、取消与重试、旧请求隔离、Word 正文、分页、视频和标题回归均过。 | 原子推送 59 与交接，核实该次设备包、选择器点击路径和模拟器诊断图。 |
| 2026-12-29 20:23 | [Codex] 远端交接与工作分支均为 e48563b。Actions 52606245237，作业 162784592462。 | 同步首页、验收卡；仅跟踪本次作业。 |
| 2026-12-29 20:40 | [Codex] 设备包编译、发布、日志上传成功，模拟器运行中。 | 核对交接 ed4726f、产物分支及发布清单，实际下载并独立验证。 |
| 2026-12-29 20:41 | [Codex] ipa-build-59 @ 722ebf688fc6，交接 ed4726f 均已核对。IPA 直链 HTTP 200，28,642,609 字节；SHA256、主程序和小组件 ARM64 16.6 / 59 以及 Word 资源比对一致。已发用户直链。 | 同步三处入口，再查同一模拟器作业中的 Word 浏览器画面和各项测试。 |
| 2026-12-29 21:13 | [Codex] Build 60 接力。已全量 fetch，核实 e48563b → e09b4f6 仅文档快进，新建 codex/ipad16-build60。独立检出 9af4245，已读根因卡、计划、图 01–23 及避坑建议。 | 先登记五项，检查普通层、独立层和母版的选择与写入路径。 |
| 2026-12-29 21:14 | [Codex] P0-1 已加入当前层回退、点选与套索二次校验、独立页与母版防回归。 | P0-2 检查压感与系统橡皮的回笔时机、旧设置、可擦范围。 |
| 2026-12-29 21:15 | [Codex] P0-2 已改默认值和旧设置迁移、双击分发、实际命中才回笔、独立擦除资格和路径归一化。旧测试反而强制无条件回笔，已修正断言。 | 移除普通书写透明墨水、预览和落笔后替换；保留旧稿缩放读取和显式尺规功能。 |
| 2026-12-29 21:17 | [Codex] P0-3 已删除预览丝带、透明书写和落笔形变，保留画布偏移与显式吸附。新增原生颜色、双击迁移测试。Swift 解析通过。 | P0-4 使用窗口触摸观察器，未固定卡片外按下即收起，保留落笔事件。 |
| 2026-12-29 21:18 | [Codex] P0-4 已接入同窗口外按监听、常用栏/笔盘/形状提示及画布落笔清理，保留固定卡。 | P0-5 逐处转换输入、确认、密码及条件按钮，统一由主线程、同窗口原生队列呈现。 |
| 2026-12-29 21:22 | [Codex] P0 串行队列已迁移原提示、确认和输入，增加 5 轮原生弹窗生命周期、重叠压感路径、偏移落盘、状态迁移测试。单独给模拟器 P0 分配 3 分钟，共用编译。 | 首轮旧用例要求锁定后不可写，按新规改验独立页回退到基底且其他页不变，重跑已过。同步调度测试后 10 项通过，续跑其他门禁。 |
| 2026-12-29 21:23 | [Codex] P0 五项已实现首轮。可移植门禁前段及从图层事务起的后段分别通过，中文 1622 项、调度与图集 10 项、全仓语法、差异检查通过。真机与 Xcode 尚未验证。 | 保存 P0 独立节点。接入 9af4245 的 Z1 组件、参考资料和指南，保留主线文件导入、视频、CI 调度，最终整套重跑。 |
| 2026-12-29 21:23 | [Codex] 已推送并核对交接 0b527d2，未触发编译。 | 以 8db332e 为共同基线，三方应用编辑器补丁；逐文件处理冲突。 |
| 2026-12-29 21:25 | [Codex] 三方应用完成，已解决 OwlExtras、ToolsCard、OwlVisualAuditTests 三处冲突，导入、30 项契约、中文、解析已过。顶栏接扫描与拍照、自定义排序、1:1 和底部避让。 | 将原生画笔宽度、沉底、识别、悬停与手指工具接入画布。 |
| 2026-12-29 21:30 | [Codex] Z1 画布倍率、原生荧光笔上下顺序、识别与吸附、四种单指操作、悬停、非画笔触控笔、属性底栏已接入。4 处版本 60。全量 Verify-Portable、J 工程、10 项调度与图集、版本校验和语法通过。 | 核实 59 CI b64252d 四项存储与菜单通过，但 Word UI 失败截图为主屏，图集 2/12。保留原生选择器，新增系统界面出现与前后台状态诊断。收口门禁与发布。 |
| 2026-12-29 21:30 | [Codex] 回读 23 图、计划、卡片与录屏规格。已修正参考文档换行空格，追加选择器状态诊断后重验导入、链接、P0、中文、台账及解析通过。 | 提交集成，原子快进推送两个分支，用公开标准 macos-15-intel 编译，追踪同一作业。 |
| 2026-12-29 21:31 | [Codex] 两分支远端均 2e64b4e，Actions 52618094128 作业 162825282284 已开始编译设备包。 | 更新首页与 Z 路线；在交接分支追加链接前进/返回回归与 60 验收步骤，不触发额外编译。 |
| 2026-12-29 21:32 | [Codex] 链接历史新用例已通过，覆盖连续返回、跳过已删除页、前进后返回、新跳转清空前进记录。 | 推送文档和链接测试，继续跟踪同一作业。 |
| 2026-12-29 21:46 | [Codex] 首次设备编译 52618094128 因 Notices.swift 第 195 行主线程闭包与空闭包类型不明确失败，未发布。改为保存动作列表并在系统框退场后按有效下标执行，扫描同类写法。 | 已把原方法加入 Linux 编译契约。五项检查、工具 45 组、全仓语法和链接测试复跑通过。仅为修复这次编译错误重出同一版本。 |
| 2026-12-29 21:46 | [Codex] 两分支已同步 3330e29。修复编译后作业 52620628588 已排队。 | 更新首页和接棒卡，检查防回归覆盖，复跑整套便携测试并跟进同一作业。 |
| 2026-12-29 21:47 | [Codex] 复阅设备包编译流程、编辑器禁写和可擦门控、窗口触摸、系统框及模拟器分项脚本。P0-4 目前只有源码检查，P0-5 本地仅编译回调。 | 在交接分支补可执行的触摸与退场回调测试，抽取生产方法并模拟窗口命中、覆盖态和前一框退场。应用源码不变，不重复出包。 |
| 2026-12-29 21:48 | [Codex] 3330e29 完整 Verify-Portable.sh 复跑通过，含 30 条工具与 1622 条中文检查。追加提取窗口外触摸与系统框回调原方法的模型测试，单独执行通过。 | 推送仅测试和文档到交接分支，继续监看设备构建与产物。 |
| 2026-12-29 22:03 | [Codex] 交接快照 4261b70 已推送，图层四页事务又单独复验通过。GitHub 设备编译、校验和发布已成功，ipa-build-60 指向源码 3330e29，模拟器运行中。 | 从实际 GitHub 直链取回二进制，核对哈希、归档、版本、主程序与小组件及系统平台。 |
| 2026-12-29 22:03 | [Codex] 直链 HTTP 200，29,011,737 字节。与 0771883f260b 分支原件逐字节一致，sha256sum 和 verify_release_ipa.py 通过，主程序与小组件均为 ARM64、16.6、60。已发送 GitHub 直链。 | 更新交接和反馈。等待同一任务模拟器编译、P0、存储、选择器、图集及菜单各自的结果，不触发其他构建。 |
| 2026-12-29 23:01 | [Codex] 交接 4993c85 已推。模拟器报告 p0=0、storage=0、picker=124、gallery=65、menu=124，核心图 2/12。 | 核对 GitHub 完整作业日志、界面诊断图及超时查询，不将构建成功记成界面通过。 |
| 2026-12-29 23:07 | [Codex] 用户要求先复核再继续。远端源码 3330e29、交接 4993c85、IPA 0771883、Z1 9af4245 与本地一致，唯一未提交内容为前一行。重新取得 GitHub 详细日志，五项原生测试和四项存储通过，三次界面测试均卡在进入笔记后等待 editor.more，尚未点击 Word。 | 重新运行完整便携测试与验包，对照 59 日志与编辑器初始渲染，排查是否存在新增阻塞。 |
| 2026-12-29 23:09 | [Codex] 完整 Verify-Portable.sh、git diff --check 和 0771883 内签名状态以外的二进制架构、版本、哈希复验通过。59 日志有点击 Word 后应用异常终止记录，60 三次均未到该步骤。复核发现放大窗笔宽未刷新、切换工具可能启用尚未加载的画布、长按对象菜单缺少收起。 | 优先补画布加载条件、放大窗独立倍率与同一会话的长按菜单收起，并加回归。 |
| 2026-12-29 23:10 | [Codex] 已补三处，Verify-Build60.py、Swift 全仓语法解析和差异检查通过。更新首页、接力卡和 Feedback.md。 | 保存复核阶段至交接分支。接下来拆分首次加载的视图，检查选择器的窗口与回调，补真实编辑器测试证据。 |
| 2026-12-29 23:11 | [Codex] 8e4e732 已推交接。检查首次渲染，页面、面板与媒体观察器堆叠在同一 SwiftUI 类型上，未显示的输入框也建立 UIKit 锚点。尚无主线程栈可证明超时原因。 | 将页面、弹窗和观察器在稳定的类型边界拆开，隐藏时不创建系统框锚点。模拟器记录打开文档、画布就绪、原生文件选择器出现与超时取样。 |
| 2026-12-29 23:14 | [Codex] 完成分段视图、条件锚点、独立系统 Word 选择器测试和模拟器阶段记录。新流程快进追加包并保留原始直链。YAML 解析、脚本语法、版本、反馈、Swift 解析、导入、11 个 Python 测试和隔离 J 快速套件均通过。 | 增设仅在模拟器加载长期未完成时的主线程采样。等整套便携回归结束再合并启动一次修正包核验。 |
| 2026-12-29 23:15 | [Codex] 修正后完整 Verify-Portable.sh、11 项脚本和工作流语法均通过。保留 60 版本、原包及原有预算。编辑器尚未显示且阶段停滞 35 秒时尝试一次主线程采样，仅限指定模拟器当前测试的 OwlLuna。 | 将三处修正、启动优化、系统选择器独立测试与诊断合并为一次 Build 60 修正包，先核对设备包再报告实际模拟器结果。 |
| 2026-12-29 23:39 | [Codex] 两分支同步 3efb793。Actions 52634992709 作业 162882437802 设备编译和发布通过，ipa-build-60 快进到 f9e0a0c，模拟器进行中。 | 重新从 GitHub 直链回读，逐字节对比分支包并复验主程序、小组件及旧包。 |
| 2026-12-29 23:40 | [Codex] 修正包 HTTP 200、28,794,554 字节，与 f9e0a0c 原件逐字节一致，SHA-256、主程序与小组件 Build 60 ARM64 16.6 验证通过。原包仍在。 | 已向用户发修正链接，交接区分原包与修正包。监看原作业分项结果。 |
| 2026-12-30 00:36 | [Codex] e9bc9ff 已推。报告 031cf9a，原生 5 项和原四项存储通过，新增 Word 选择器超时。单元日志 43 次重复 present 告警，随后出现 DocumentManager 宿主释放异常。界面已点 Word 并截图到系统浏览器，但未确认取消，另两组示例笔记位置不可点击。 | 修正等待系统异步展示时的重复请求，增加严格的单次提交和过期隔离。修正示例笔记滚动可达性与图集额外截图计数。 |
| 2026-12-30 00:39 | [Codex] 单个请求 1000 次重复领取、200 轮取消和旧回调隔离，完整便携回归、导入路由、11 项 Python 测试、Swift 解析、版本、反馈和差异检查通过。工具总表改验真实列表，附加图各自查实控件。 | 因真实 UIKit 延迟展示导致重复控制器和释放异常，重新集成一次 Build 60。以新包核对两次同窗口系统框与工具栏实际打开、取消和重开，不重编旧版。 |
| 2026-12-30 00:47 | [Codex] 源码及交接远端已同步 fec67fc，Actions 52647698167 作业 162925016940 已完成环境和资源准备，设备包正在编译。 | 等待同一任务，设备包发布后回读二次验真，再查原生和界面测试，暂不进 Z2。 |
| 2026-12-30 00:54 | [Codex] ef2eb96 已推。fec67fc 的 IPA 发布提交 a86dc14，直链 HTTP 200，28,799,848 字节，哈希与发布分支字节一致，主程序、小组件均为 ARM64、最低 16.6、Build 60。 | 已发送新直链。确认最终模拟器报告前不关闭 P0、#13、W57。 |
| 2026-12-30 00:55 | [Codex] a51b834 已推。52647698167 在 IPA 分支发布后上传备份与日志时报 DNS ENOTFOUND，模拟器被 success 条件跳过。GitHub 直链独立，已验证。 | 仅修工作流。模拟器单独入口跳过设备编译、上传和分发，保持应用与测试源码同 fec67fc；备份上传不再拦截模拟器。 |
| 2026-12-30 08:27 | [Codex] 恢复 Build 60，工作树干净，已拉取远端全分支。 | 核对 bc2e8f7、模拟器 52650055593 的存储、导入、图集与菜单，按证据区分测试与应用故障。 |
| 2026-12-30 08:29 | [Codex] 两分支均为 bc2e8f7，报告 ba12bea。菜单三轮、原生 5 项与文件和视频四项通过。独立窗口在显示后立即强退时出现 DOCWeakProxy 异常。界面测试取消成功四次，第五次查到工具标识却无法点击。横竖屏截图左下角页条盖住常用与回到纸面。 | 修正 Z1 底部布局、顶栏实际按钮标识、容器遮蔽子控件标识、添加菜单转场，补布局测试。 |
| 2026-12-30 08:31 | [Codex] 已修顶栏锚点和输入按钮的标识顺序，画笔、触控笔、符号与指令树分别独立分组。添加菜单将后续操作放到关闭回调，页条、回纸和常用控件错开。 | 文件浏览器核对来源窗口，离场时避开展示转场。独立测试在系统转场完成后模拟取消，保留两个实例接收系统迟到消息。界面测试仍点真实取消并单独断言。 |
| 2026-12-30 08:32 | [Codex] 已补原窗口校验、关闭时机、强制关闭测试生命周期、按钮类型查询、真实点击取消、底部遮挡与空白收起断言，保留七次点击和十二张必验图。Swift 解析初检通过。 | 执行便携回归、中文、版本、反馈、Python、全量解析与隔离的 J 系列检查。 |
| 2026-12-30 08:34 | [Codex] 首次 Swift 因默认缓存只读中断，改用工作区缓存，完整 Verify-Portable、11 项 Python、J 系列默认检查、版本 60、中文、反馈、Swift 解析及 diff 检查均通过。终检保留固定工具总表的符号与表格操作，常用按钮标识移至实际按钮，重跑解析与 Build 60 契约通过。 | 同一版修复已截图证实的左下遮挡及系统窗口异常风险。一次原子快进两分支，用 [ipa] 集成编译并等待同一作业的模拟器分项结果。 |
| 2026-12-30 08:35 | [Codex] 两分支已快进至 f67d857 并通过 ls-remote 核对。GitHub Actions 52712967454 作业 163139500309 已排队。 | 仅跟踪本作业，发布后从 GitHub 直链回读、逐字节比对及校验双目标；模拟器分开核验。 |
| 2026-12-30 08:58 | [Codex] 5ba92d2 推送成功。作业 163139500309 编译、发布和备份通过。发布提交 00c69cf，f67d857 直链回读 HTTP 200、28,807,328 字节，cmp、SHA-256、主程序与小组件 Build 60 ARM64 16.6 复验通过。 | 已发送新链接，继续等待同一作业的原生测试、存储、入口、图集和编辑菜单，暂不推进 Z2。 |
| 2026-12-30 09:49 | [Codex] 1eaf21b 已推。报告 0c97926 核验原生 5/5、存储 5/5、七次导入窗口和三轮编辑菜单全部通过，未出现宿主释放崩溃。图集 7/12，横竖屏已不遮挡。常用栏点击后未出现，点钉住后无法获取顶栏，后续四项未执行。 | 检查 NSArgumentDomain 固定常用栏、弹窗环境覆盖关闭回调和图层进入迷你窗的时机。保持图集断言，补失败诊断，避免影响后续证据。 |
| 2026-12-30 09:50 | [Codex] 已经将关闭动作移到实际卡片内部，避免被来源环境覆盖。图层两处入口显式绑定各自展示状态，移除编辑器 dismiss 回退，退出大窗后再显示迷你窗。常用栏测试取消参数覆盖，新增复位、遮挡断言与失败截图隔离测试。 | 重跑门禁，检查本次影响的工具、添加菜单和图层切换。若通过，集中发布包含面板退出修正的包，并用同一任务完成模拟器复验。 |
| 2026-12-30 09:52 | [Codex] 完整便携回归、12 项 Python、J 系列默认检查、Swift 解析、反馈、版本和中文门禁通过。两分支与发布记录符合预期。 | 因 f67d857 钉住图层后无法访问顶栏，集中更新原生面板退出链和回归，按 Build 60 重新出包。仅测试截图问题不重复出包。 |
| 2026-12-30 09:53 | [Codex] 两分支已快进到 a214ddc，ls-remote 已核对。Actions 52725254974 作业 163180823455 排队。 | 核对编译、发布与模拟器报告。以新版本替换交接页链接后复查两分支与工作树。 |
| 2026-12-30 10:18 | [Codex] 20fe463 已推。a214ddc 设备编译、分支发布、备份通过，发布提交 461cc51。直链 HTTP 200、28,809,344 字节，cmp、SHA-256、ARM64、16.6、Build 60 主程序与小组件复验通过。 | 同一作业模拟器进行中。确认钉住、常用、导入、后续面板及独立存储测试。 |
| 2026-12-30 11:11 | [Codex] 86a04b9 已推。报告 b87910e 原生和存储 10/10、编辑菜单、常用栏点空白收起、层窗钉住和解钉后顶栏、后续符号和导出均通过。图集 11/12，末次选择器展示用 19.11 秒，超过原 8 秒。单测 Word 后窗口真实截图已出现，但辅助功能查询 20 秒内未找到，未验取消。 | 不改变应用与 IPA。仅调整两条界面测试共享同一等待方式，先找到可点击的系统取消按钮，再确认文件浏览标志，点击后验返回。仅跑模拟器。 |
| 2026-12-30 11:12 | [Codex] 与 a214ddc 对比应用、工程、工作流和单元测试零差异。仅两处界面测试与交接文档改变。Swift 解析、Build 60 契约、12 项 Python 及差异检查通过。 | 用 [sim] 跳过设备构建与发布，保留原包。测试仍需同时确认可点击取消、浏览器内容和点击后能继续操作。 |
| 2026-12-30 11:22 | [Codex] 0b10419 两分支远端一致。Actions 52737972892 作业 163223760166 已明确跳过设备构建、发布、设备备份和编译日志，仅执行 iPad 模拟器检查。 | 等待同一作业，保留 a214ddc 设备包与发布分支 461cc51。 |
| 2026-12-30 11:58 | [Codex] 0baa358 已推。报告 cd89572 逐项核实原生与存储 10/10，七轮请求、展示和关闭均各七次，界面 3/3，核心图集 12/12，附图 5 张，头栏无裁切告警。抽查中文文件窗口、符号库、导出。确认应用与设备包同 a214ddc。 | 更新首页、接力卡和反馈，真机五项、用户实际文件迁移、视频反馈保留。推交接并核对最终远端，不再编译。 |
| 2026-12-30 12:46 | [Antigravity · Gemini Carbon (档位 High / Effort 1.00)] 拉取核验 `origin/codex/owlluna-handoff`（`ad40f58`）、`origin/ipa-build-60`（`461cc51`）与 `origin/ci-reports`（`cd89572`）。独立检出 `OwlLuna-Build60-iPadOS16.6-a214ddcab9db-unsigned.ipa`（`28,809,344` 字节，SHA-256 `acf1e26727b86284d96cd160840df0c210eac325646ff639eceafea8efdc5c06`）执行 `sha256sum -c` 与 `verify_release_ipa.py` 二次验真通过；复核 `Verify-Build60.py` 确认五大 P0 契约完整锁死；逐张审视 `visual-audit/build-60/*.png` 高清截图确认 Z1 多级壳层、左上迷你图层窗、录音栏与首页右侧保持要求均符合预期，同时检出 `08c_pencil_quick_panel.png` 与 `06_tools_grid_popover.png` 两处 `ZNPanelFooter` 底栏与内部 `ScrollView` 末行存在轻微垂直叠压。 | 新建并推送下一阶段完整规格卡 `Docs/ZoomNotesParity/cards/Build61-Z2书写图层路由与统一合集Dock.md`，同步更新顶部接力棒交接卡与 `Z1–Z5` 最新排期表至 `origin/codex/owlluna-handoff`。下一棒基于当前交接分支创建 `codex/ipad16-build61` 实施阶段 Z2（含上述 2 处底栏防叠压微调）。 |
| 2026-12-30 13:08 | [Antigravity · Gemini Carbon (档位 High / Effort 1.00)] 用户反馈 Build 60 真机实测结果：确认画笔丢字与抬笔突变已解决，但暴露 3 项真机问题并已逐一定位源码真凶：① `B61-1` 极细笔触底不再变细（`ToolPreset.tool(zoom:)` 直接受限于 PencilKit `validWidthRange.lowerBound`，需在画布内部采用固定超采样高精度坐标系使 `0.15..1.0pt` 原生连续变细且严禁退回透明假丝带）；② `B61-2` 首页点击各类导入及 GoodNotes 完全不弹窗（`ShelfView` 与 `LibraryRootView` 仍残留 4 个同树冲突的 SwiftUI `.fileImporter` 且无 `.goodnotes` 解析），而笔记内点导入弹框后选文件无反应（`OwlFilePresentation.swift:137` `picker.viewIfLoaded?.window === window` 远程窗口误判 + `dismantleUIView -> stop()` 提前将展示中文件框的 `picker.delegate = nil` 拔空 + `asCopy: false` 跨沙盒异步令牌失效）；③ `B61-3` 图层面板上方大片空白（`08_layers_popover.png` 与 `OwlExtras.swift:1214` 顶部工具行缺 `fixedSize` 被容器剩余高度撑开 ~110pt）。 | 已将 `B61-1`–`B61-3` 正式登记入 `Docs/ZoomNotesParity/Feedback.md`，并在 `Build61-Z2书写图层路由与统一合集Dock.md` 与顶部接力卡置顶为 Build 61 最高优必达项同步推送至 `origin/codex/owlluna-handoff`。 |
| 2026-12-30 13:37 | [Codex] 接续 Build 61，抓取全部远端分支，核对交接卡、反馈 B61-1 至 3 与 Z2 规格，本地工作分支从 7c67986 新建。 | 先检查主画布、放大窗、压感橡皮与存档坐标。 |
| 2026-12-30 13:39 | [Codex] B61-1 已改 PageStackViews、ToolPreset、PageStack 和 PressureEraser。原生画布八倍坐标，存档与橡皮接触半径保持页面单位，新增五档工具与原点断言。 | B61-2 替换九处文件选择器，让系统委托独立于视图生命周期，接入导入与取消测试。 |
| 2026-12-30 13:42 | [Codex] B61-2 已接入书架、侧栏、通用笔记本与编辑器入口，保留图片插图行为。新增委托回调双路径四格式回读 XCTest，待苹果平台执行。Build 60 原契约脚本已通过。 | B61-3 固定图层行高，按筛选后行数约束列表，工具与手势面板为底栏留位。 |
| 2026-12-30 13:43 | [Codex] B61-3 已设 40 点工具行、动态列表高度及不透明固定底栏。Swift 全量解析、Verify-EditorImport、Build60、Build61、中文与差异检查通过。苹果端测试与看图未执行。 | 推送不编译节点。进入 Z2，核对过滤、图层绑定、合集、套索与局部抓图。 |
| 2026-12-30 13:45 | [Codex] 远端交接已核对 cbd9f0f。Z2-1 已接入按笔刷过滤、可选对象与统一撤销路径。 | Z2-2 加入名称优先的画笔和文本路由，缺层提示跟踪笔迹键和文本对象编号。 |
| 2026-12-30 13:47 | [Codex] Z2-2 已接入按名匹配、自动建层及对已写笔迹和文本草稿的迁入操作，保留旧编号。 | Z2-3 将统一合集放在画布上方独占一行；沿用原钢笔盒、符号与选区命令。 |
| 2026-12-30 13:49 | [Codex] Z2-3 已接入五类合集，编辑器更多菜单控制停靠，JSON 合集文件按组追加。自存符号引用本机符号库。 | Z2-4 统一拖动预览与落点的吸附算法，抓图预览与输出共用同一底图策略。 |
| 2026-12-30 13:51 | [Codex] Z2-4 已接入单对象和套索组选区吸附及仅底图渲染；新增原生与可移植测试。四处版本及标准 Intel 工作流已切至 61。 | 执行全量本地门禁，核对反馈与发布条件。 |
| 2026-12-30 13:53 | [Codex] 首次全量可移植检查在橡皮提交契约失败。已恢复仅擦笔迹时走 updateInk，同时命中对象才走联合撤销，并保护截图与时间卡配对。定向检查通过。新增挂载两种选择器入口并移除宿主触发视图后的回调测试。 | 重跑全部门禁。 |
| 2026-12-30 13:56 | [Codex] 七项门禁全部通过（Swift 解析、版本、中文、反馈、12 项 Python 测试、J 工程组、Verify-Portable），差异检查通过。远端交接仍为 cbd9f0f，无同号源码或 IPA 分支。 | 原子快进交接和工作分支，触发唯一一次 Build 61 集成构建，检查日志、产物、模拟器与截图。 |
| 2026-12-30 13:56 | [Codex] 远端两个分支均为 cd17d4b，GitHub Actions 52764530212 已启动。 | 等待设备编译与发布，随后回下载验证。 |
| 2026-12-30 14:00 | [Codex] 52764530212 编译失败，ToolPreset.swift 第 968 行将带 UUID 的 .pen 用于无参比较，未发布设备包，模拟器跳过。 | 修正画笔选择分支，扩展 Verify-Build61 编译画布真实入口，等待用户对额外构建的决定。 |
| 2026-12-30 14:03 | [Codex] 修正画布查询，Verify-Build61 编译真实 ToolChoice 及画布入口，在 cd17d4b 复现相同 UUID 编译错误，当前代码通过。七项本地检查全部通过。 | 不触发编译地推送两个分支。待允许再次构建后核对 Xcode、原生委托回读、06、08、08c 截图和设备包哈希。 |
| 2026-12-30 14:26 | [Codex] 用户已允许一次免费重编。核对两条远端分支均为 562b238，无同号 IPA，上次普通推送未编译。再次确认版本号和 Verify-Build61 通过。 | 仅更新交接记录，以 [ipa] 提交触发一次公开仓库 macos-15-intel 构建。 |
| 2026-12-30 14:27 | [Codex] 已原子推送 d88327a，应用源码与 562b238 相同。GitHub Actions 52769867224 已排队。 | 等待设备包编译和校验，随后复核产物与模拟器。 |
| 2026-12-30 14:53 | [Codex] 52769867224 设备构建、校验与发布成功，模拟器测试进行中。 | 从公开直链下载，核对发布分支文件、SHA-256 和包内版本。 |
| 2026-12-30 14:53 | [Codex] 回下载 HTTP 200，29,009,386 字节与 ipa-build-61 @ c58b7ad 逐字节一致，SHA-256 4cd9159a3d7b2fc644e89fb1c84763d0bd8f8cc4f27b5568746c55513512703b。主应用及小组件均为 ARM64、最低 16.6、版本 61。 | 等候模拟器原生和界面测试结果，查验 06、08、08c。 |
| 2026-12-30 16:10 | [Codex] 从干净的 e263009 接棒。首次拉取代理不可达，获准后重试成功。创建 codex/ipad16-build62，核对交接、反馈、录屏 16/17 与 435f7fb 报告。 | 61 模拟器 12 项单元、3 项界面通过。08 图层滑块被裁切，先修复并加布局断言，随后依次做调色盘、单页设置、目录树。 |
| 2026-12-30 16:11 | [Codex] 图层标题独立布局，行高和列表共用缩放尺，新增截图间距断言。Swift 语法与空白检查通过，待 Xcode。 | 核对 16/17、现有取色、纸张和目录实现，扩展色盘与工具栏停靠。 |
| 2026-12-30 16:14 | [Codex] 五页选色、色轮与配色建议、图片主色命名和追加、拖序、吸管、最近色和停靠已接线。首次独立颜色测试因 Linux 缺 CoreGraphics 中断，按可移植套件方式仅替换临时副本导入，复测颜色和视图历史均通过。 | 先推送无编译检查点。随后接入原白板、渲染、页面变更和撤销，网格拆页保留原板。 |
| 2026-12-30 16:15 | [Codex] 174a044 原子推送成功，工作分支与交接分支同点，未触发打包。 | 按图 17 将版心、页面外框和白板中心分开，保留笔迹图层键，拆分按可见内容渲染并一次插页。 |
| 2026-12-30 16:17 | [Codex] 已接入页面留白、双倍宽度、虚线、白板切换与网格拆分。首次界面补丁锚点不符，按实际声明重定位后通过语法检查。拆分生成可批注图片页，原板保留。 | 核查文本段落与视频标题，扩展现有目录序列和撤销，补防循环与折叠测试。 |
| 2026-12-30 16:19 | [Codex] 目录从左侧栏直达，拖动手柄移动整棵子树，文本与分集标题用原对象和段落回跳，保留 PDF 原目录。语法解析通过。 | 补充 Swift 模型边界测试、版本和免费运行器门控，执行可移植套件与整体检查。 |
| 2026-12-30 16:23 | [Codex] 版本四处为 62。全仓 Swift 解析、版本、中文、反馈、12 项 Python、J 工程组默认检查与可移植套件通过。中文初检的通道名已修正。补充真机框架下的图片色盘和页面笔迹撤销、存档测试。 | 远端两分支均为 174a044，无 ipa-build-62。只启动一次公开仓库 macos-15-intel 构建，随后核验设备包与模拟器。 |
| 2026-12-30 16:23 | [Codex] 已推送 12b79d4，核对远端工作分支及交接分支，均为该提交。GitHub Actions 52790921588，任务 163403625017 已启动。 | 核查 Xcode 编译结果、ipa-build-62 与直链，等待独立模拟器报告。补充 Z3 测试说明。 |
| 2026-12-30 16:42 | [Codex] 设备构建和发布成功。拉取 ipa-build-62 @ 19b4b47，经 GitHub 直链回下载 HTTP 200，29,169,542 字节逐字节相同，SHA-256 7619eedfbe6011442630621c15c27aa9f21a8e1c70c07f793002c15567617714，主应用和小组件均为 ARM64、最低 16.6、版本 62。 | 先推送交付与复测说明至交接分支，工作分支保留打包提交。等候模拟器结果并核查截图。 |
| 2026-12-30 17:40 | [Codex] 3170eb4 已推送。d21bf9d 报告为 INCOMPLETE。6 项橡皮相关、7 项存储相关、3 项界面通过，12/12 核心截图齐全。图 08 滑块完整。testPageExtentAndInkRoundTrip 启动后日志出现 freed pointer was not the last allocation，测试进程重启，存储组达 240 秒超时。 | 日志没有崩溃栈，不能断定发生在业务代码或测试框架。分离同步变更和异步读取，增加阶段日志与落盘笔迹复核，待另行原生验证。此次不重复启动编译。 |
| 2026-12-30 17:41 | [Codex] 逐图复核 08、08c 滑块与末行已完整，06 为中间滚动位置。B62-1 已登记。仅调整回读测试、阶段日志和报告采集，12b79d4 应用代码无差异。Swift 解析、反馈、Build 62 可移植模型和 12 项 Python 通过。 | 推送交接，不触发编译。若获准再用 [sim] 针对同版源码核查 OWL_EXTENT 最后阶段、原生读写与撤销。用户真机验收前不销项。 |
| 2026-12-31 19:37 | [Codex] 按用户继续工作的要求恢复 B62-1。核对交接 1c51c13、打包源码 12b79d4 和远端全部分支，无新增提交。 | 只在公开免费运行器做一次 [sim] 专项，共用一次模拟器编译，隔离留白测试并复核存储组。保留已有截图和 IPA，应用源码不变。 |
| 2026-12-31 19:38 | [Codex] 专项流程和诊断已就绪。13 项 Python 测试、Swift 解析、页面目录模型、反馈、四处版本、工作流和差异检查通过。应用、小组件、共享源码和工程文件与 12b79d4 相同。 | 以 [sim] B62-1 提交触发一次模拟器编译，要求独立与整组两次通过并到达重读完成标志，拒绝进程异常退出。 |
| 2026-12-31 19:40 | [Codex] 8ea172e 同步至两个远端分支，专项 53026848947 已启动。GitHub 任务 164193374664 的设备包步骤 5 至 8 全部跳过。 | 等待本次模拟器复核完成，核对独立运行和整组运行日志、重读标记、异常重启与 ci-reports。 |
| 2026-12-31 20:03 | [Codex] 专项 53026848947 编译成功，单独及整组均返回 65。两次最后标记均为 apply，未到 check，调用栈含 libswift_Concurrency 的 _swift_task_dealloc_specific 与 XCTestCore。其余 7 个存储用例通过。 | 在交接分支保留修复候选。拆开加载和同步变更，防止已加载时再跨异步边界，增加原方法编译和笔迹、对象、撤销、过期请求的模型测试。现有 IPA 不变。 |
| 2026-12-31 20:05 | [Codex] 修改 NotebookDocument 同步提交、画布通知与撤销登记，PaperDrawer 只在未加载时请求读取。另将旧纸张缩放的操作名移入分组。扩充原生断言和 Linux 可执行模型。 | 实编实际变更方法，用坐标与撤销栈替身通过 100 轮撤销重做、白板往返、过期页与坏笔迹拒绝测试。开始全量便携与工程检查。此为候选，不代表原生通过。 |
| 2027-01-01 14:56 | [Codex] 恢复 B62-1，工作区仍有六份待提交文件，基线 8ea172e。上次全套测试进程已无法读取退出码。 | 重新运行本地可移植套件，复核撤销分组、页面加载、原生断言和远端两分支。仅同步源码及交接，不触发模拟器及设备包。 |
| 2027-01-01 14:57 | [Codex] 拉取成功，两个远端仍为 8ea172e。核对 finishLoading 发现冷加载可回填 inkHash，旧整页判等会把只更新存档校验值的页面误判为过期。 | 仅在快照比较中对齐当前笔迹校验值，保留其他字段的过期保护。补充校验值变化、对象移动、白板切换与相邻页的本地和原生测试。 |
| 2027-01-01 14:58 | [Codex] 本地可移植全套退出码 0。校验值修正后单独重跑 Build 62 事务和目录用例通过。Swift 全仓解析、13 项 Python 测试、四处版本 62 和差异检查通过。核对上次 J 工程默认检查汇总全部通过。 | 更新交接卡与 B62-1 验收清单，移出本轮生成的 Python 缓存，再核对中文和反馈。普通提交后原子推送两个分支并核对远端，不触发新构建。 |
| 2027-01-01 15:46 | [Codex] 已核实 a653dc0 同步成功，拉取远端未见更新。按最新总计划接续 Build 63 的 Z4，B62-1 随本次集成复验。 | 从交接分支创建工作分支，核对录屏图 01 至 05、22、23，检查设置、工作台、导出、侧栏现有实现及回归门禁。 |
| 2027-01-01 15:47 | [Codex] 已建 codex/ipad16-build63，核对七张原图与 Z4 总计划。原代码已有多级文件夹、排序、笔迹识别和导出图层过滤。 | 先补九类设置、搜索与基本模式，接入原有识别语言和图像解码上限。保留旧设置路径与首页右侧。 |
| 2027-01-01 15:48 | [Codex] 九类设置与窄屏菜单、分类搜索、识别语言和图片解码上限已接入，Swift 解析通过。 | 按图 03、04 对照六处实际工具栏，增加可持久化的按钮显隐、预设、按文件夹切换和旧配置兼容。 |
| 2027-01-01 15:52 | [Codex] 六区开关已连至顶栏、笔栏、全屏、页面条、文本栏和常用栏，增加批注预设与文件夹继承。核查发现隐藏页面按钮时弹窗锚点会消失。 | 补无锚点时的系统表单路径。沿用左栏原有树和标签筛选，补搜索、持久化色块、文件夹标签预览与排序入口。锁定笔记不取页面标签。 |
| 2027-01-01 15:54 | [Codex] 侧栏复用原书架排序和标签，增加文件夹路径搜索、颜色与标签条。发现旧 PDF 备份保留策略会遍历目标目录下所有 PDF。 | 对照图 05 补齐手动导出和自动备份设置，分离仅笔迹与实边墨迹，核查网格分页、搜索和图层隐私。仅清理由本应用写入并登记的对应笔记备份。 |
| 2027-01-01 15:56 | [Codex] 已接入仅笔迹、标签、网格分页及双格式备份。保留已授权文件夹书签，按笔记与扩展名隔离备份历史。解析与中文检查通过。 | 检查页面按钮的弹窗路径和主线程隔离，增加真实文件清理、分类、配置回读、原生 PDF 与图像、设置界面测试。核对版本及工作流。 |
| 2027-01-01 15:58 | [Codex] 新增 Verify-Build63.py，首次编译发现测试辅助函数缺少主线程隔离，补齐后 Swift 6 实测通过。四处版本已升至 63，工作流沿用 macos-15-intel。 | 增加图像采样和 PDFKit 回读、九类设置界面核查。运行全套可移植测试与 J 组、版本、中文、反馈、工程差异检查。 |
| 2027-01-01 16:01 | [Codex] 全仓 Swift 解析、中文、四处版本、反馈、13 项 Python、可移植套件均通过。J 独立脚本在 Linux 缺 CoreGraphics，由可移植套件实编同组 Swift，隔离副本上默认 J 汇总全部通过。补齐隐藏添加、视频或分享按钮的备用入口后复核导入和 Z4 测试。 | 核对远端及暂存清单，限公开仓库以 [ipa] Build 63 一次编译。检查设备包、B62-1 原生用例和图集，不重编旧版。 |
| 2027-01-01 16:02 | [Codex] 3079e39 原子推送成功，工作分支与交接分支一致。GitHub Actions 53162851397，任务 164627115451 已启动。 | 跟踪构建，核验产物分支、公开下载的逐字节比对、版本及架构，检查 B62-1 与新增 PDF 回读、设置截图。 |
| 2027-01-01 16:15 | [Codex] 首次构建 53162851397 设备步骤失败。报告 72afdee，Xcode 26.3 在 LibrarySidebar.swift 第 119 行无法及时完成类型检查。未生成 IPA，模拟器已跳过。 | 分拆侧栏列表、文件夹行与标签区，复查 SwiftUI 泛型和调用签名。先更新分支并通过本地回归，额外云端构建须经确认。 |
| 2027-01-01 16:17 | [Codex] 将侧栏拆成四个区块与独立弹窗链。排序直接挂在 ForEach，禁止移动仅作用于行。三级文件夹计数和折叠搜索的 Swift 6 测试通过。全量日志发现 OwlDocumentImport 第 219 行选到无返回值重载，字典转换必失败。 | 修正文档排版的 WebKit 回调，新增没有 DOCX 正文回退的 CSV 原生测试，验证分页和 PDF 内容。保持视频播放器不变。 |
| 2027-01-01 16:18 | [Codex] 可移植全套再次通过。修正测试中换行转义后，Swift 6 新增侧栏数据与 Z4 测试通过。Word 单测曾因独立命令未设置 swiftc 路径中断，恢复工具链后通过。全仓解析、导入路径、七组文档模型及中文检查通过。 | 普通提交同步侧栏拆分、文档回调、测试与交接状态。当前未重试云端构建，等待用户确认，B62-1、IMP-05 与 Z4 均保留原生验证。 |
| 2027-01-01 21:56 | [Codex] 重新同步全部分支，从交接基线 40b092e 开启 Build 64。上一版未出包，侧栏与文档回调修复随本阶段复验。 | 核对录屏图 13、14、22，检查形状、系统日程与符号库现有数据路径。 |
| 2027-01-01 21:58 | [Codex] 完成形状轮廓、独立圆角九宫格、倾斜参数、预览与笔记存档。新增日程来源、标签和日期筛选界面。 | 实现本机授权和动态刷新，检查只写权限、撤权、来源丢失、跨日与旧笔记兼容。 |
| 2027-01-01 22:00 | [Codex] 接入本机日历与提醒列表读取，按日、标签、来源筛选，跨日、前台和系统变动刷新。修正仅写权限误判。符号集增加父级、循环保护、路径导航、列表和文件夹排序，补批量盖章。 | 核对形状内缩放、图片限制、合集快捷放置与视频历史回归。 |
| 2027-01-01 22:02 | [Codex] 符号拖放按实际旋转轮廓适配，笔迹与对象共用变换。符号快捷栏接入新档案。限制大图时复用现有图片最长边设置。四处版本升 64，公开构建沿用 Intel。 | 新 Swift 测试已通过，运行全套本地检查，新增原生往返和视频回归，准备单次构建。 |
| 2027-01-01 22:05 | [Codex] 本地全量可移植、Swift 全仓解析、J 快速模式、13 项脚本测试、1622 条中文检查、版本与差异检查通过。新增原生形状回读与截图资源解码断言。 | 提交并同步 Build 64 和交接分支，触发一次公开设备构建，核查模拟器分组报告及产物。 |
| 2027-01-01 22:06 | [Codex] f1b24fc 已原子推送至 codex/ipad16-build64 和 codex/owlluna-handoff。GitHub Actions 53206728590，任务 164766043479 已启动。 | 跟踪设备编译和模拟器，成功后复下载比对。未开启额外编译。 |
| 2027-01-01 22:09 | [Codex] 首次云端构建 53206728590 失败。报告 0cc0418 与全量日志均指向 OwlInsertTools.swift 第 1138 行重复的 @ViewBuilder，未生成 IPA，未执行模拟器。 | 还原 savedStrip 的构建标注，新增全仓重复标注检查与菜单独立回归，复跑门禁后普通推送。 |
| 2027-01-01 22:11 | [Codex] 修正 folderActions 与 savedStrip 标注。Swift 6 单独编译菜单和日程读取器替身通过，复跑全套可移植、J 快速模式、全仓解析、13 项脚本测试及反馈检查均通过。 | 普通提交同步两分支，等待用户决定是否允许本版额外一次公开编译。未验项保留，不能用旧包替代。 |
| 2027-01-02 11:48 | [Antigravity · 具体模型名未注入环境 (档位 High / Effort 1.00)] 拉取核验 `origin/codex/owlluna-handoff`（`224ecbe`）、`ipa-build-61/62` 与 `ci-reports`。独立检出最新可用包 `OwlLuna-Build62-iPadOS16.6-12b79d481d85-unsigned.ipa`（`29,169,542` 字节，SHA-256 `7619eedfbe6011442630621c15c27aa9f21a8e1c70c07f793002c15567617714`）二次验真通过；逐张审视 Build 62 模拟器截图确认 `08_layers_popover.png` 上方空白与 `08c`/`06` 底栏叠压已彻底消除；复跑 `Verify-Build60..64.py`、Swift 6.2 全仓解析与 1622 条中文门禁全部通过，确认首页右侧与录音栏严守原状、EventKit 四项 `Info.plist` 权限齐全。同时审计定位 5 大未闭环缺口：① `B62-1` 修复、`Build 63 (Z4)` 与 `Build 64 (Z5)` 尚未完成云端真编译出包与模拟器复验；② `OwlVisualAuditTests` 尚未覆盖 Z2–Z5 八个新界面截图；③ 触控笔悬停颜色尺寸/5 项非画笔工具分工、画笔自动拉直/箭头线/连接形状、顶栏快捷位自定义绑定及部分面板 `ZNPanelFooter` 仍未完整接线；④ `OwlGoodNotesImport` 缺 `.events` 二进制流真实页序还原与纯白纸页回退；⑤ PDF 导出可搜索识别文本层与超大 `var body`（`OwlExtras.swift` 326 行）待收口加固。 | 新建并推送 `Docs/ZoomNotesParity/cards/Build64-66-后续全阶段收官详细实施计划.md`，更新顶部接力卡与排期表至 `origin/codex/owlluna-handoff`。已正式授权下一棒先触发 `[ipa] Build 64` 出包并复验 `B62-1`/Z4/Z5，随后依序推进 `Build 65`（深水区清零 + 25 张全景真图）与 `Build 66`（全场景压测与总账终验封板）。 |
