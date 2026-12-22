# OwlLuna Build 34 · iPadOS 16.6

[下载未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-34/OwlLuna-Build34-iPadOS16.6-66e4b8c28c84-unsigned.ipa)

需登录有仓库权限的 GitHub 账号。如未开始下载，请点上方 IPA 文件，选择 Download raw file。

统一笔、橡皮和套索的点按处理，快速换笔不串键，单独测试文字编辑结束后的书签长按。 [本版复核单](https://github.com/BEIMUX/owlluna-ipados16/blob/66e4b8c28c84039a577cc89b00786569e4c790b3/Verification/Build34-ZH.md)

构建配置要求的模拟器测试已通过。 尚未确认真机触控和 YouTube 联网播放。请先备份笔记，保留原应用，使用副本测试。

Codemagic 从 [66e4b8c28c84](https://github.com/BEIMUX/owlluna-ipados16/commit/66e4b8c28c84039a577cc89b00786569e4c790b3) 编译。主程序与小组件为 ARM64，最低系统 16.6。此包未签名，需签名后安装。

文件大小为 27,152,376 字节。SHA-256 为 `2b63486adce750a01873587f91984acd1e728cd7f0e68bedfa6344de724def40`。

## 在 iPad 上复核

1. 在旧版「设置 → 备份 → 备份笔记库…」里保存副本，确认备份完成并在「文件」中找到它。备份含锁定和最近删除的笔记，未加密，请保存在自己控制的位置。
2. 保留原应用和旧版安装包。签名身份改变可能影响覆盖安装和数据访问。用副本验证，暂时不要在新版中修改唯一的原件。
3. 先测「更多 → 编辑菜单」连续打开、滚动和退出，再切换笔与橡皮。混选手写和图片，粘贴替换、撤销、重做，退出并重开笔记。
4. 先试允许嵌入的 YouTube 视频，再试播放列表换集。记下两集的时间点，关掉笔记再点回去，核对实际视频与秒数。禁止嵌入时检查原站入口。自动测试使用模拟播放器，无法确认你所在网络的实际播放。
5. 如有问题，先保存测试副本。下表可找回各版安装包，旧版本读取新版笔记的兼容性尚未确认，回退时请保留升级前的备份。

## Build 34 模拟器结果

| iPad 模拟器用例 | 结果 |
|---|---|
| 文字编辑后长按书签 | 通过 |
| 工具栏切换、笔集合和标签页 | 通过 |
| 编辑菜单反复开关和滚动 | 通过 |

日志可确认的单元测试有 16 项，通过 16 项。模拟器结果不能证明 Apple Pencil 的手写手感或 iPadOS 16.6 真机表现。

## 历次安装包

点击版本号下载 IPA，点改动说明查看对应的操作清单。所有文件均需登录 GitHub，均未签名。表中结果只涵盖该次模拟器运行。

| 版本 | 改动及复核步骤 | 当次模拟器结果 |
|---|---|---|
| [33](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-33/OwlLuna-Build33-iPadOS16.6-d26b6a123237-unsigned.ipa) | [页面书签与视图演示](https://github.com/BEIMUX/owlluna-ipados16/blob/d26b6a123237/Verification/Build33-ZH.md) | 橡皮选中检查超时，后续未跑完 |
| [32](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-32/OwlLuna-Build32-iPadOS16.6-4617ad85a85f-unsigned.ipa) | [中断录音与只读保护](https://github.com/BEIMUX/owlluna-ipados16/blob/4617ad85a85f/Verification/Build32-ZH.md) | 16 项单测和编辑菜单通过，橡皮选中检查超时 |
| [31](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-31/OwlLuna-Build31-iPadOS16.6-2820ea01b02e-unsigned.ipa) | [编辑菜单与 YouTube 播放列表](https://github.com/BEIMUX/owlluna-ipados16/blob/2820ea01b02e/Verification/Build31-ZH.md) | 15 项单测和编辑菜单通过，长按书签后未找到名称框 |
| [30](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-30/OwlLuna-Build30-iPadOS16.6-9c8561a5ae50-unsigned.ipa) | [课程笔记导出范围与容量](https://github.com/BEIMUX/owlluna-ipados16/blob/9c8561a5ae50/Verification/Build30-ZH.md) | 15 项单测及工具栏通过，未找到菜单完成键 |
| [29](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-29/OwlLuna-Build29-iPadOS16.6-c0ed65152c0a-unsigned.ipa) | [放大书写与接写](https://github.com/BEIMUX/owlluna-ipados16/blob/c0ed65152c0a/Verification/Build29-ZH.md) | 工具栏通过，后续超时 |
| [28](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-28/OwlLuna-Build28-iPadOS16.6-51e6e94f085e-unsigned.ipa) | [YouTube 分集定位与原站播放](https://github.com/BEIMUX/owlluna-ipados16/blob/51e6e94f085e/Verification/Build28-ZH.md) | 运行超时 |
| [27](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-27/OwlLuna-Build27-iPadOS16.6-d5db3925bee2-unsigned.ipa) | [纸外内容导出](https://github.com/BEIMUX/owlluna-ipados16/blob/d5db3925bee2/Verification/Build27-ZH.md) | 运行超时 |
| [26](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-26/OwlLuna-Build26-iPadOS16.6-a4b0a72493bd-unsigned.ipa) | [同页套索替换](https://github.com/BEIMUX/owlluna-ipados16/blob/a4b0a72493bd/Verification/Build26-ZH.md) | 工具栏通过，未找到菜单完成键，后续超时 |
| [25](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-25/OwlLuna-Build25-iPadOS16.6-544ecbc123fc-unsigned.ipa) | [课程笔记导出](https://github.com/BEIMUX/owlluna-ipados16/blob/544ecbc123fc/Verification/Build25-ZH.md) | 运行超时 |
| [24](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-24/OwlLuna-Build24-iPadOS16.6-4f34a5687b6b-unsigned.ipa) | [编辑器入口与选区删除](https://github.com/BEIMUX/owlluna-ipados16/blob/4f34a5687b6b/Verification/Build24-ZH.md) | 运行超时 |
| [23](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-23/OwlLuna-Build23-iPadOS16.6-85d53a772140-unsigned.ipa) | [OwlLuna Build 23 复核单](https://github.com/BEIMUX/owlluna-ipados16/blob/85d53a772140/Verification/Build23-ZH.md) | 9 项单测通过，界面未找到更多按钮 |

[查看最初 67 项对照表](https://github.com/BEIMUX/owlluna-ipados16/blob/66e4b8c28c84039a577cc89b00786569e4c790b3/Verification/Build22-ZH.md)。表中状态记录于 Build 22，后续变化请结合上方各版复核单。ZoomNotes 全部功能仍在分项验证中。
