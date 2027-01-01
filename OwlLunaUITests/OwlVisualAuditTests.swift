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
        if let button = owlAuditButton(id, in: app) { return button }
        return app.descendants(matching: .any).matching(identifier: id).firstMatch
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
        return false
    }

    @MainActor
    private func capture(_ name: String, note: String, in app: XCUIApplication,
                         topFloorY: CGFloat? = nil, records: inout [ShotRecord]) {
        let anchors = [
            "01": "notebook.Studio Notes 2", "02": "settings.done",
            "03": "editor.more", "04": "editor.favorites.bar", "05": "editor.more",
            "06": "editor.tools.card.list", "06b": "editor.pickFunction.tree",
            "07": "editor.pen.tab.style", "07b": "editor.pen.tab.layer", "07c": "editor.pen.advanced.panel",
            "08": "editor.layers.add", "08b": "editor.layers.miniOverlay", "08c": "editor.pencil.singleFingerToggle",
            "09": "editor.symbols.panel", "10": "export.target", "11": "editor.editMenu.panel"
        ]
        let key = String(name.prefix { $0 != "_" })
        if let id = anchors[key] {
            let control = element(id, in: app)
            guard control.waitForExistence(timeout: 10) else {
                try? XCUIScreen.main.screenshot().pngRepresentation.write(
                    to: outputDir().appendingPathComponent("diagnostic_\(key).png"), options: .atomic)
                XCTFail("\(name) 找不到 \(id)")
                return
            }
            if key == "07" || key == "07b" {
                guard control.isSelected else { XCTFail("\(name) 画笔分段未选中"); return }
            }
        }
        if key == "03" || key == "05" {
            guard (app.frame.width > app.frame.height) == (key == "03") else {
                XCTFail("\(name) 方向不符")
                return
            }
        }
        // 等待转场动画稳定
        RunLoop.current.run(until: Date().addingTimeInterval(0.45))
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        let filename = "\(name).png"
        let url = outputDir().appendingPathComponent(filename)
        do { try shot.pngRepresentation.write(to: url, options: .atomic) }
        catch { XCTFail(error.localizedDescription); return }

        var clipped = false
        if let floor = topFloorY {
            let done = element("panel.done", in: app)
            if done.exists {
                clipped = done.frame.minY < floor - 3
            }
        }

        let labels = app.buttons.allElementsBoundByIndex.prefix(4).compactMap { btn -> String? in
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
        do {
            try JSONEncoder().encode(records).write(
                to: outputDir().appendingPathComponent("visual_audit_summary.json"), options: .atomic)
        } catch { XCTFail(error.localizedDescription) }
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
            "-owlAuditEditor",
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

        // 2. 九类双栏设置
        if tapIfHittable("sidebar.settings", in: app, timeout: 2) || tapIfHittable("index.settings", in: app, timeout: 2) {
            XCTAssertTrue(element("settings.search", in: app).waitForExistence(timeout: 5))
            if app.frame.width > 900 {
                for category in ["general", "palm", "stylus", "interface", "drawing", "recognition", "workspaces", "backup", "about"] {
                    XCTAssertTrue(element("settings.category." + category, in: app).exists, category)
                }
                XCTAssertTrue(tapIfHittable("settings.category.interface", in: app, timeout: 2))
                XCTAssertTrue(element("settings.appearance", in: app).waitForExistence(timeout: 3))
            }
            capture("02_main_settings", note: "九类双栏设置、搜索与范围切换", in: app, records: &records)
            if !tapIfHittable("settings.done", in: app, timeout: 1.5) {
                closeActivePanel(in: app)
            }
        }

        // 3. 进入编辑器（横屏）
        owlOpenAuditEditor(in: app)
        // Capture the simulator display without querying the accessibility tree.
        // This diagnostic never counts as a verified editor screenshot.
        try? XCUIScreen.main.screenshot().pngRepresentation.write(
            to: dir.appendingPathComponent("diagnostic_editor_entry.png"), options: .atomic)
        let more = element("editor.more", in: app)
        _ = more.waitForExistence(timeout: 10)
        let topBarMaxY = more.exists ? more.frame.maxY : 44
        capture("03_editor_landscape", note: "编辑器横屏主壳层（顶栏图层在右、标签栏、主工具栏、下方收藏入口）", in: app, records: &records)

        // 4. 展开下方紧凑收藏预设条
        // 不用启动参数锁死 AppStorage，否则点击展开后读回的仍为 NO。
        if element("editor.favorites.bar", in: app).exists {
            _ = tapIfHittable("editor.favorites.collapse", in: app)
        }
        let favorites = app.buttons["editor.favorites.block"].firstMatch
        let paper = app.buttons["editor.backToPaper"].firstMatch
        let pages = element("editor.leftPagesBar", in: app)
        XCTAssertTrue(pages.exists && favorites.isHittable && paper.isHittable)
        if pages.exists && favorites.exists && paper.exists {
            XCTAssertFalse(pages.frame.intersects(favorites.frame))
            XCTAssertFalse(favorites.frame.intersects(paper.frame))
            XCTAssertFalse(pages.frame.intersects(paper.frame))
        }
        if tapIfHittable("editor.favorites.block", in: app, timeout: 2) {
            capture("04_favorites_strip_bottom", note: "下方横向紧凑常用/收藏条（对标 #19 #20）", in: app, records: &records)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.55)).tap()
            XCTAssertTrue(favorites.waitForExistence(timeout: 6) && favorites.isHittable)
        }

        // 5. 编辑器竖屏自适应（优先藏标题，绝不藏左侧按钮）
        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        capture("05_editor_portrait", note: "编辑器竖屏布局（核验优先隐藏标题、保留左侧撤销/重做/工具键）", in: app, records: &records)
        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))

        // 6. 工具总表 11 大类方块网格弹窗 + 全量指令库子页（对标录屏图 06–09）
        if tapIfHittable("editor.tools.card", in: app, timeout: 5) {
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
            let opacity = app.staticTexts["editor.layers.opacity.title"].firstMatch
            let background = app.staticTexts["editor.layers.background.title"].firstMatch
            XCTAssertTrue(opacity.waitForExistence(timeout: 2) && background.exists)
            if opacity.exists && background.exists {
                XCTAssertGreaterThanOrEqual(background.frame.minY - opacity.frame.midY, 20,
                                            "图层不透明度滑块被背景设置裁切")
            }
            if tapIfHittable("panel.pin", in: app, timeout: 2) {
                capture("08b_pinned_mini_layers", note: "点击钉住后坍缩至画布左上角的 ~184pt 迷你图层常驻窗（对标真图 14）", in: app, records: &records)
                let fullPanel = app.buttons["editor.layers.add"].firstMatch
                XCTAssertFalse(fullPanel.exists, "钉住后大图层窗仍未收起")
                if fullPanel.exists { closeActivePanel(in: app) }
                XCTAssertTrue(app.buttons["editor.layers.mini.unpin"].firstMatch.isHittable)
            } else {
                closeActivePanel(in: app)
            }
        }
        if tapIfHittable("editor.pencilQuick", in: app, timeout: 3) {
            capture("08c_pencil_quick_panel", note: "顶栏触控笔快捷设置弹窗（单指四档映射+悬停预览+左上迷你图层同屏，对标真图 14/15）", in: app, topFloorY: topBarMaxY, records: &records)
            closeActivePanel(in: app)
        }
        XCTAssertTrue(tapIfHittable("editor.layers.mini.unpin", in: app, timeout: 4))
        XCTAssertTrue(app.buttons["editor.more"].firstMatch.isHittable, "取消钉住后必须能操作顶栏")

        // 9. 双列白底大方卡符号库弹窗
        var openedSymbols = tapIfHittable("editor.tools.extra.symbols", in: app, timeout: 2)
        if !openedSymbols && tapIfHittable("editor.add", in: app, timeout: 2) {
            let row = app.buttons["符号库…"].firstMatch
            if row.waitForExistence(timeout: 3) {
                let list = app.scrollViews.containing(.button, identifier: "符号库…").firstMatch
                for _ in 0..<3 where !row.isHittable && list.exists { list.swipeUp() }
                if row.isHittable { row.tap(); openedSymbols = true }
            }
            if !openedSymbols { closeActivePanel(in: app) }
        }
        if openedSymbols {
            capture("09_symbols_two_col_popover", note: "符号库双列白底大方卡弹窗（对标 spec_p37）", in: app, topFloorY: topBarMaxY, records: &records)
            closeActivePanel(in: app)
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
            if let cancel = owlAuditDocumentBrowser(in: app) {
                capture("12_system_import_picker_open", note: "系统文件导入浏览器真实弹出画面（验证 #13 导入必响应）", in: app, records: &records)
                cancel.tap()
                let back = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"),
                                                     object: app.navigationBars.buttons["editor.more"].firstMatch)
                XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 15), .completed)
            } else {
                try? XCUIScreen.main.screenshot().pngRepresentation.write(
                    to: dir.appendingPathComponent("diagnostic_12.png"), options: .atomic)
                XCTFail("文件窗口未就绪")
            }
        }

        let core = records.filter { $0.step.dropFirst(2).first == "_" }
        XCTAssertEqual(Set(core.map { String($0.step.prefix(2)) }),
                       Set((1...12).map { String(format: "%02d", $0) }))
        XCTAssertEqual(core.count, 12)
        XCTAssertFalse(records.contains { $0.headerClipped })
        XCTAssertEqual(app.state, .runningForeground)
    }
}
