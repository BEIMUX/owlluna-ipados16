import XCTest

/// 云端 iPad 模拟器全界面简体中文真实渲染走查与自动截屏实验室。
/// 每次构建自动以 zh-Hans 启动应用，依次真实点击核心界面并输出高清 PNG 截图与布局/中文化体检报告。
final class OwlVisualAuditTests: XCTestCase {

    private struct ShotRecord: Codable {
        var step: String
        var file: String
        var note: String
        var headerClipped: Bool
        var visibleLabelsSample: [String]
    }

    @MainActor
    private func outputDir() -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("owl_visual_shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    @discardableResult
    private func tapIfHittable(_ id: String, in app: XCUIApplication, timeout: TimeInterval = 6) -> Bool {
        let el = element(id, in: app)
        guard el.waitForExistence(timeout: timeout) else { return false }
        if el.isHittable {
            el.tap()
            return true
        }
        el.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        return true
    }

    @MainActor
    private func capture(_ name: String, note: String, in app: XCUIApplication,
                         topFloorY: CGFloat? = nil, records: inout [ShotRecord]) {
        // 等待转场动画稳定
        RunLoop.current.run(until: Date().addingTimeInterval(0.45))
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        let filename = "\(name).png"
        let url = outputDir().appendingPathComponent(filename)
        try? shot.pngRepresentation.write(to: url, options: .atomic)

        var clipped = false
        if let floor = topFloorY {
            let done = element("panel.done", in: app)
            if done.exists {
                clipped = done.frame.minY < floor - 3
            }
        }

        let labels = app.buttons.allElementsBoundByIndex.prefix(28).compactMap { btn -> String? in
            let text = btn.label.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        records.append(ShotRecord(
            step: name,
            file: filename,
            note: note,
            headerClipped: clipped,
            visibleLabelsSample: labels
        ))
    }

    @MainActor
    private func closeActivePanel(in app: XCUIApplication) {
        if tapIfHittable("panel.done", in: app, timeout: 1.5) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            return
        }
        let closeButtons = ["完成", "Done", "关闭", "取消", "Cancel"]
        for title in closeButtons {
            let btn = app.buttons[title].firstMatch
            if btn.exists && btn.isHittable {
                btn.tap()
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
                return
            }
        }
        // 轻点画布安全空白区收起非钉住气泡
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.52)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    }

    @MainActor
    func testCaptureFullZoomNotesParityGallery() {
        continueAfterFailure = true
        let originalOrientation = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = originalOrientation }
        XCUIDevice.shared.orientation = .landscapeLeft

        let dir = outputDir()
        if let oldFiles = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for f in oldFiles { try? FileManager.default.removeItem(at: f) }
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(zh-Hans)",
            "-AppleLocale", "zh_CN",
            "-storageRoot", "VisualAuditGallery",
            "-resetStorage",
            "-seedLibrary", "4",
            "-skipLaunchAnimation",
            "-freshToolPresets",
            "-owlToolTrayEdge", "top",
        ]
        app.launch()

        var records: [ShotRecord] = []

        // 1. 首页书架与侧边栏分类
        _ = element("notebook.Studio Notes 2", in: app).waitForExistence(timeout: 12)
        capture("01_home_library", note: "首页书架与侧边栏分类（保留原首页卡片+最近打开/未分类）", in: app, records: &records)

        // 2. 外层八大类主设置
        if tapIfHittable("sidebar.settings", in: app, timeout: 2) || tapIfHittable("index.settings", in: app, timeout: 2) {
            capture("02_main_settings", note: "外层八大分类主设置弹窗（对标 ZoomNotes 9.5.0 p.126）", in: app, records: &records)
            if !tapIfHittable("settings.done", in: app, timeout: 1.5) {
                closeActivePanel(in: app)
            }
        }

        // 3. 进入编辑器（横屏）
        XCTAssertTrue(tapIfHittable("notebook.Studio Notes 2", in: app, timeout: 10), "应当能打开示例笔记进入编辑器")
        let more = element("editor.more", in: app)
        _ = more.waitForExistence(timeout: 10)
        let topBarMaxY = more.exists ? more.frame.maxY : 44
        capture("03_editor_landscape", note: "编辑器横屏主壳层（顶栏图层在右、标签栏、主工具栏、下方收藏入口）", in: app, records: &records)

        // 4. 展开下方紧凑收藏预设条
        if tapIfHittable("editor.favorites.block", in: app, timeout: 2) {
            capture("04_favorites_strip_bottom", note: "下方横向紧凑常用/收藏条（对标 #19 #20）", in: app, records: &records)
        }

        // 5. 编辑器竖屏自适应（优先藏标题，绝不藏左侧按钮）
        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        capture("05_editor_portrait", note: "编辑器竖屏布局（核验优先隐藏标题、保留左侧撤销/重做/工具键）", in: app, records: &records)
        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))

        // 6. 工具总表 11 大类方块网格弹窗 + 全量指令库子页（对标录屏图 06–09）
        if tapIfHittable("editor.tools.card", in: app, timeout: 3) || tapIfHittable("editor.toolSettings", in: app, timeout: 3) {
            capture("06_tools_grid_popover", note: "11大类全量工具网格+三栈独立撤销+左上工作台+右下全量指令库（对标真图 06/07）", in: app, topFloorY: topBarMaxY, records: &records)
            if tapIfHittable("zn.panel.footer.trailing", in: app, timeout: 2) {
                capture("06b_pick_function_tree", note: "全量可搜索折叠功能指令树（对标真图 08/09）", in: app, topFloorY: topBarMaxY, records: &records)
            }
            closeActivePanel(in: app)
        }

        // 7. 画笔渐进披露五合一弹窗（真纸纹试划条 / 样式 / 图层 / 左上选项子页，对标真图 10、20）
        if tapIfHittable("editor.tools.inlinePreview", in: app, timeout: 2) || tapIfHittable("editor.tools.1", in: app, timeout: 3) {
            if !element("editor.tools.pen.options", in: app).exists {
                _ = tapIfHittable("editor.tools.1", in: app, timeout: 2)
            }
            if element("editor.tools.pen.options", in: app).waitForExistence(timeout: 3) {
                capture("07_pen_five_tab_style", note: "画笔渐进披露弹窗-真纸纹实时试划条+样式页+统一底栏（对标真图 10）", in: app, topFloorY: topBarMaxY, records: &records)
                if tapIfHittable("editor.pen.tab.layer", in: app, timeout: 1.5) {
                    capture("07b_pen_five_tab_layer", note: "画笔五合一紧凑弹窗-指定写入图层页（#15）", in: app, topFloorY: topBarMaxY, records: &records)
                }
                if tapIfHittable("editor.pen.advanced.toggle", in: app, timeout: 1.5) {
                    capture("07c_pen_advanced_options", note: "画笔左上角选项子页（自动转换/荧光笔沉底/搜索+?即时说明，对标真图 20）", in: app, topFloorY: topBarMaxY, records: &records)
                }
                closeActivePanel(in: app)
            }
        }

        // 8. 右侧紧凑图层面板 + 钉住坍缩左上角迷你图层常驻窗（对标真图 14）+ 触控笔快捷设置弹窗（对标真图 15）
        if tapIfHittable("editor.layers", in: app, timeout: 3) {
            capture("08_layers_popover", note: "右侧紧凑图层弹窗（含钉住迷你窗按钮）", in: app, topFloorY: topBarMaxY, records: &records)
            if tapIfHittable("panel.pin", in: app, timeout: 2) {
                capture("08b_pinned_mini_layers", note: "点击钉住后坍缩至画布左上角的 ~184pt 迷你图层常驻窗（对标真图 14）", in: app, records: &records)
            } else {
                closeActivePanel(in: app)
            }
        }
        if tapIfHittable("editor.pencilQuick", in: app, timeout: 3) {
            capture("08c_pencil_quick_panel", note: "顶栏触控笔快捷设置弹窗（单指四档映射+悬停预览+左上迷你图层同屏，对标真图 14/15）", in: app, topFloorY: topBarMaxY, records: &records)
            closeActivePanel(in: app)
        }
        _ = tapIfHittable("editor.layers.mini.unpin", in: app, timeout: 1.5)

        // 9. 双列白底大方卡符号库弹窗
        if tapIfHittable("editor.tools.extra.symbols", in: app, timeout: 2) {
            capture("09_symbols_two_col_popover", note: "符号库双列白底大方卡弹窗（对标 spec_p37）", in: app, topFloorY: topBarMaxY, records: &records)
            closeActivePanel(in: app)
        } else if tapIfHittable("editor.more", in: app, timeout: 2) {
            if tapIfHittable("editor.more.symbols", in: app, timeout: 2) {
                capture("09_symbols_two_col_popover", note: "符号库双列白底大方卡弹窗（对标 spec_p37）", in: app, topFloorY: topBarMaxY, records: &records)
                closeActivePanel(in: app)
            } else {
                closeActivePanel(in: app)
            }
        }

        // 10. 分享与导出紧凑弹窗
        if tapIfHittable("editor.export", in: app, timeout: 3) {
            capture("10_share_export_popover", note: "右上角锚定完整导出与分享面板（对标 spec_p57）", in: app, topFloorY: topBarMaxY, records: &records)
            closeActivePanel(in: app)
        }

        // 11. 选中对象编辑菜单弹窗
        if tapIfHittable("editor.more", in: app, timeout: 3), tapIfHittable("editor.more.editMenu", in: app, timeout: 3) {
            capture("11_edit_menu_popover", note: "紧凑编辑菜单弹窗（无闪退、命令全文检索）", in: app, topFloorY: topBarMaxY, records: &records)
            closeActivePanel(in: app)
        }

        // 12. 真实点击导入文件 -> 验证系统文件选择器确实弹出
        if tapIfHittable("editor.more", in: app, timeout: 3), tapIfHittable("editor.more.importFile", in: app, timeout: 3) {
            let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["取消", "Cancel"] as NSArray)).firstMatch
            if cancel.waitForExistence(timeout: 8) {
                capture("12_system_import_picker_open", note: "系统文件导入浏览器真实弹出画面（验证 #13 导入必响应）", in: app, records: &records)
                cancel.tap()
            }
        }

        if let summaryData = try? JSONEncoder().encode(records) {
            try? summaryData.write(to: dir.appendingPathComponent("visual_audit_summary.json"), options: .atomic)
        }
        XCTAssertEqual(app.state, .runningForeground)
    }
}
