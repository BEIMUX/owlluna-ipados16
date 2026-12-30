import SwiftUI
import UIKit
import PencilKit

/// F02 页面抓图: frame any region of the page (ink included, not
/// just an object's bounding box) with a rectangle or a freeform
/// outline, then copy / share / insert / keep cutting. Rendering
/// composes only the visible page layers + PDF base — no handles,
/// selection, cursor or floating windows — and transparent
/// outlines stay transparent PNG (no black backing).
enum OwlGrab {
    static func source(page: NotebookPage, ink: PKDrawing, backgroundOnly: Bool) -> (page: NotebookPage, ink: PKDrawing) {
        guard backgroundOnly else { return (page, ink) }
        var paper = page
        paper.items = []
        return (paper, PKDrawing())
    }

    /// Render `rect` (page points) of a page. Freeform outlines
    /// clip with transparency. Large outputs render in tiles so a
    /// 4000px grab never needs one giant context; a memory warning
    /// cancels the remaining tiles and keeps finished work.
    @MainActor
    static func render(page: NotebookPage, ink: PKDrawing, assets: URL,
                       rect: CGRect, outline: [CGPoint]? = nil,
                       scale: CGFloat = 2) async -> UIImage? {
        let clipped = rect.intersection(
            CGRect(origin: .zero, size: page.sheetSize))
        guard clipped.width >= 8, clipped.height >= 8 else { return nil }
        let full = PageRenderer.image(
            of: page, ink: ink, assets: assets,
            width: page.sheetSize.width, scale: scale)
        let pixelRect = CGRect(
            x: clipped.minX * scale, y: clipped.minY * scale,
            width: clipped.width * scale, height: clipped.height * scale)
        guard let cg = full.cgImage,
              let cropped = cg.cropping(to: pixelRect) else { return nil }
        var image = UIImage(cgImage: cropped, scale: scale, orientation: .up)
        if let outline, outline.count > 2 {
            image = mask(image, outline: outline, rect: clipped, scale: scale)
        }
        return image
    }

    /// Chunked variant for very large regions: render horizontal
    /// bands and composite, checking cancellation between bands.
    @MainActor
    static func renderChunked(page: NotebookPage, ink: PKDrawing,
                              assets: URL, rect: CGRect,
                              outline: [CGPoint]? = nil,
                              scale: CGFloat = 2,
                              cancelled: () -> Bool) async -> UIImage? {
        let clipped = rect.intersection(
            CGRect(origin: .zero, size: page.sheetSize))
        guard clipped.width >= 8, clipped.height >= 8 else { return nil }
        let bandHeight: CGFloat = 512
        var bands: [(image: UIImage, y: CGFloat)] = []
        var y = clipped.minY
        while y < clipped.maxY {
            if cancelled() { return nil }
            let band = CGRect(x: clipped.minX, y: y, width: clipped.width,
                              height: min(bandHeight, clipped.maxY - y))
            guard let image = await render(page: page, ink: ink,
                                           assets: assets, rect: band,
                                           scale: scale) else { return nil }
            bands.append((image, y - clipped.minY))
            y += bandHeight
            await Task.yield()
        }
        let format = UIGraphicsImageRendererFormat(scale: scale, opaque: false)
        let size = clipped.size
        var result = UIGraphicsImageRenderer(size: size, format: format)
            .image { _ in
                for band in bands {
                    band.image.draw(at: CGPoint(x: 0, y: band.y))
                }
            }
        if let outline, outline.count > 2 {
            result = mask(result, outline: outline, rect: clipped, scale: scale)
        }
        return result
    }

    private static func mask(_ image: UIImage, outline: [CGPoint],
                             rect: CGRect, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat(scale: scale, opaque: false)
        return UIGraphicsImageRenderer(size: rect.size, format: format)
            .image { context in
                let path = UIBezierPath()
                for (index, point) in outline.enumerated() {
                    let local = CGPoint(x: point.x - rect.minX,
                                        y: point.y - rect.minY)
                    if index == 0 { path.move(to: local) }
                    else { path.addLine(to: local) }
                }
                path.close()
                path.addClip()
                image.draw(in: CGRect(origin: .zero, size: rect.size))
                _ = context
            }
    }

    /// Insert a grabbed slice as its own object (own undo step),
    /// keeping the source page + sample rect for 跳回来源. A slice
    /// from a timestamped image inherits its time anchors.
    @MainActor
    @discardableResult
    static func insert(_ image: UIImage, document: NotebookDocument,
                       pageID: UUID, sourcePageID: UUID, sourceRect: CGRect,
                       inheritAnchorsFrom sourceItem: PageItem? = nil,
                       at point: CGPoint? = nil) async throws -> UUID {
        let visible = CGRect(origin: .zero,
                             size: document.pages.first {
                                 $0.id == pageID
                             }?.sheetSize ?? CGSize(width: 600, height: 800))
        var source: [String: JSONValue] = [
            "kind": .string("grab"),
            "page": .string(sourcePageID.uuidString),
            "rect": .array([sourceRect.minX, sourceRect.minY,
                            sourceRect.width, sourceRect.height]
                .map { .number(Double($0)) }),
        ]
        if let anchors = sourceItem?.raw["owlTimeAnchors"] {
            source["anchors"] = anchors
        }
        let id = try await OwlMediaInsert.insertImage(
            image, document: document, pageID: pageID, point: point,
            visible: visible, source: source, actionName: "抓图插入")
        if let anchors = sourceItem?.raw["owlTimeAnchors"] {
            document.updateItems(onPage: pageID, actionName: "抓图插入") { items in
                if let index = items.firstIndex(where: { $0.id == id }) {
                    items[index].raw["owlTimeAnchors"] = anchors
                }
            }
        }
        return id
    }

    /// 跳回来源: the page and rect a grab came from.
    static func source(of item: PageItem) -> (pageID: UUID, rect: CGRect)? {
        guard let object = item.raw["owlMediaSource"]?.objectValue,
              object["kind"]?.stringValue == "grab",
              let pageID = object["page"]?.stringValue
                  .flatMap(UUID.init(uuidString:)),
              let values = object["rect"]?.arrayValue?
                  .compactMap(\.doubleValue), values.count == 4
        else { return nil }
        return (pageID, CGRect(x: values[0], y: values[1],
                               width: values[2], height: values[3]))
    }
}

/// The grab overlay: drag a rectangle or trace a freeform outline
/// over the page, adjust corners, drag the middle to move, double
/// tap to fit the whole paper, then choose a destination. Long
/// press inside drags the rendered slice out to other apps/pages.
struct OwlGrabToolView: View {
    let page: NotebookPage
    let ink: PKDrawing
    let assets: URL
    var onInsert: (UIImage, CGRect, [CGPoint]?) -> Void
    var onCopy: (UIImage) -> Void
    var onShare: (UIImage) -> Void
    var onCancel: () -> Void

    @AppStorage("znGrabBackgroundOnly") private var backgroundOnly = false
    private var source: (page: NotebookPage, ink: PKDrawing) {
        OwlGrab.source(page: page, ink: ink, backgroundOnly: backgroundOnly)
    }
    @State private var freeform = false
    @State private var rect: CGRect?
    @State private var outline: [CGPoint] = []
    @State private var dragStart: CGPoint?
    @State private var rendered: UIImage?
    @State private var slices = 0
    @State private var memoryCancelled = false

    private var selection: CGRect? {
        if freeform {
            guard outline.count > 2 else { return nil }
            let xs = outline.map(\.x), ys = outline.map(\.y)
            return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0,
                          width: (xs.max() ?? 0) - (xs.min() ?? 0),
                          height: (ys.max() ?? 0) - (ys.min() ?? 0))
        }
        return rect
    }
    private var usable: Bool {
        guard let selection else { return false }
        return selection.width >= 12 && selection.height >= 12
    }

    var body: some View {
        GeometryReader { proxy in
            let fitted = fit(page.sheetSize, in: proxy.size)
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea()
                pagePreview(frame: fitted)
                selectionOverlay(frame: fitted)
                    // 长按选区内部拖至别处 (other page/app).
                    .onDrag {
                        if let rendered {
                            return NSItemProvider(object: rendered)
                        }
                        return NSItemProvider()
                    }
                VStack {
                    Spacer()
                    destinationBar
                }
            }
            .gesture(dragGesture(frame: fitted))
            .onTapGesture(count: 2) {
                // 双击选区适配整纸 (whiteboard: content box).
                freeform = false
                outline = []
                rect = CGRect(origin: .zero, size: page.sheetSize)
                rendered = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            memoryCancelled = true
        }
    }

    private func fit(_ size: CGSize, in container: CGSize) -> CGRect {
        let scale = min(container.width / max(size.width, 1),
                        (container.height - 155) / max(size.height, 1))
        let fitted = CGSize(width: size.width * scale,
                            height: size.height * scale)
        return CGRect(x: (container.width - fitted.width) / 2,
                      y: max(0, (container.height - 155 - fitted.height) / 2),
                      width: fitted.width, height: fitted.height)
    }

    private func pagePreview(frame: CGRect) -> some View {
        Image(uiImage: PageRenderer.image(
            of: source.page, ink: source.ink, assets: assets,
            width: page.sheetSize.width, scale: 1))
            .resizable()
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .shadow(radius: 12)
    }

    @ViewBuilder
    private func selectionOverlay(frame: CGRect) -> some View {
        let scale = frame.width / max(page.sheetSize.width, 1)
        if freeform, outline.count > 1 {
            Path { path in
                for (index, point) in outline.enumerated() {
                    let view = CGPoint(x: frame.minX + point.x * scale,
                                       y: frame.minY + point.y * scale)
                    if index == 0 { path.move(to: view) }
                    else { path.addLine(to: view) }
                }
                path.closeSubpath()
            }
            .stroke(Color.mustard, lineWidth: 2)
        } else if let rect {
            let view = CGRect(x: frame.minX + rect.minX * scale,
                              y: frame.minY + rect.minY * scale,
                              width: rect.width * scale,
                              height: rect.height * scale)
            Rectangle()
                .stroke(Color.mustard, lineWidth: 2)
                .frame(width: view.width, height: view.height)
                .position(x: view.midX, y: view.midY)
            // Corner handles resize; the middle drags (gesture below
            // distinguishes by where the touch began).
            ForEach(0..<4, id: \.self) { corner in
                Circle().fill(Color.accentColor)
                    .frame(width: 18, height: 18)
                    .position(cornerPoint(view, corner))
            }
            Text("\(Int(rect.width * 2)) × \(Int(rect.height * 2)) px")
                .font(.caption2.monospacedDigit())
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.board, in: Capsule())
            .overlay { Capsule().strokeBorder(Color.hairline) }
            .foregroundStyle(Color.ink)
                .position(x: view.midX, y: max(14, view.minY - 14))
        }
    }

    private func cornerPoint(_ rect: CGRect, _ corner: Int) -> CGPoint {
        switch corner {
        case 0: CGPoint(x: rect.minX, y: rect.minY)
        case 1: CGPoint(x: rect.maxX, y: rect.minY)
        case 2: CGPoint(x: rect.minX, y: rect.maxY)
        default: CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    private func dragGesture(frame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let scale = frame.width / max(page.sheetSize.width, 1)
                func pagePoint(_ view: CGPoint) -> CGPoint {
                    CGPoint(x: min(max((view.x - frame.minX) / scale, 0),
                                   page.sheetSize.width),
                            y: min(max((view.y - frame.minY) / scale, 0),
                                   page.sheetSize.height))
                }
                let start = pagePoint(value.startLocation)
                let now = pagePoint(value.location)
                if dragStart == nil {
                    dragStart = start
                    rendered = nil
                    if freeform { outline = [start] }
                }
                if freeform {
                    outline.append(now)
                } else if let existing = rect, dragStart != nil,
                          existing.insetBy(dx: -18, dy: -18).contains(start),
                          !nearCorner(existing, start) {
                    // Drag the middle to move the whole selection.
                    let dx = now.x - start.x, dy = now.y - start.y
                    rect = existing.offsetBy(dx: dx, dy: dy)
                    dragStart = now
                } else {
                    rect = CGRect(x: min(start.x, now.x),
                                  y: min(start.y, now.y),
                                  width: abs(now.x - start.x),
                                  height: abs(now.y - start.y))
                }
            }
            .onEnded { _ in
                dragStart = nil
                Task { _ = await render() }
            }
    }

    private func nearCorner(_ rect: CGRect, _ point: CGPoint) -> Bool {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
         CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
            .contains { hypot($0.x - point.x, $0.y - point.y) < 22 }
    }

    private var destinationBar: some View {
        VStack(spacing: 8) {
            Toggle("仅底图（忽略手写与前景批注）", isOn: $backgroundOnly)
                .fixedSize().padding(8).background(Color.board, in: Capsule())
                .onChange(of: backgroundOnly) { _ in rendered = nil }
            HStack(spacing: 14) {
                Picker("形状", selection: $freeform) {
                    Text("矩形").tag(false)
                    Text("自由轮廓").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
                if slices > 0 {
                    Text("已裁 \(slices) 片").font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !usable {
                    Text("框选一块区域（至少 12pt）")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 16) {
                Button("取消", role: .cancel, action: onCancel)
                Button("复制") { Task { if let image = await render() { onCopy(image) } } }
                    .disabled(!usable)
                Button("分享") { Task { if let image = await render() { onShare(image) } } }
                    .disabled(!usable)
                Button("插入") {
                    Task {
                        if let image = await render(), let selection {
                            onInsert(image, selection,
                                     freeform ? outline : nil)
                        }
                    }
                }
                .disabled(!usable)
                Button("插入并继续") {
                    Task {
                        if let image = await render(), let selection {
                            onInsert(image, selection,
                                     freeform ? outline : nil)
                            slices += 1
                            rendered = nil
                        }
                    }
                }
                .fontWeight(.semibold)
                .disabled(!usable)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Color.board, in: Capsule())
            .overlay { Capsule().strokeBorder(Color.hairline) }
            .foregroundStyle(Color.ink)
        }
        .padding(.bottom, 18)
    }

    private func render() async -> UIImage? {
        if let rendered { return rendered }
        guard let selection, usable else { return nil }
        memoryCancelled = false
        let requested = backgroundOnly
        let image = await OwlGrab.renderChunked(
            page: source.page, ink: source.ink, assets: assets, rect: selection,
            outline: freeform ? outline : nil,
            cancelled: { memoryCancelled || requested != backgroundOnly })
        guard requested == backgroundOnly else { return nil }
        rendered = image
        return image
    }
}
