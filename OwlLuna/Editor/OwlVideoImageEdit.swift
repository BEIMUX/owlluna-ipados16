import SwiftUI
import UIKit
import CoreImage

/// F03 透明、蒙版、透视与压缩 — non-destructive image editing.
///
/// The model lives in the item's raw dictionary (`owlImgEdit`)
/// beside a pointer to the untouched original asset
/// (`owlImgOriginal`). Applying renders FROM the original into a
/// brand-new asset file (copy-on-write: a second placement of the
/// same photo never changes), so opacity never stacks, 还原 swaps
/// the original back, and undo twice returns to the initial state
/// still re-editable. OwlEditMenu (E组) only needs to present
/// `OwlImageMaskPanel` for the selected image item.
struct OwlImageEditState: Codable, Equatable {
    enum MaskShape: String, Codable, CaseIterable {
        case none, rectangle, ellipse, roundedRectangle, freeform
        var title: String {
            switch self {
            case .none: "无蒙版"
            case .rectangle: "矩形"
            case .ellipse: "椭圆"
            case .roundedRectangle: "圆角矩形"
            case .freeform: "自由轮廓"
            }
        }
    }
    var maskShape: MaskShape = .none
    /// Freeform outline, normalised 0...1 points (flattened x,y).
    var maskOutline: [Double] = []
    /// Asset file of a transparent image used as the mask.
    var maskFile: String?
    /// 保留内侧 (false) or 反选 (true). The mask transform is
    /// relative to the image, so it moves/scales with it.
    var maskInvert = false
    var maskInset: Double = 0.08
    /// Single opacity applied from the original every time.
    var opacity: Double = 1
    /// Colour threshold: pixels brighter than this become clear.
    var threshold: Double?
    /// Chroma key colour (hex RRGGBB) + tolerance 0...1.
    var chromaHex: String?
    var chromaTolerance: Double = 0.18
    /// Palette mapping targets (hex RRGGBB list).
    var paletteHexes: [String] = []
    var grayscale = false
    /// Perspective quad, normalised corners TL,TR,BR,BL (x,y ×4).
    var perspective: [Double] = []
    /// Free warp: 4×4 grid offsets, normalised (dx,dy ×16).
    var warp: [Double] = []

    var isIdentity: Bool {
        maskShape == .none && maskFile == nil && opacity >= 0.999
            && threshold == nil && chromaHex == nil && paletteHexes.isEmpty
            && !grayscale && perspective.isEmpty && warp.isEmpty
    }
}

enum OwlImageEdit {
    static func state(of item: PageItem) -> OwlImageEditState {
        guard let value = item.raw["owlImgEdit"],
              let data = try? value.serialized(pretty: false),
              let state = try? JSONDecoder().decode(
                  OwlImageEditState.self, from: data) else {
            return OwlImageEditState()
        }
        return state
    }

    static func originalFile(of item: PageItem) -> String? {
        item.raw["owlImgOriginal"]?.stringValue ?? item.assetFile
    }

    /// Quad validation: self-intersecting (bow-tie) or near-zero
    /// area quads disable 确认 (F03 acceptance).
    static func quadIsValid(_ quad: [CGPoint]) -> Bool {
        guard quad.count == 4 else { return false }
        func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        // Consistent winding = convex, non-self-intersecting.
        let signs = (0..<4).map {
            cross(quad[$0], quad[($0 + 1) % 4], quad[($0 + 2) % 4])
        }
        guard signs.allSatisfy({ $0 > 0 }) || signs.allSatisfy({ $0 < 0 })
        else { return false }
        var area: CGFloat = 0
        for i in 0..<4 {
            let a = quad[i], b = quad[(i + 1) % 4]
            area += a.x * b.y - b.x * a.y
        }
        return abs(area) / 2 > 0.01
    }

    // MARK: Render (always from the original)

    static func render(original: UIImage, state: OwlImageEditState,
                       maskImage: UIImage? = nil) -> UIImage {
        var image = original
        if state.perspective.count == 8 {
            image = perspective(image, quad: stride(
                from: 0, to: 8, by: 2).map {
                    CGPoint(x: state.perspective[$0],
                            y: state.perspective[$0 + 1])
                }) ?? image
        }
        if state.warp.count == 32 {
            image = warp(image, offsets: stride(from: 0, to: 32, by: 2).map {
                CGPoint(x: state.warp[$0], y: state.warp[$0 + 1])
            })
        }
        if state.threshold != nil || state.chromaHex != nil
            || !state.paletteHexes.isEmpty || state.grayscale {
            image = pixelMap(image, state: state)
        }
        image = applyMask(image, state: state, maskImage: maskImage)
        if state.opacity < 0.999 {
            image = withOpacity(image, opacity: state.opacity)
        }
        return image
    }

    private static func perspective(_ image: UIImage,
                                    quad: [CGPoint]) -> UIImage? {
        guard quadIsValid(quad), let cg = image.cgImage else { return nil }
        let size = CGSize(width: cg.width, height: cg.height)
        func point(_ normalised: CGPoint) -> CIVector {
            // CIImage coordinates are bottom-left origin.
            CIVector(x: normalised.x * size.width,
                     y: (1 - normalised.y) * size.height)
        }
        let filter = CIFilter(name: "CIPerspectiveTransform")
        filter?.setValue(CIImage(cgImage: cg), forKey: kCIInputImageKey)
        filter?.setValue(point(quad[0]), forKey: "inputTopLeft")
        filter?.setValue(point(quad[1]), forKey: "inputTopRight")
        filter?.setValue(point(quad[2]), forKey: "inputBottomRight")
        filter?.setValue(point(quad[3]), forKey: "inputBottomLeft")
        guard let output = filter?.outputImage else { return nil }
        let context = CIContext()
        // Crop to the quad's bounding box so the straightened
        // document fills the frame (拉直预览 = this same render).
        let extent = output.extent.intersection(
            CGRect(origin: .zero, size: size))
        guard !extent.isEmpty,
              let rendered = context.createCGImage(output, from: extent)
        else { return nil }
        return UIImage(cgImage: rendered, scale: image.scale,
                       orientation: .up)
    }

    /// Free warp as horizontal strip displacement from the 4×4 grid.
    private static func warp(_ image: UIImage,
                             offsets: [CGPoint]) -> UIImage {
        let size = image.size
        let format = UIGraphicsImageRendererFormat(
            scale: image.scale, opaque: false)
        return UIGraphicsImageRenderer(size: size, format: format)
            .image { _ in
                let strips = 48
                let stripHeight = size.height / CGFloat(strips)
                for strip in 0..<strips {
                    let v = CGFloat(strip) / CGFloat(strips - 1)
                    // Bilinear sample of the grid's dx at (0.5, v)
                    // and dy across the strip: a smooth bend.
                    let row = min(3, max(0, Int(v * 3)))
                    let dx = offsets[row * 4 + 1].x * size.width
                    let dy = offsets[row * 4 + 1].y * size.height
                    let source = CGRect(x: 0, y: CGFloat(strip) * stripHeight,
                                        width: size.width, height: stripHeight)
                    guard let cg = image.cgImage?.cropping(to: CGRect(
                        x: 0, y: source.minY * image.scale,
                        width: size.width * image.scale,
                        height: stripHeight * image.scale)) else { continue }
                    UIImage(cgImage: cg, scale: image.scale, orientation: .up)
                        .draw(in: source.offsetBy(dx: dx, dy: dy))
                }
            }
    }

    private static func pixelMap(_ image: UIImage,
                                 state: OwlImageEditState) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let width = cg.width, height = cg.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let chroma = state.chromaHex.flatMap(rgb)
        let palette = state.paletteHexes.compactMap(rgb)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            var r = Double(pixels[i]), g = Double(pixels[i + 1]),
                b = Double(pixels[i + 2])
            let a = Double(pixels[i + 3])
            guard a > 0 else { continue }
            if a < 255 { // un-premultiply for colour maths
                r = min(255, r * 255 / a)
                g = min(255, g * 255 / a)
                b = min(255, b * 255 / a)
            }
            if let threshold = state.threshold {
                let luma = (0.299 * r + 0.587 * g + 0.114 * b) / 255
                if luma > threshold {
                    pixels[i + 3] = 0
                    continue
                }
            }
            if let chroma {
                let distance = ((r - chroma.0) * (r - chroma.0)
                    + (g - chroma.1) * (g - chroma.1)
                    + (b - chroma.2) * (b - chroma.2)).squareRoot() / 441
                if distance < state.chromaTolerance {
                    pixels[i + 3] = 0
                    continue
                }
            }
            if state.grayscale {
                let luma = 0.299 * r + 0.587 * g + 0.114 * b
                r = luma; g = luma; b = luma
            }
            if !palette.isEmpty {
                let nearest = palette.min {
                    (r - $0.0) * (r - $0.0) + (g - $0.1) * (g - $0.1)
                        + (b - $0.2) * (b - $0.2)
                        < (r - $1.0) * (r - $1.0) + (g - $1.1) * (g - $1.1)
                        + (b - $1.2) * (b - $1.2)
                }
                if let nearest { r = nearest.0; g = nearest.1; b = nearest.2 }
            }
            // Premultiply back.
            let alpha = a / 255
            pixels[i] = UInt8(min(255, r * alpha))
            pixels[i + 1] = UInt8(min(255, g * alpha))
            pixels[i + 2] = UInt8(min(255, b * alpha))
        }
        guard let output = context.makeImage() else { return image }
        return UIImage(cgImage: output, scale: image.scale, orientation: .up)
    }

    private static func rgb(_ hex: String) -> (Double, Double, Double)? {
        var value: UInt64 = 0
        let clean = hex.trimmingCharacters(
            in: CharacterSet(charactersIn: "# "))
        guard clean.count == 6,
              Scanner(string: clean).scanHexInt64(&value) else { return nil }
        return (Double((value >> 16) & 0xFF), Double((value >> 8) & 0xFF),
                Double(value & 0xFF))
    }

    private static func applyMask(_ image: UIImage,
                                  state: OwlImageEditState,
                                  maskImage: UIImage?) -> UIImage {
        guard state.maskShape != .none || maskImage != nil else { return image }
        let size = image.size
        let format = UIGraphicsImageRendererFormat(
            scale: image.scale, opaque: false)
        return UIGraphicsImageRenderer(size: size, format: format)
            .image { context in
                let inset = CGFloat(state.maskInset)
                let frame = CGRect(
                    x: size.width * inset, y: size.height * inset,
                    width: size.width * (1 - inset * 2),
                    height: size.height * (1 - inset * 2))
                let path: UIBezierPath
                if let maskImage {
                    // Transparent-image mask: its alpha is the shape.
                    if state.maskInvert {
                        context.cgContext.setBlendMode(.normal)
                        image.draw(in: CGRect(origin: .zero, size: size))
                        context.cgContext.setBlendMode(.destinationOut)
                        maskImage.draw(in: frame)
                        return
                    }
                    maskImage.draw(in: frame)
                    context.cgContext.setBlendMode(.sourceIn)
                    image.draw(in: CGRect(origin: .zero, size: size))
                    return
                }
                switch state.maskShape {
                case .ellipse:
                    path = UIBezierPath(ovalIn: frame)
                case .roundedRectangle:
                    path = UIBezierPath(
                        roundedRect: frame,
                        cornerRadius: min(frame.width, frame.height) * 0.18)
                case .freeform where state.maskOutline.count >= 6:
                    path = UIBezierPath()
                    for index in stride(from: 0,
                                        to: state.maskOutline.count - 1,
                                        by: 2) {
                        let point = CGPoint(
                            x: state.maskOutline[index] * size.width,
                            y: state.maskOutline[index + 1] * size.height)
                        if index == 0 { path.move(to: point) }
                        else { path.addLine(to: point) }
                    }
                    path.close()
                default:
                    path = UIBezierPath(rect: frame)
                }
                if state.maskInvert {
                    let outer = UIBezierPath(
                        rect: CGRect(origin: .zero, size: size))
                    outer.append(path.reversing())
                    outer.usesEvenOddFillRule = true
                    outer.addClip()
                } else {
                    path.addClip()
                }
                image.draw(in: CGRect(origin: .zero, size: size))
            }
    }

    private static func withOpacity(_ image: UIImage,
                                    opacity: Double) -> UIImage {
        let format = UIGraphicsImageRendererFormat(
            scale: image.scale, opaque: false)
        return UIGraphicsImageRenderer(size: image.size, format: format)
            .image { _ in
                image.draw(in: CGRect(origin: .zero, size: image.size),
                           blendMode: .normal,
                           alpha: CGFloat(min(max(opacity, 0), 1)))
            }
    }

    // MARK: Apply / restore / compress (copy-on-write)

    @MainActor
    static func apply(state: OwlImageEditState, itemID: UUID,
                      pageID: UUID, document: NotebookDocument) async throws {
        guard let page = document.pages.first(where: { $0.id == pageID }),
              let item = page.items.first(where: { $0.id == itemID }),
              let originalFile = originalFile(of: item) else {
            throw OwlMediaInsert.Failure.unreadable
        }
        let assets = document.package.assetsDirectory
        guard let original = UIImage(contentsOfFile:
                assets.appending(path: originalFile).path) else {
            throw OwlMediaInsert.Failure.unreadable
        }
        let maskImage = state.maskFile.flatMap {
            UIImage(contentsOfFile: assets.appending(path: $0).path)
        }
        let rendered = render(original: original, state: state,
                              maskImage: maskImage)
        let stored = try await Task.detached(priority: .userInitiated) {
            try PhotoImport.picture(rendered, longSide: 2400)
        }.value
        let file = try await document.package.writeAsset(
            stored.data, ext: stored.ext)
        let stateValue = try JSONValue.parse(JSONEncoder().encode(state))
        document.updateItems(onPage: pageID, actionName: "编辑图片") { items in
            if let index = items.firstIndex(where: { $0.id == itemID }) {
                items[index].content = .image(file: file)
                items[index].raw["owlImgOriginal"] = .string(originalFile)
                items[index].raw["owlImgEdit"] = stateValue
            }
        }
    }

    /// 还原回原始资源: the original file goes back, parameters clear.
    @MainActor
    static func restore(itemID: UUID, pageID: UUID,
                        document: NotebookDocument) {
        document.updateItems(onPage: pageID, actionName: "还原图片") { items in
            if let index = items.firstIndex(where: { $0.id == itemID }),
               let original = items[index].raw["owlImgOriginal"]?.stringValue {
                items[index].content = .image(file: original)
                items[index].raw["owlImgEdit"] = nil
                items[index].raw["owlImgOriginal"] = nil
            }
        }
    }

    struct CompressionEstimate {
        var currentPixels: CGSize
        var currentBytes: Int
        var targetLongEdge: Int
        var estimatedBytes: Int
    }

    /// 事前估算: current pixels/bytes, target long edge and a real
    /// trial-encode estimate before anything is written.
    @MainActor
    static func estimateCompression(item: PageItem,
                                    document: NotebookDocument,
                                    targetLongEdge: Int,
                                    quality: Double = 0.8) -> CompressionEstimate? {
        guard let file = originalFile(of: item) else { return nil }
        let url = document.package.assetURL(file)
        guard let image = UIImage(contentsOfFile: url.path),
              let cg = image.cgImage else { return nil }
        let currentBytes = (try? FileManager.default.attributesOfItem(
            atPath: url.path)[.size] as? Int) ?? 0
        let longSide = max(cg.width, cg.height)
        let scale = min(1, Double(targetLongEdge) / Double(max(longSide, 1)))
        let target = CGSize(width: Double(cg.width) * scale,
                            height: Double(cg.height) * scale)
        let format = UIGraphicsImageRendererFormat(scale: 1, opaque: false)
        let resized = UIGraphicsImageRenderer(size: target, format: format)
            .image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        let trial = resized.jpegData(compressionQuality: quality)
            ?? resized.pngData()
        return CompressionEstimate(
            currentPixels: CGSize(width: cg.width, height: cg.height),
            currentBytes: currentBytes,
            targetLongEdge: targetLongEdge,
            estimatedBytes: trial?.count ?? 0)
    }

    /// Compress this placement only (write-time copy). Keeping the
    /// original keeps 还原 possible; dropping it clears the pointer
    /// but never rewrites a shared file in place.
    @MainActor
    static func compress(itemID: UUID, pageID: UUID,
                         document: NotebookDocument,
                         targetLongEdge: Int, quality: Double = 0.8,
                         keepOriginal: Bool) async throws {
        guard let page = document.pages.first(where: { $0.id == pageID }),
              let item = page.items.first(where: { $0.id == itemID }),
              let originalFile = originalFile(of: item),
              let image = UIImage(contentsOfFile:
                    document.package.assetURL(originalFile).path)
        else { throw OwlMediaInsert.Failure.unreadable }
        let rendered = render(original: image, state: state(of: item))
        let stored = try await Task.detached(priority: .userInitiated) {
            try PhotoImport.picture(rendered,
                                    longSide: CGFloat(targetLongEdge))
        }.value
        let file = try await document.package.writeAsset(
            stored.data, ext: stored.ext)
        document.updateItems(onPage: pageID, actionName: "压缩图片") { items in
            if let index = items.firstIndex(where: { $0.id == itemID }) {
                items[index].content = .image(file: file)
                items[index].raw["owlImgOriginal"] =
                    keepOriginal ? .string(originalFile) : nil
                if !keepOriginal { items[index].raw["owlImgEdit"] = nil }
            }
        }
        _ = quality
    }
}

/// The F03 panel. E组接线点: OwlEditMenu presents this for the
/// selected image item (session + item + page), nothing else.
struct OwlImageMaskPanel: View {
    let session: EditorSession
    let item: PageItem
    let pageID: UUID
    var close: () -> Void

    @State private var state: OwlImageEditState
    @State private var showBefore = false
    @State private var quad: [CGPoint] = [
        CGPoint(x: 0.08, y: 0.08), CGPoint(x: 0.92, y: 0.08),
        CGPoint(x: 0.92, y: 0.92), CGPoint(x: 0.08, y: 0.92),
    ]
    @State private var usePerspective = false
    @State private var targetLongEdge = 1600.0
    @State private var keepOriginal = true
    @State private var message: String?

    init(session: EditorSession, item: PageItem, pageID: UUID,
         close: @escaping () -> Void) {
        self.session = session
        self.item = item
        self.pageID = pageID
        self.close = close
        _state = State(initialValue: OwlImageEdit.state(of: item))
    }

    private var document: NotebookDocument { session.document }
    private var original: UIImage? {
        OwlImageEdit.originalFile(of: item).flatMap {
            UIImage(contentsOfFile: document.package.assetURL($0).path)
        }
    }
    private var preview: UIImage? {
        guard let original else { return nil }
        if showBefore { return original }
        var draft = state
        draft.perspective = usePerspective
            ? quad.flatMap { [Double($0.x), Double($0.y)] } : []
        return OwlImageEdit.render(original: original, state: draft)
    }
    private var confirmDisabled: Bool {
        usePerspective && !OwlImageEdit.quadIsValid(quad)
    }

    var body: some View {
        PanelChrome(fill: .board, done: close) {
            Text("图片编辑（蒙版/校正）")
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let preview {
                        Image(uiImage: preview)
                            .resizable().scaledToFit()
                            .frame(maxHeight: 240)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    Picker("对照", selection: $showBefore) {
                        Text("编辑后").tag(false)
                        Text("原图").tag(true)
                    }
                    .pickerStyle(.segmented)

                    Text("蒙版").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    Picker("蒙版形状", selection: $state.maskShape) {
                        ForEach(OwlImageEditState.MaskShape.allCases,
                                id: \.self) { shape in
                            Text(shape.title).tag(shape)
                        }
                    }
                    if state.maskShape != .none {
                        Toggle("反选（保留蒙版外）", isOn: $state.maskInvert)
                        HStack {
                            Text("蒙版内缩")
                            Slider(value: $state.maskInset, in: 0...0.4)
                        }
                    }
                    Text("透明").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    HStack {
                        Text("不透明度 \(Int(state.opacity * 100))%")
                        Slider(value: $state.opacity, in: 0...1)
                    }
                    Toggle("黑白", isOn: $state.grayscale)
                    Toggle("颜色阈值（亮部变透明）", isOn: Binding(
                        get: { state.threshold != nil },
                        set: { state.threshold = $0 ? 0.92 : nil }))
                    if state.threshold != nil {
                        Slider(value: Binding(
                            get: { state.threshold ?? 0.92 },
                            set: { state.threshold = $0 }), in: 0.3...1)
                    }
                    Text("透视").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    Toggle("透视校正（拖四角）", isOn: $usePerspective)
                    if usePerspective {
                        quadEditor
                        if confirmDisabled {
                            Text("四角交叉或面积太小，确认已置灰。把角点拖回纸张四角。")
                                .font(.caption).foregroundStyle(.red)
                        }
                    }
                    Divider()
                    compressionSection
                    if let message {
                        Text(message).font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("还原原图", role: .destructive) {
                            OwlImageEdit.restore(
                                itemID: item.id, pageID: pageID,
                                document: document)
                            close()
                        }
                        Spacer()
                        Button("取消", role: .cancel, action: close).frame(minHeight: 44)
                        Button("确认") { apply() }.frame(minHeight: 44)
                            .fontWeight(.semibold)
                            .disabled(confirmDisabled)
                    }
                }
                .padding(14)
            }
            .frame(maxHeight: 560)
        }
        .frame(width: 360)
    }

    private var quadEditor: some View {
        GeometryReader { proxy in
            ZStack {
                if let original {
                    Image(uiImage: original)
                        .resizable().scaledToFit()
                }
                Path { path in
                    for (index, point) in quad.enumerated() {
                        let view = CGPoint(x: point.x * proxy.size.width,
                                           y: point.y * proxy.size.height)
                        if index == 0 { path.move(to: view) }
                        else { path.addLine(to: view) }
                    }
                    path.closeSubpath()
                }
                .stroke(confirmDisabled ? Color.red : Color.mustard,
                        lineWidth: 2)
                ForEach(0..<4, id: \.self) { index in
                    Circle().fill(Color.mustard)
                        .frame(width: 44, height: 44).contentShape(Circle())
                        .position(x: quad[index].x * proxy.size.width,
                                  y: quad[index].y * proxy.size.height)
                        .gesture(DragGesture().onChanged { value in
                            quad[index] = CGPoint(
                                x: min(max(value.location.x
                                           / proxy.size.width, 0), 1),
                                y: min(max(value.location.y
                                           / proxy.size.height, 0), 1))
                        })
                }
            }
        }
        .frame(height: 220)
    }

    private var compressionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("压缩（只改这一张，写时复制）").font(.subheadline.weight(.semibold))
            HStack {
                Text("目标长边 \(Int(targetLongEdge))px")
                Slider(value: $targetLongEdge, in: 480...3000, step: 80)
            }
            if let estimate = OwlImageEdit.estimateCompression(
                item: item, document: document,
                targetLongEdge: Int(targetLongEdge)) {
                Text("现在 \(Int(estimate.currentPixels.width))×\(Int(estimate.currentPixels.height)) · \(estimate.currentBytes / 1024)KB → 估计 \(estimate.estimatedBytes / 1024)KB")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Toggle("保留原件（可还原）", isOn: $keepOriginal)
            Button("压缩这一张") {
                Task {
                    do {
                        try await OwlImageEdit.compress(
                            itemID: item.id, pageID: pageID,
                            document: document,
                            targetLongEdge: Int(targetLongEdge),
                            keepOriginal: keepOriginal)
                        close()
                    } catch {
                        message = error.localizedDescription
                    }
                }
            }
        }
    }

    private func apply() {
        var draft = state
        draft.perspective = usePerspective
            ? quad.flatMap { [Double($0.x), Double($0.y)] } : []
        Task {
            do {
                try await OwlImageEdit.apply(
                    state: draft, itemID: item.id, pageID: pageID,
                    document: document)
                close()
            } catch {
                message = error.localizedDescription
            }
        }
    }
}
