import SwiftUI
import PencilKit
import CoreImage
import Vision
import PhotosUI
import PDFKit

// MARK: - Image editing panel
/// Edit image (ZoomNotes Image Editing), anchored in Build19 style: crop is the
/// canvas's own, the rest bake into a fresh picture file so they show everywhere.
struct OwlImageEditPanel: View {
    @Environment(\.panelClose) private var panelClose
    @ObservedObject var session: EditorSession
    var close: () -> Void
    var openScanCorrect: () -> Void

    @State private var opacity = 1.0
    @State private var borderWidth = 0.0
    @State private var cornerRadius = 0.0
    @State private var hue = 0.0
    @State private var widthText = ""
    @State private var heightText = ""
    @State private var lockAspect = true
    @State private var lastSizeAxis: OwlSelectionGeometry.Axis = .width
    @State private var replacing: PhotosPickerItem?
    @State private var loaded = false
    @State private var cropX = "0"
    @State private var cropY = "0"
    @State private var cropW = "100"
    @State private var cropH = "100"
    @State private var cropNotice: String?

    var body: some View {
        PanelChrome(fill: Color.board, done: close) {
            Text("编辑图片")
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x4) {
                    if let item = session.selectedItem, item.assetFile != nil {
                        preview(item)
                        actions
                        cropFields(item)
                        sliders
                        sizeFields(item)
                    } else {
                        Text("先选中一张图片。")
                            .font(.subheadline).foregroundStyle(Color.textSecondary)
                    }
                }
                .padding(Space.x4)
            }
            .frame(width: 380)
            .frame(maxHeight: 620)
        }
        .onAppear(perform: load)
        .legacyOnChange(of: replacing) { _, picked in
            guard let picked else { return }
            Task {
                if let data = try? await picked.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    session.owlBakeSelectedImage(actionName: String(localized: "替换图片")) { _ in image }
                }
                replacing = nil
                close()
            }
        }
        .accessibilityIdentifier("editor.imageEdit.panel")
    }

    private func load() {
        guard !loaded, let item = session.selectedItem else { return }
        loaded = true
        opacity = item.owlOpacity
        let crop = item.crop ?? PageItem.wholePicture
        cropX = String(Int((crop.minX * 100).rounded()))
        cropY = String(Int((crop.minY * 100).rounded()))
        cropW = String(Int((crop.width * 100).rounded()))
        cropH = String(Int((crop.height * 100).rounded()))
        widthText = String(Int(item.size.width.rounded()))
        heightText = String(Int(item.size.height.rounded()))
    }

    private func preview(_ item: PageItem) -> some View {
        Group {
            if let file = item.assetFile,
               let image = UIImage(contentsOfFile: session.document.package.assetURL(file).path(percentEncoded: false)) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 180)
                    .frame(maxWidth: .infinity)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            }
        }
    }

    private var actions: some View {
        VStack(spacing: Space.x2) {
            HStack(spacing: Space.x2) {
                actionButton("裁剪", "crop") {
                    let selected = session.owlSingleTarget
                    let crop = {
                        guard !session.document.isSetAside, session.owlSingleTarget == selected else { return }
                        session.canvas?.beginCrop()
                    }
                    if let panelClose { panelClose(then: crop) } else { close(); crop() }
                }
                actionButton("扫描校正", "doc.viewfinder") { openScanCorrect() }
                actionButton("黑白", "circle.lefthalf.filled") {
                    session.owlBakeSelectedImage(actionName: String(localized: "黑白")) { image in
                        Self.filtered(image, name: "CIPhotoEffectMono")
                    }
                }
            }
            HStack(spacing: Space.x2) {
                actionButton("旋转 90°", "rotate.right") { session.owlRotateTargets(degrees: 90) }
                actionButton("水平翻转", "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                    session.owlFlipTargets(horizontal: true)
                }
                actionButton("垂直翻转", "arrow.up.and.down.righttriangle.up.righttriangle.down") {
                    session.owlFlipTargets(horizontal: false)
                }
            }
            HStack(spacing: Space.x2) {
                PhotosPicker(selection: $replacing, matching: .images) {
                    Label("替换图片", systemImage: "photo.badge.arrow.down")
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(Color.ink)
                        .background(Color.paper, in: RoundedRectangle.plate)
                        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                }
                actionButton("白底变透明", "wand.and.stars") {
                    session.owlBakeSelectedImage(actionName: String(localized: "透明度填充")) { image in
                        Self.whiteToTransparent(image)
                    }
                }
                actionButton("投影", "shadow") {
                    session.owlShadowImage(extrusion: false)
                    close()
                }
            }
        }
    }

    private func actionButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Space.x1) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .foregroundStyle(Color.ink)
            .background(Color.paper, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 数值裁切 + 保存切片并继续 (F02): percent of the picture, applied
    /// without leaving the panel; a slice lands beside the original and
    /// the panel stays open for the next one.
    private func cropFields(_ item: PageItem) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("数值裁切（占图片 %）").font(.subheadline.weight(.semibold))
            HStack(spacing: Space.x2) {
                cropField("左", $cropX)
                cropField("上", $cropY)
                cropField("宽", $cropW)
                cropField("高", $cropH)
            }
            HStack(spacing: Space.x2) {
                Button("应用裁切") {
                    session.owlApplyCrop(parsedCrop())
                    cropNotice = String(localized: "裁切已应用")
                }
                .buttonStyle(.owlLuna(.secondary))
                Button("保存切片并继续") {
                    session.owlSaveCropSlice(crop: parsedCrop())
                    cropNotice = session.owlEditNotice
                }
                .buttonStyle(.owlLuna(.primary))
                Button("恢复全图") {
                    cropX = "0"; cropY = "0"; cropW = "100"; cropH = "100"
                    session.owlApplyCrop(nil)
                    cropNotice = String(localized: "已恢复全图")
                }
                .buttonStyle(.owlLuna(.secondary))
            }
            if let cropNotice {
                Text(cropNotice).font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }
    }

    private func cropField(_ label: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Color.textSecondary)
            TextField(label, text: text)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func parsedCrop() -> CGRect? {
        func value(_ text: String, fallback: Double) -> CGFloat {
            CGFloat(Double(text) ?? fallback) / 100
        }
        let rect = CGRect(x: value(cropX, fallback: 0), y: value(cropY, fallback: 0),
                          width: value(cropW, fallback: 100), height: value(cropH, fallback: 100))
            .intersection(PageItem.wholePicture)
        guard !rect.isNull, rect.width > 0.01, rect.height > 0.01 else { return nil }
        return PageItem.isWhole(rect) ? nil : rect
    }

    private var sliders: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            sliderRow("不透明度", value: $opacity, range: 0.05...1,
                      text: opacity.formatted(.percent.precision(.fractionLength(0)))) {
                session.owlSetOpacity(opacity)
            }
            sliderRow("边框", value: $borderWidth, range: 0...24,
                      text: "\(Int(borderWidth)) pt") {
                let width = borderWidth
                session.owlBakeSelectedImage(actionName: String(localized: "图片边框")) { image in
                    Self.bordered(image, width: CGFloat(width))
                }
            }
            sliderRow("圆角", value: $cornerRadius, range: 0...80,
                      text: "\(Int(cornerRadius)) pt") {
                let radius = cornerRadius
                session.owlBakeSelectedImage(actionName: String(localized: "图片圆角")) { image in
                    Self.rounded(image, radius: CGFloat(radius))
                }
            }
            sliderRow("色相", value: $hue, range: -180...180,
                      text: "\(Int(hue))°") {
                let angle = hue
                session.owlBakeSelectedImage(actionName: String(localized: "色相")) { image in
                    guard let ci = CIImage(image: image) else { return nil }
                    let filter = CIFilter(name: "CIHueAdjust", parameters: [
                        kCIInputImageKey: ci, kCIInputAngleKey: angle * .pi / 180,
                    ])
                    guard let output = filter?.outputImage,
                          let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
                    return UIImage(cgImage: cg)
                }
            }
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                           text: String, apply: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            HStack {
                Text(title).foregroundStyle(Color.ink)
                Spacer()
                Text(text).monospacedDigit().foregroundStyle(Color.textSecondary)
                Button("应用", action: apply)
                    .buttonStyle(.owlLuna(.secondary, compact: true))
            }
            .font(.subheadline)
            Slider(value: value, in: range)
        }
        .padding(Space.x3)
        .background(Color.paper, in: RoundedRectangle.plate)
        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
    }

    private func sizeFields(_ item: PageItem) -> some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            HStack(spacing: Space.x2) {
                TextField("宽 pt", text: Binding(get: { widthText }, set: { widthText = $0; lastSizeAxis = .width }))
                    .keyboardType(.decimalPad)
                    .padding(.horizontal, Space.x3).frame(minHeight: 42)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                Text("×").foregroundStyle(Color.textSecondary)
                TextField("高 pt", text: Binding(get: { heightText }, set: { heightText = $0; lastSizeAxis = .height }))
                    .keyboardType(.decimalPad)
                    .padding(.horizontal, Space.x3).frame(minHeight: 42)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
            }
            Toggle("等比", isOn: $lockAspect).foregroundStyle(Color.ink).font(.subheadline)
            Button("应用尺寸") {
                session.owlResizeTargets(width: OwlPenNumber.value(widthText, range: 0.001...100_000).map { CGFloat($0) },
                                         height: OwlPenNumber.value(heightText, range: 0.001...100_000).map { CGFloat($0) },
                                         lockAspect: lockAspect, last: lastSizeAxis)
                close()
            }
            .buttonStyle(.owlLuna(.primary, compact: true))
            .frame(maxWidth: .infinity)
            Text("当前 \(Int(item.size.width)) × \(Int(item.size.height)) pt，旋转 \(Int((item.rotation * 180 / .pi).rounded()))°")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }
    }

    static func filtered(_ image: UIImage, name: String) -> UIImage? {
        guard let ci = CIImage(image: image),
              let filter = CIFilter(name: name, parameters: [kCIInputImageKey: ci]),
              let output = filter.outputImage,
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func bordered(_ image: UIImage, width: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat(scale: image.scale, opaque: false)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            image.draw(at: .zero)
            let ctx = context.cgContext
            ctx.setStrokeColor(UIColor(red: 0.11, green: 0.13, blue: 0.19, alpha: 1).cgColor)
            ctx.setLineWidth(width)
            ctx.stroke(CGRect(origin: .zero, size: image.size).insetBy(dx: width / 2, dy: width / 2))
        }
    }

    static func rounded(_ image: UIImage, radius: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat(scale: image.scale, opaque: false)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            let rect = CGRect(origin: .zero, size: image.size)
            UIBezierPath(roundedRect: rect, cornerRadius: radius).addClip()
            image.draw(at: .zero)
            _ = context
        }
    }

    /// Transparency fill: near-white becomes clear (tolerance fixed, ZoomNotes-style).
    static func whiteToTransparent(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width, height = cg.height
        let colourSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: colourSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        for index in 0..<(width * height) {
            let offset = index * 4
            let r = Int(bytes[offset]), g = Int(bytes[offset + 1]), b = Int(bytes[offset + 2])
            if r > 235, g > 235, b > 235 {
                bytes[offset + 3] = 0
            }
        }
        guard let out = ctx.makeImage() else { return nil }
        return UIImage(cgImage: out, scale: image.scale, orientation: image.imageOrientation)
    }
}

// MARK: - Scan correction (four-corner perspective)

struct OwlScanCorrectPanel: View {
    @ObservedObject var session: EditorSession
    var close: () -> Void
    @State private var corners: [CGPoint] = [
        CGPoint(x: 0.06, y: 0.06), CGPoint(x: 0.94, y: 0.06),
        CGPoint(x: 0.94, y: 0.94), CGPoint(x: 0.06, y: 0.94),
    ]

    var body: some View {
        PanelChrome(fill: Color.board, done: close) {
            Text("扫描校正")
        } content: {
            VStack(alignment: .leading, spacing: Space.x3) {
                Text("把四个标记拖到扫描件的四角，校正会拉直透视变形。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
                if let item = session.selectedItem, let file = item.assetFile,
                   let image = UIImage(contentsOfFile: session.document.package.assetURL(file).path(percentEncoded: false)) {
                    GeometryReader { geo in
                        ZStack {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(width: geo.size.width, height: geo.size.height)
                            Path { path in
                                let points = corners.map {
                                    CGPoint(x: $0.x * geo.size.width, y: $0.y * geo.size.height)
                                }
                                path.move(to: points[0])
                                for point in points.dropFirst() { path.addLine(to: point) }
                                path.closeSubpath()
                            }
                            .stroke(Color.accentColor, lineWidth: 2)
                            ForEach(corners.indices, id: \.self) { index in
                                Circle()
                                    .fill(Color.paper)
                                    .overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 2) }
                                    .frame(width: 28, height: 28)
                                    .position(x: corners[index].x * geo.size.width,
                                              y: corners[index].y * geo.size.height)
                                    .gesture(DragGesture().onChanged { value in
                                        corners[index] = CGPoint(
                                            x: min(max(value.location.x / max(geo.size.width, 1), 0), 1),
                                            y: min(max(value.location.y / max(geo.size.height, 1), 0), 1))
                                    })
                                    .accessibilityLabel(Text("校正角 \(index + 1)"))
                            }
                        }
                    }
                    .frame(height: 340)
                    .background(Color.paper, in: RoundedRectangle.plate)
                    .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
                    HStack(spacing: Space.x2) {
                        Button("重置四角") {
                            corners = [CGPoint(x: 0.06, y: 0.06), CGPoint(x: 0.94, y: 0.06),
                                       CGPoint(x: 0.94, y: 0.94), CGPoint(x: 0.06, y: 0.94)]
                        }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                        Button("应用校正") {
                            session.owlPerspectiveCorrect(corners: corners)
                            close()
                        }
                        .buttonStyle(.owlLuna(.primary, compact: true))
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    Text("先选中一张图片。")
                        .font(.subheadline).foregroundStyle(Color.textSecondary)
                }
            }
            .padding(Space.x4)
            .frame(width: 400)
        }
        .accessibilityIdentifier("editor.scanCorrect.panel")
    }
}
