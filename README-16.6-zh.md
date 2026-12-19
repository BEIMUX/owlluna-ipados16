# OwlLuna 原版的 iPadOS 16.6 移植

源自 OwlLuna 上游提交 `1d291a7bfad3e9cf728974b6c5c19ef3b87cf790`（MIT）。这不是前一份“轻量兼容版”。原版书架、封面、页面编辑器、工具栏和笔记文件存储路径的代码保留，修改集中在兼容层。

- SwiftData 索引换成本地兼容索引。原版的笔记本包格式保留，且本地索引缓存文件和原版隔离。
- 用 Combine 接管旧系统不能运行的界面状态监听；旧系统专用圆角、菜单、滚动和动画过渡可能和较新 iPadOS 略有不同。
- 旧 PencilKit 上仅运行系统支持的笔刷；不认识的原版笔刷设置不销毁。Apple Pencil 新型号的捏合、系统翻译、Apple Intelligence 学习指南和系统控制中心控件不属于 iPadOS 16.6 的支持范围。
- 免费侧载的签名与原版不同，不假设原版 iCloud 容器、App Group 或组件能用。不要在真机验证前把重要笔记只存在这份移植版里。

## 构建与安装

Mac 的 Xcode 27 中打开 `OwlLuna.xcodeproj`，或在 GitHub Actions 的 Xcode 27 运行器运行 `bash Build-Legacy.sh`。该脚本只生成未签名 IPA，不注册 App ID、发布应用或修改原作者仓库。

在 Windows 上按 [AltStore Classic 官方方法](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) 签名和试装。不用升级 iPadOS。这版的 App ID 与上次的简化版不同；不要卸载旧版，先导出备份。两种版本的数据不会自动合并，简化版可通过 PDF 转移手写内容。

先做一次完整真机检查：启动并查看书架 → 新建笔记 → 唤起笔工具栏并换笔 → 写两页 → 彻底退出后重开 → 导入和导出一份不会影响工作的 PDF。如果使用录音或复习卡，也各测一次。独立真机回归不随构建自动完成。
