# J 工程组接线说明（给各功能组）

新文件都在同步文件夹内，Xcode 自动纳入编译，无需改 pbxproj。
本地验证：`python3 Verification/run_all_j.py`（快速）/ `--full` 重做样本；
有 swiftc 的机器：`bash Verification/Verify-JEngineering.sh`。

## 新工程文件与接线点

| 文件 | 提供 | 接线点（谁改） |
|---|---|---|
| `Services/OwlCommandRouter.swift` | CommandID 注册表、A04 七类目录、canExecute+中文禁用原因、失效 ID 跳过报告 | EditorView `use(_:)`、快捷格布局校验、常用功能池、键盘快捷键改走 `dispatch`；按钮禁用态读 `disabledReason` |
| `Services/OwlMediaAdapter.swift` | capabilities 动态推导、J09 文案、12/5s 超时、单次重试、代号防旧回调、时间点自动/手工标记、MediaAdapter 协议 | OwlVideo* 按 `OwlMediaSessionState` 算能力点亮记时/截图/字幕钮；加载/定位走 `OwlMediaRequestGate` |
| `Services/OwlDocumentStore.swift` | actor 修订校验 `apply(expectedRevision)`、保存快照确认、后台核对票据 | NotebookDocument 保存路径；导出/OCR/取帧回前台先 `OwlBackgroundGate.accept` |
| `Services/OwlUndoPolicy.swift` | 属性松手一条 `OwlPropertyScrub`、100步/64MB 栈、图层/符号/书签侧栈、临时工具返回栈、面板唯一实例、单发声、会话状态机 | 透明度/线宽滑条、图层/符号/书签操作进侧栈、临时橡皮、集合/播放/文字面板、录音与视频互斥 |
| `Services/OwlGestureArbiter.swift` | J03 冲突表判定、全部阈值常量、锁轴/±90/亮度恢复、弹窗命中区 | 画布/视频/面板手势引用阈值与 `owner(for:)`，不再各写数字 |
| `Services/OwlModelSchema.swift` | Link hitPath/viewRect/fallback、Bookmark layers/hold/transition、TimeAnchor frameMs/origin/captionRef、Table 单元格 ID、Image 蒙版/校正矩阵、反向引用表、模型校验 | 链接/书签/时间卡写入时填新字段；删目标前查 `OwlReverseReferenceIndex`；打开文档跑 `OwlModelValidator` |
| `Services/OwlOperationLog.swift` | 追加日志序号回放、截断隔离、逐级迁移临时副本、故障注入 hook、磁盘满/只读文案、索引重建、附件重定位 | NotebookPackage 保存路径旁路加日志；迁移走 `OwlMigration.migrate` |
| `Services/OwlPerformance.swift` | 512 图块键+LRU、脏区并集、时延百分位与预算判定、测量记录格式 | PageRenderer 图块缓存换键；真机测量用 `OwlLatencyRecorder` 采满 100 次 |
| `Design/OwlAccessibility.swift` | 焦点顺序六区、中文名/已选/禁用原因、滑条直输+增减、辅助排序、Esc 层栈、大字换行、减少动态 80ms | 顶栏/标签/工具/画布/面板加 `owlFocusZone`；各滑条换 `OwlAccessibleSlider`；拖序列表加 `owlReorderActions` |
| `Design/OwlClampedSurfaces.swift` | `owlClampedSheet`/`owlClampedAlert`/`OwlMoreMenu`/`OwlClampedSharePresenter` | 编辑器内 `.sheet`/`.alert`/系统 Menu/分享改走钳制版（有停靠行走中间区卡片，无停靠行走系统呈现） |
| `Design/PanelPresenter.swift`（已改） | AdaptingPanel 紧凑宽有停靠行时不走系统 sheet | 无需接线，已生效 |

## 产物（Verification/j-output/）

- `回归登记表.{json,md}` J01：67 编号、M1/M2/M3 分期、同编号回归场景、通过必有真机证据校验
- `验收记录.{json,csv}` + `设备矩阵.json` J10：73 用例（A01–J12+T01–T06）全字段载体
- `samples/` S1 三页文档、S2 带帧号视频（有/无字幕）+不支持格式+被移走、S3 PDF+密码样本（owl1234）、旧格式 manifest
- `benchmark/` 100/500 页 PDF、5000 笔、20 照片、1080p 段、性能测量记录
- `T01-T06联调记录.json`、`J12收口清单.json`、`J工程验收汇总.{json,md}`

## 仍待真机（已在登记表/验收记录记待测，未冒充通过）

笔延迟与帧 p95、吸附/停靠手感、双阅读器实点链接、2 倍速截帧字幕、
90 分钟真机长时、原版五状态录制、尺寸 10 次实测中位数、M0 测量录像。
