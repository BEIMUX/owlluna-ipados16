import XCTest

/// 导航栏中的同名背景视图可能先于按钮出现。只在实际按钮上测可点性。
@MainActor
func owlAuditButton(_ id: String, in app: XCUIApplication) -> XCUIElement? {
    let toolbar = ["editor.more", "editor.add", "editor.tools.card", "editor.toolSettings",
                   "editor.layers", "editor.export", "editor.pencilQuick"]
    if toolbar.contains(id) {
        let button = app.navigationBars.buttons[id].firstMatch
        if button.waitForExistence(timeout: id == "editor.more" ? 12 : 2), button.isHittable { return button }
    } else if !id.hasPrefix("editor.tools.card.import") && id != "editor.favorites.block" {
        return nil
    }
    let buttons = app.buttons.matching(identifier: id)
    if buttons.firstMatch.exists && buttons.firstMatch.isHittable { return buttons.firstMatch }
    let matches = buttons.allElementsBoundByIndex
    if let hit = matches.first(where: { $0.isHittable }) { return hit }
    print("EDITOR_BUTTON=\(id) frames=\(matches.map { $0.frame })")
    return matches.first
}

/// 文件服务分两步加载。先等导航按钮，再等远端文件列表，防止连续扫描
/// 尚未接入的完整辅助功能树。两项都通过才允许截图或点击取消。
@MainActor
func owlAuditDocumentBrowser(in app: XCUIApplication) -> XCUIElement? {
    let cancel = app.buttons.matching(NSPredicate(
        format: "label IN %@", ["Cancel", "取消", "Close", "关闭"] as NSArray)).firstMatch
    let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: cancel)
    guard cancel.waitForExistence(timeout: 50),
          XCTWaiter.wait(for: [ready], timeout: 12) == .completed else {
        print("IMPORT_PICKER_STATE=cancel-unavailable")
        return nil
    }
    let browser = app.descendants(matching: .any).matching(NSPredicate(
        format: "label IN %@", ["Browse", "浏览", "Recents", "最近项目", "最近使用", "On My iPad", "我的 iPad",
                                "iCloud Drive", "iCloud 云盘", "Locations", "位置", "Recently Deleted", "最近删除"] as NSArray
    )).firstMatch
    guard browser.waitForExistence(timeout: 30), cancel.isHittable else {
        print("IMPORT_PICKER_STATE=browser-content-unavailable")
        return nil
    }
    return cancel
}

/// 画布首次建好之前不向正在切换页面的进程请求完整辅助功能树。
/// 收到信号后仍须逐一验证并点按真实控件。信号本身不作为通过依据。
@MainActor
func owlOpenAuditEditor(in app: XCUIApplication) {
    let notebook = app.descendants(matching: .any).matching(identifier: "notebook.Studio Notes 2").firstMatch
    let shelf = app.scrollViews["library.scroll"].firstMatch
    _ = notebook.waitForExistence(timeout: 12)
    for _ in 0..<3 {
        if notebook.exists && notebook.isHittable { break }
        guard shelf.exists && shelf.isHittable else { break }
        shelf.swipeUp()
    }
    guard notebook.exists, notebook.isHittable else {
        XCTFail("示例笔记不可点击")
        return
    }
    let signal = CFNotificationCenterGetDarwinNotifyCenter()
    let expectation = XCTestExpectation(description: "编辑器画布已显示")
    let observer = Unmanaged.passUnretained(expectation).toOpaque()
    let name = "org.owlluna.audit.canvasAppeared" as CFString
    CFNotificationCenterAddObserver(signal, observer, { _, context, _, _, _ in
        guard let context else { return }
        Unmanaged<XCTestExpectation>.fromOpaque(context).takeUnretainedValue().fulfill()
    }, name, nil, .deliverImmediately)
    defer {
        CFNotificationCenterRemoveEveryObserver(signal, observer)
        withExtendedLifetime(expectation) {}
    }
    notebook.tap()
    let start = ProcessInfo.processInfo.systemUptime
    let ready = XCTWaiter.wait(for: [expectation], timeout: 90) == .completed
    print("EDITOR_ENTRY=appeared:\(ready) elapsed:\(ProcessInfo.processInfo.systemUptime - start)")
}

final class OwlEditorTouchSmokeTests: XCTestCase {
    // All UI runs use a fresh, seeded test library. Record the exposed
    // controls on failure to distinguish overflow from a missing identifier.
    @MainActor
    private func assertPresent(_ item: XCUIElement, in app: XCUIApplication, id: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        guard !item.waitForExistence(timeout: 12) else { return }
        let controls = app.debugDescription.split(separator: "\n").filter {
            $0.contains("Button") || $0.contains("NavigationBar") || $0.contains("MenuItem")
        }.suffix(100)
        print("Missing UI control: " + id + "\n" + controls.joined(separator: "\n"))
        XCTFail("Missing control: " + id, file: file, line: line)
    }

    @MainActor
    func testEditMenuCanOpenAndScroll() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-storageRoot", "EditMenuRegression", "-resetStorage", "-seedLibrary", "4", "-owlAuditEditor",
                               "-skipLaunchAnimation", "-freshToolPresets", "-owlToolTrayEdge", "top"]
        app.launch()
        func control(_ id: String) -> XCUIElement {
            element(id, in: app)
        }
        func tapControl(_ id: String) {
            let button = control(id)
            assertPresent(button, in: app, id: id)
            XCTAssertTrue(button.isHittable, id)
            button.tap()
        }
        owlOpenAuditEditor(in: app)
        for turn in 0..<3 {
            tapControl("editor.more")
            tapControl("editor.more.editMenu")
            let panel = app.scrollViews["editor.editMenu.panel"]
            XCTAssertTrue(panel.waitForExistence(timeout: 12))
            let done = app.buttons["panel.done"]
            assertPresent(done, in: app, id: "panel.done")
            XCTAssertTrue(done.isHittable)
            let headerY = done.frame.midY
            XCTAssertLessThan(headerY, panel.frame.minY)
            XCTAssertTrue(control("editor.editMenu.eHub").waitForExistence(timeout: 5))
            for _ in 0..<(turn == 0 ? 6 : 1) {
                panel.swipeUp()
                XCTAssertEqual(app.state, .runningForeground)
                XCTAssertTrue(panel.exists)
            }
            XCTAssertTrue(done.isHittable)
            XCTAssertEqual(done.frame.midY, headerY, accuracy: 2)
            done.tap()
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: panel)
            XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed)
        }
        tapControl("editor.tools.eraser")
        tapControl("editor.tools.1")
    }

    @MainActor
    private func launchEditor(_ root: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-storageRoot", root,
            "-resetStorage", "-seedLibrary", "4",
            "-skipLaunchAnimation", "-freshToolPresets", "-showPenCollectionShortcutForTest",
            "-owlToolTrayEdge", "top"
        ]
        if root == "ImportPickerRegression" { app.launchArguments.append("-owlAuditEditor") }
        app.launch()

        return app
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        if let button = owlAuditButton(identifier, in: app) { return button }
        return app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func tap(_ identifier: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let control = element(identifier, in: app)
        assertPresent(control, in: app, id: identifier, file: file, line: line)
        XCTAssertTrue(control.isHittable, "Not hittable: \(identifier)", file: file, line: line)
        control.tap()
    }

    @MainActor
    func testPortraitEditorHasReachableCommandsAndStablePanelHeader() {
        let old = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = old }
        XCUIDevice.shared.orientation = .portrait
        let app = launchEditor("ChromeRegression")
        tap("notebook.Studio Notes 2", in: app)
        let more = element("editor.more", in: app)
        assertPresent(more, in: app, id: "editor.more")
        XCTAssertGreaterThanOrEqual(more.frame.width, 44)
        XCTAssertGreaterThanOrEqual(more.frame.height, 44)
        XCTAssertGreaterThan(element("editor.layers", in: app).frame.midX, app.frame.midX)
        XCTAssertLessThan(element("editor.undo", in: app).frame.midX, app.frame.midX)
        XCTAssertGreaterThan(element("editor.favorites.block", in: app).frame.midY, app.frame.midY)
        tap("editor.toolSettings", in: app)
        let done = element("panel.done", in: app)
        assertPresent(done, in: app, id: "panel.done")
        XCTAssertGreaterThanOrEqual(done.frame.height, 44)
        XCTAssertGreaterThanOrEqual(done.frame.minY, more.frame.maxY - 1)
        tap("panel.pin", in: app)
        tap("panel.pin", in: app)
        tap("panel.done", in: app)
        tap("editor.favorites.block", in: app)
        let bar = element("editor.favorites.bar", in: app)
        assertPresent(bar, in: app, id: "editor.favorites.bar")
        XCTAssertGreaterThan(bar.frame.midY, app.frame.midY)
    }

    /// #13. A menu disappearing alone is not success. Check the actual system
    /// document browser, cancel without touching files, then reopen immediately.
    @MainActor
    func testImportPickerFromMoreAndInsertCanReopenAfterCancel() {
        let original = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = original }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launchEditor("ImportPickerRegression")
        owlOpenAuditEditor(in: app)
        assertPresent(element("editor.more", in: app), in: app, id: "editor.more")
        for entry in ["word", "more", "insert", "more", "importWord", "importPDF", "importImage"] {
            print("IMPORT_PICKER_ATTEMPT=\(entry)")
            if entry == "insert" {
                let add = element("editor.add", in: app)
                if add.exists && add.isHittable {
                    tap("editor.add", in: app)
                } else {
                    tap("editor.more", in: app)
                    tap("editor.more.add", in: app)
                }
                tap("editor.insert.file", in: app)
            } else if entry == "word" || entry == "more" {
                tap("editor.more", in: app)
                tap(entry == "word" ? "editor.more.word" : "editor.more.importFile", in: app)
            } else {
                tap("editor.tools.card", in: app)
                let grid = app.scrollViews["editor.tools.card.list"].firstMatch
                assertPresent(grid, in: app, id: "editor.tools.card.list")
                let id = "editor.tools.card.\(entry)"
                let tile = app.buttons[id].firstMatch
                for _ in 0..<7 {
                    if tile.exists && tile.isHittable { break }
                    grid.swipeUp()
                }
                tap(id, in: app)
            }
            let cancel = owlAuditDocumentBrowser(in: app)
            let visible = cancel != nil
            print("IMPORT_PICKER_STATE=\(entry) app=\(app.state.rawValue) browser=\(visible)")
            if entry == "word" || !visible {
                let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("picker_\(entry).png")
                try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url, options: .atomic)
            }
            guard let cancel else { return XCTFail("文件窗口未就绪 \(entry)") }
            print("IMPORT_PICKER_VISIBLE=\(entry)")
            cancel.tap()
            let back = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"),
                                                  object: element("editor.more", in: app))
            XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 8), .completed)
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    @MainActor
    func testDockedEditorKeepsNormalTapTargets() {
        let app = launchEditor("Build18EditorTouchSmoke")
        func expectSelected(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
            let control = app.buttons[identifier].firstMatch
            let predicate = NSPredicate { _, _ in control.exists && control.isSelected }
            let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 18)
            if result != .completed {
                let controls = app.debugDescription.split(separator: "\n").filter {
                    $0.contains("editor.tools.") || $0.contains("tabs.tab.")
                }.prefix(30)
                print(controls.joined(separator: "\n"))
            }
            XCTAssertEqual(result, .completed, identifier, file: file, line: line)
        }

        tap("notebook.Studio Notes 2", in: app)
        tap("editor.tools.eraser", in: app)
        expectSelected("editor.tools.eraser")
        tap("editor.tools.1", in: app)
        expectSelected("editor.tools.1")
        tap("editor.tools.extra.penCollections", in: app)
        let penBox = element("editor.pens.floatingTray", in: app)
        XCTAssertTrue(penBox.waitForExistence(timeout: 5))
        let collection = element("editor.tools.extra.penCollections", in: app)
        collection.press(forDuration: 0.65)
        tap("editor.pens.create", in: app)
        tap("editor.pens.manage", in: app)
        tap("editor.pens.done", in: app)
        XCTAssertTrue(penBox.waitForExistence(timeout: 5), "Opening and closing collection management must preserve the strip")
        tap("editor.tools.extra.penCollections", in: app)
        XCTAssertFalse(penBox.exists, "Only tapping the collection button again should close the strip")

        // Finite screen space: the dock and original header must not overlap
        // even when the tab strip is present above the notebook.
        let more = element("editor.more", in: app)
        assertPresent(more, in: app, id: "editor.more")
        XCTAssertTrue(more.isHittable)
        let pencil = element("editor.tools.1", in: app)
        XCTAssertFalse(pencil.frame.intersects(more.frame))
        let dockedRow = element("editor.tools.dockedRow", in: app)
        XCTAssertTrue(dockedRow.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(dockedRow.frame.minY, more.frame.maxY - 2)
        tap("tabs.add", in: app)
        tap("beside.notebook.Physics II 3", in: app)
        expectSelected("tabs.tab.Physics II 3")
        let original = element("tabs.tab.Studio Notes 2", in: app)
        XCTAssertTrue(original.exists && original.isHittable)
        original.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
        expectSelected("tabs.tab.Studio Notes 2")
        tap("editor.tools.eraser", in: app)
        expectSelected("editor.tools.eraser")
    }

    @MainActor
    func testBookmarkAfterTextEditing() {
        let app = launchEditor("BookmarkTouchRegression")

        tap("notebook.Studio Notes 2", in: app)
        tap("editor.tools.extra.text", in: app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.4)).tap()
        let inlineEditor = element("page.text.editor", in: app)
        let textBar = element("editor.type.strip", in: app)
        XCTAssertTrue(inlineEditor.waitForExistence(timeout: 5))
        XCTAssertTrue(textBar.waitForExistence(timeout: 5))
        XCTAssertLessThan(textBar.frame.midY, inlineEditor.frame.midY)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "editor.type.topDone").count, 1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.28)).tap()
        XCTAssertTrue(inlineEditor.exists, "Blank page tap must not end editing")
        tap("editor.type.topDone", in: app)
        XCTAssertFalse(inlineEditor.exists)

        let bookmark = app.buttons["editor.bookmark"]
        assertPresent(bookmark, in: app, id: "editor.bookmark")
        let canPress = NSPredicate { _, _ in bookmark.exists && bookmark.isHittable }
        let visible = XCTNSPredicateExpectation(predicate: canPress, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 12), .completed, "Bookmark must be hittable after editing")
        XCTAssertTrue(app.frame.contains(bookmark.frame), bookmark.debugDescription)
        XCTAssertGreaterThanOrEqual(bookmark.frame.width, 44)
        bookmark.press(forDuration: 0.75)
        let field = element("editor.bookmark.name", in: app)
        assertPresent(field, in: app, id: "editor.bookmark.name")
        XCTAssertTrue(field.isHittable, "Long-holding the unmarked page must open the name field")
    }
}
