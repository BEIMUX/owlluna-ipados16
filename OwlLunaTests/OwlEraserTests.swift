import XCTest
import PencilKit
import SwiftUI
@testable import OwlLuna

final class OwlEraserTests: XCTestCase {
    @MainActor
    func testOverlappingPressureMasksAndPaperOrigin() throws {
        let points = (0...50).map { i in
            PKStrokePoint(location: CGPoint(x: i * 2, y: 20), timeOffset: Double(i) / 60,
                          size: CGSize(width: 5, height: 5), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black),
                              path: PKStrokePath(controlPoints: points, creationDate: Date()))
        let source = PKDrawing(strokes: [stroke])
        let contacts = [12, 20, 28, 20, 12, 20].map {
            PressureEraser.Contact(point: CGPoint(x: 50, y: $0), radius: 6)
        }
        XCTAssertNil(PressureEraser.erasing(contacts, from: source, highlightsOnly: false, eligibleStroke: { _ in false }))
        XCTAssertNil(PressureEraser.erasing(contacts, from: source, highlightsOnly: true))
        let result = try XCTUnwrap(PressureEraser.erasing(contacts, from: source, highlightsOnly: false))
        XCTAssertNotNil(result.strokes.first?.mask)
        let canvas = PageCanvasView(frame: CGRect(x: 0, y: 0, width: 512, height: 512))
        canvas.setPaperOrigin(CGPoint(x: 24.125, y: 98.75))
        canvas.ink = source
        let live = try XCTUnwrap(canvas.drawing.strokes.first)
        XCTAssertEqual(live.transform.a, 8)
        XCTAssertEqual(live.transform.tx, 24.125 * 8)
        var previous: CGFloat = 0
        for width in [0.15, 0.25, 0.5, 0.8, 1.5] {
            let preset = ToolPreset(ink: .pen, color: 0x305080FF, width: width)
            let tool = try XCTUnwrap(preset.tool(zoom: 1, coordinateScale: PageCanvasView.inkScale))
            XCTAssertGreaterThan(tool.width, previous)
            XCTAssertGreaterThan(tool.color.cgColor.alpha, 0)
            previous = tool.width
        }
        XCTAssertTrue(canvas.inkDidChange())
        let reread = try PKDrawing(data: canvas.ink.dataRepresentation())
        XCTAssertEqual(reread.strokes.count, 1)
        XCTAssertEqual(reread.bounds.minX, source.bounds.minX, accuracy: 0.01)
        XCTAssertGreaterThan(try XCTUnwrap(reread.strokes.first).ink.color.cgColor.alpha, 0)
    }

    @MainActor
    func testNamedRoutingFilterDockAndGrab() throws {
        let local = OwlLayer(name: "批注", visible: false)
        let master = OwlLayer(name: "批注", isMaster: true)
        let base = OwlLayer(name: "基础")
        XCTAssertEqual(OwlLayerLogic.assigned(name: "批注", legacy: base.id, in: [base, master, local]), local)
        XCTAssertNil(OwlLayerLogic.assigned(name: "批注", legacy: base.id, in: [base, master]))
        XCTAssertEqual(OwlLayerLogic.assigned(name: nil, legacy: base.id, in: [base]), base)
        let old = try JSONDecoder().decode(Eraser.self, from: Data(#"{"highlighterOnly":true}"#.utf8))
        XCTAssertTrue(old.effectiveFilter.allows(.marker))
        XCTAssertFalse(old.effectiveFilter.allows(.pen))
        XCTAssertFalse(old.eraseObjects)
        XCTAssertTrue(Eraser.Filter.pencil.allows(.pencil))
        XCTAssertFalse(Eraser.Filter.pen.allows(.pencil))
        let groups = [ZNDockGroup(name: "课程", entries: [.text("正文", ZNTextStyle(assignedLayerName: "批注")), .shape("line"), .action("copy")])]
        let decoded = try ZNDockGroup.read(JSONEncoder().encode(groups))
        XCTAssertEqual(decoded[0].entries, groups[0].entries)
        XCTAssertEqual(ZNDockGroup.next(4, count: 5), 0)
        let size = CGSize(width: 350, height: 480)
        var page = NotebookPage(background: .template(.blank), paperColor: .white, size: size)
        page.items = [PageItem(content: .text(TextBox(string: "前景")), center: .zero, size: size)]
        let paper = OwlGrab.source(page: page, ink: PKDrawing(), backgroundOnly: true)
        XCTAssertTrue(paper.page.items.isEmpty && paper.ink.strokes.isEmpty)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(paper.page.sheetSize, size)
    }

    @MainActor
    func testSerialAlertLifecycle() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let state = AlertFixture()
        let host = UIHostingController(rootView: AlertView(state: state))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        for _ in 0..<5 {
            state.first = true
            state.second = true
            for index in 0..<2 {
                for _ in 0..<80 {
                    if let top = host.presentedViewController as? UIAlertController,
                       !top.isBeingDismissed, !top.isBeingPresented,
                       (top.title == "重命名" ? state.first : state.second) { break }
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                let top = try XCTUnwrap(host.presentedViewController as? UIAlertController)
                XCTAssertNil(top.presentedViewController)
                if top.title == "重命名" {
                    XCTAssertTrue(state.first)
                    let field = try XCTUnwrap(top.textFields?.first)
                    field.text = "新名称"
                    field.sendActions(for: .editingChanged)
                    XCTAssertEqual(state.name, "新名称")
                    state.first = false
                } else {
                    XCTAssertTrue(state.second)
                    XCTAssertEqual(top.actions.first?.style, .destructive)
                    state.second = false
                }
                if index == 1 { XCTAssertFalse(state.first || state.second) }
                try await Task.sleep(nanoseconds: 400_000_000)
            }
        }
    }

    @MainActor
    func testNativeInkAndUpgrade() throws {
        let suite = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        store.set(GestureAction.temporaryEraser.rawValue, forKey: SettingsKey.pencilDoubleTap)
        let box = Toolbox(defaults: store)
        XCTAssertEqual(store.string(forKey: SettingsKey.pencilDoubleTap), GestureAction.eraser.rawValue)
        box.takePen()
        box.gestureEraser()
        box.finishEraserRub()
        XCTAssertEqual(box.choice, .eraser)
        XCTAssertFalse(box.isTemporaryEraser)
        var settings = box.eraser
        settings.returnToPen = true
        box.setEraser(settings)
        XCTAssertTrue(Toolbox(defaults: store).eraser.returnToPen)
        for kind in ToolPreset.kinds {
            for width in [0.0, 0.25, 1, 4, 10] {
                let pen = ToolPreset(ink: kind, color: 0x30508000, width: width)
                let tool = try XCTUnwrap(pen.canvasTool)
                XCTAssertGreaterThan(tool.color.cgColor.alpha, 0)
                XCTAssertEqual(tool.width, pen.tool(zoom: 3)?.width)
            }
        }
    }

    @MainActor
    func testTemporaryRubAndManualChoice() async throws {
        let box = Toolbox(defaults: nil)
        let first = try XCTUnwrap(box.pen)
        for _ in 0..<100 {
            XCTAssertTrue(box.toggleTemporaryEraser())
            box.finishEraserRub()
            XCTAssertEqual(box.pen, first)
        }
        XCTAssertTrue(box.toggleTemporaryEraser())
        box.take(.eraser)
        XCTAssertFalse(box.isTemporaryEraser)
        box.finishEraserRub()
        XCTAssertEqual(box.choice, .eraser)
        XCTAssertFalse(box.toggleTemporaryEraser())
        XCTAssertEqual(box.pen, first)

        var options = box.eraser
        options.returnToPen = true
        options.kind = .strokes
        box.setEraser(options)
        box.take(.eraser)
        box.finishEraserRub()
        XCTAssertEqual(box.pen, first)
        XCTAssertTrue(box.toggleTemporaryEraser())
        box.removePen(first.id)
        box.finishEraserRub()
        XCTAssertNotNil(box.pen)
        XCTAssertNotEqual(box.pen?.id, first.id)
    }

    @MainActor
    func testTemporaryEraserRemembersSavedCollectionPenAcrossRestart() async throws {
        let name = "OwlLuna.Eraser.Tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let groups = PenCollections(defaults: defaults)
        groups.create()
        let id = try XCTUnwrap(groups.openID)
        var preset = ToolPreset(ink: .pen, color: 0xC01520FF, width: 2.7)
        preset.opacity = 0.624
        XCTAssertTrue(groups.append(preset, to: id))
        let saved = try XCTUnwrap(groups.current?.pens.first)
        let box = Toolbox(defaults: defaults)
        box.takeExternal(saved)
        box.rememberUsedPen()
        XCTAssertTrue(box.toggleTemporaryEraser())
        XCTAssertEqual(Toolbox(defaults: defaults).pen, saved)
        box.finishEraserRub()
        XCTAssertEqual(box.pen, saved)
        XCTAssertEqual(box.lastUsedPen, saved)
        XCTAssertEqual(PenCollections(defaults: defaults).openID, id)
        XCTAssertTrue(box.toggleTemporaryEraser())
        box.take(.eraser)
        XCTAssertEqual(Toolbox(defaults: defaults).choice, .eraser)
    }
}

private final class AlertFixture: ObservableObject {
    @Published var name = ""
    @Published var first = false
    @Published var second = false
}

private struct AlertView: View {
    @ObservedObject var state: AlertFixture
    var body: some View {
        Color.white.notice("重命名", isPresented: $state.first) {
            OwlField("名称", text: $state.name)
            OwlAction("保存") {}
        }.notice("删除此页", isPresented: $state.second) {
            OwlAction("删除", role: .destructive) {}
            OwlAction("取消", role: .cancel) {}
        }
    }
}
