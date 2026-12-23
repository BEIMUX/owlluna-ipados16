# OwlLuna Build 38 · iPadOS 16.6

[下载未签名 IPA](https://github.com/BEIMUX/owlluna-ipados16/raw/refs/heads/ipa-build-38/OwlLuna-Build38-iPadOS16.6-82d5797866df-unsigned.ipa)

需登录有仓库权限的 GitHub 账号。如未开始下载，请点上方 IPA 文件，选择 Download raw file。

修复默认移动浮窗、点按后调节、B 站截帧和播放器切换，接通笔记内文件选择器。此包为限时设备测试版，关闭编译优化，性能可能与常规版不同。 [本版复核单](https://github.com/BEIMUX/owlluna-ipados16/blob/82d5797866df4e77feaac1ffb5414f04f04886df/Verification/Build38-ZH.md)

未确认模拟器测试全部通过。 尚未确认真机触控和 YouTube 联网播放。请先备份笔记，保留原应用，使用副本测试。

Codemagic 从 [82d5797866df](https://github.com/BEIMUX/owlluna-ipados16/commit/82d5797866df4e77feaac1ffb5414f04f04886df) 编译。主程序与小组件为 ARM64，最低系统 16.6。此包未签名，需签名后安装。

文件大小为 35,553,724 字节。SHA-256 为 `149c19fc8d9d58b0ebe08ab903c5a1508461e153f61fa29e433be30ee8718d2f`。

## 复核要点

- 直接拖动画面或进度条移动浮窗。点一下显示控件后，再拖动调节。切换播放器后请重新点按。
- B 站视频在自带、网页、外链模式下分别试「截图」。画面和时间标签应一起出现。若平台限制取帧或未能读到画面，仍可能只留下时间点。
- 打开笔记，点「＋ → 文件…」或「更多 → 导入文件…」。PDF 和文档插在原页后，图片和本地影片放在原页。
- 仅完成设备编译与包校验。系统文件弹窗、网页取帧和真机手势待实测。请先备份笔记库。

[Build 35 和历史版本](https://github.com/BEIMUX/owlluna-ipados16/tree/ipa-build-35)
