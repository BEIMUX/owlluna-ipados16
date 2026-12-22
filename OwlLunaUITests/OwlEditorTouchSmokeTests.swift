import XCTest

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
        app.launchArguments = ["-storageRoot", "EditMenuRegression", "-resetStorage", "-seedLibrary", "4",
                               "-skipLaunchAnimation", "-freshToolPresets", "-owlToolTrayEdge", "top"]
        app.launch()
        func control(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }
        func tapControl(_ id: String) {
            let button = control(id)
            assertPresent(button, in: app, id: id)
            XCTAssertTrue(button.isHittable, id)
            button.tap()
        }
        tapControl("notebook.Studio Notes 2")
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
    func testDockedEditorKeepsNormalTapTargets() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-storageRoot", "Build18EditorTouchSmoke",
            "-resetStorage", "-seedLibrary", "4",
            "-skipLaunchAnimation", "-freshToolPresets", "-showPenCollectionShortcutForTest",
            "-owlToolTrayEdge", "top"
        ]
        app.launch()

        func element(_ identifier: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        }
        func tap(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
            let control = element(identifier)
            assertPresent(control, in: app, id: identifier, file: file, line: line)
            XCTAssertTrue(control.isHittable, "Not hittable: \(identifier)", file: file, line: line)
            control.tap()
        }
        func expectSelected(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
            let control = element(identifier)
            let predicate = NSPredicate { _, _ in control.exists && control.isSelected }
            let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 5)
            XCTAssertEqual(result, .completed, identifier, file: file, line: line)
        }

        tap("notebook.Studio Notes 2")
        tap("editor.tools.eraser")
        expectSelected("editor.tools.eraser")
        tap("editor.tools.1")
        expectSelected("editor.tools.1")
        tap("editor.tools.extra.penCollections")
        let penBox = element("editor.pens.floatingTray")
        XCTAssertTrue(penBox.waitForExistence(timeout: 5))
        let collection = element("editor.tools.extra.penCollections")
        collection.press(forDuration: 0.65)
        tap("editor.pens.create")
        tap("editor.pens.manage")
        tap("editor.pens.done")
        XCTAssertTrue(penBox.waitForExistence(timeout: 5), "Opening and closing collection management must preserve the strip")
        tap("editor.tools.extra.penCollections")
        XCTAssertFalse(penBox.exists, "Only tapping the collection button again should close the strip")

        // Finite screen space: the dock and original header must not overlap
        // even when the tab strip is present above the notebook.
        let more = element("editor.more")
        assertPresent(more, in: app, id: "editor.more")
        XCTAssertTrue(more.isHittable)
        let pencil = element("editor.tools.1")
        XCTAssertFalse(pencil.frame.intersects(more.frame))
        let dockedRow = element("editor.tools.dockedRow")
        XCTAssertTrue(dockedRow.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(dockedRow.frame.minY, more.frame.maxY - 2)
        tap("tabs.add")
        tap("beside.notebook.Physics II 3")
        expectSelected("tabs.tab.Physics II 3")
        let original = element("tabs.tab.Studio Notes 2")
        XCTAssertTrue(original.exists && original.isHittable)
        original.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
        expectSelected("tabs.tab.Studio Notes 2")
        tap("editor.tools.eraser")
        expectSelected("editor.tools.eraser")

        tap("editor.tools.extra.text")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.4)).tap()
        let inlineEditor = element("page.text.editor")
        let textBar = element("editor.type.strip")
        XCTAssertTrue(inlineEditor.waitForExistence(timeout: 5))
        XCTAssertTrue(textBar.waitForExistence(timeout: 5))
        XCTAssertLessThan(textBar.frame.midY, inlineEditor.frame.midY)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "editor.type.topDone").count, 1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.28)).tap()
        XCTAssertTrue(inlineEditor.exists, "Blank page tap must not end editing")
        tap("editor.type.topDone")
        XCTAssertFalse(inlineEditor.exists)

        let bookmark = app.buttons["editor.bookmark"]
        assertPresent(bookmark, in: app, id: "editor.bookmark")
        let canPress = NSPredicate { _, _ in bookmark.exists && bookmark.isHittable }
        let visible = XCTNSPredicateExpectation(predicate: canPress, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 12), .completed, "Bookmark must be hittable after editing")
        XCTAssertTrue(app.frame.contains(bookmark.frame), bookmark.debugDescription)
        XCTAssertGreaterThanOrEqual(bookmark.frame.width, 44)
        bookmark.press(forDuration: 0.75)
        let field = element("editor.bookmark.name")
        assertPresent(field, in: app, id: "editor.bookmark.name")
        XCTAssertTrue(field.isHittable, "Long-holding the unmarked page must open the name field")
    }
}
