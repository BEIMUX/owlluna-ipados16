import UIKit

/// The eyedropper as the spec has it (C03 拾色）: one-shot mode, drag a
/// crosshair over the page with a magnified preview and the colour's
/// numbers, release to apply, cancel to keep the old colour. The page is
/// snapshotted once when the mode starts (after the panel has closed),
/// so the loupe, crosshair and popovers never enter the sample, and the
/// sampled pixel is the rendered page pixel — the same colour the
/// screenshot/PDF shows, channel-exact for an opaque area.
@MainActor
enum OwlEyedropper {
    /// Arms the drag eyedropper over the key window. `apply` is called
    /// once, on release, with the sampled tint; cancelling (the ✕, or
    /// dragging into the cancel corner and releasing) never calls it, so
    /// the old colour stands. Returns false when there is no window to
    /// cover, so the caller can fall back to tap sampling.
    @discardableResult
    static func arm(apply: @escaping (UInt32) -> Void) -> Bool {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) else { return false }
        // Let the panel that armed this finish closing, so it is not in
        // the snapshot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            let overlay = OwlEyedropperOverlay(window: window, apply: apply)
            window.addSubview(overlay)
            overlay.begin()
        }
        return true
    }

    /// The colour at a point of a snapshot image, or nil off the image.
    /// Pure, so the ≤1-per-channel acceptance is checkable: an opaque
    /// #336699 area samples as exactly 51, 102, 153.
    nonisolated static func sample(_ image: CGImage, at point: CGPoint, scale: CGFloat) -> UInt32? {
        let x = Int(point.x * scale), y = Int(point.y * scale)
        guard x >= 0, y >= 0, x < image.width, y < image.height,
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                      bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y),
                                       width: image.width, height: image.height))
        guard let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: 4)
        return UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | 0xFF
    }

    /// Dominant and vivid accent colours of an image (#23 从图片提取主色):
    /// samples a 96x96 grid into 16-step buckets, keeps dominant coverage
    /// colours first and then fills remaining slots with vivid accent colours
    /// so small bright highlights are not dropped.
    nonisolated static func dominantColours(of image: UIImage, count: Int = 12) -> [UInt32] {
        guard let cg = image.cgImage, count > 0 else { return [] }
        let side = 96
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return [] }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        let bytes = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        var buckets: [UInt32: (total: Int, r: Int, g: Int, b: Int)] = [:]
        var pale = 0
        for index in 0..<(side * side) {
            let a = Int(bytes[index * 4 + 3])
            guard a > 180 else { continue }
            // Unpremultiply so semi-opaque edge pixels keep their true hue.
            let r = min(255, Int(bytes[index * 4]) * 255 / max(a, 1))
            let g = min(255, Int(bytes[index * 4 + 1]) * 255 / max(a, 1))
            let b = min(255, Int(bytes[index * 4 + 2]) * 255 / max(a, 1))
            if r > 248, g > 248, b > 248 { pale += 1; continue }
            // 16-step buckets preserve distinct hues and pastel tones.
            let key = UInt32(r >> 4) << 16 | UInt32(g >> 4) << 8 | UInt32(b >> 4)
            var bucket = buckets[key] ?? (0, 0, 0, 0)
            bucket.total += 1; bucket.r += r; bucket.g += g; bucket.b += b
            buckets[key] = bucket
        }
        if buckets.isEmpty, pale > 0 { return [0xFFFF_FFFF] }
        let candidates: [(tint: UInt32, total: Int, chroma: Int)] = buckets.values.map { bucket in
            let r = bucket.r / bucket.total
            let g = bucket.g / bucket.total
            let b = bucket.b / bucket.total
            let chroma = max(r, max(g, b)) - min(r, min(g, b))
            let tint = UInt32(r) << 24 | UInt32(g) << 16 | UInt32(b) << 8 | 0xFF
            return (tint, bucket.total, chroma)
        }
        func isDistinct(_ tint: UInt32, from existing: [UInt32], thresholdSq: Int) -> Bool {
            existing.allSatisfy { other in
                let dr = Int(tint >> 24 & 0xFF) - Int(other >> 24 & 0xFF)
                let dg = Int(tint >> 16 & 0xFF) - Int(other >> 16 & 0xFF)
                let db = Int(tint >> 8 & 0xFF) - Int(other >> 8 & 0xFF)
                return dr * dr + dg * dg + db * db > thresholdSq
            }
        }
        var result: [UInt32] = []
        let dominantQuota = max(1, count * 2 / 3)
        // Pass 1: top dominant colours by area coverage.
        for item in candidates.sorted(by: { $0.total > $1.total }) {
            if isDistinct(item.tint, from: result, thresholdSq: 30 * 30) {
                result.append(item.tint)
            }
            if result.count >= dominantQuota { break }
        }
        // Pass 2: vivid accents (weighted by saturation * log(area)) so small bright colours survive.
        if result.count < count {
            let accentRanked = candidates.sorted { lhs, rhs in
                let ls = Double(lhs.chroma) * log2(Double(lhs.total) + 2)
                let rs = Double(rhs.chroma) * log2(Double(rhs.total) + 2)
                return ls > rs
            }
            for item in accentRanked {
                guard item.total >= 2 else { continue }
                if isDistinct(item.tint, from: result, thresholdSq: 30 * 30) {
                    result.append(item.tint)
                }
                if result.count >= count { break }
            }
        }
        // Pass 3: fill any remaining slots with remaining distinct coverage buckets.
        if result.count < count {
            for item in candidates.sorted(by: { $0.total > $1.total }) {
                if isDistinct(item.tint, from: result, thresholdSq: 24 * 24) {
                    result.append(item.tint)
                }
                if result.count >= count { break }
            }
        }
        return result
    }
}

@MainActor
private final class OwlEyedropperOverlay: UIView {
    private let apply: (UInt32) -> Void
    private var snapshot: CGImage?
    private var snapshotScale: CGFloat = 1
    private var point: CGPoint?
    private var tint: UInt32?

    private let loupe = UIView()
    private let loupeImage = CALayer()
    private let readout = UILabel()
    private let hint = UILabel()
    private let cancelButton = UIButton(type: .system)

    init(window: UIWindow, apply: @escaping (UInt32) -> Void) {
        self.apply = apply
        super.init(frame: window.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .clear
        isAccessibilityElement = false

        loupe.frame = CGRect(x: 0, y: 0, width: 96, height: 96)
        loupe.layer.cornerRadius = 48
        loupe.layer.borderWidth = 2
        loupe.layer.borderColor = UIColor.white.cgColor
        loupe.layer.shadowColor = UIColor.black.cgColor
        loupe.layer.shadowOpacity = 0.3
        loupe.layer.shadowRadius = 6
        loupe.layer.shadowOffset = CGSize(width: 0, height: 2)
        loupe.clipsToBounds = true
        loupe.isHidden = true
        loupe.isUserInteractionEnabled = false
        loupeImage.magnificationFilter = .nearest
        loupe.layer.addSublayer(loupeImage)
        // Crosshair over the magnified centre.
        for vertical in [true, false] {
            let line = UIView(frame: vertical
                ? CGRect(x: 47.5, y: 30, width: 1, height: 36)
                : CGRect(x: 30, y: 47.5, width: 36, height: 1))
            line.backgroundColor = .white
            line.layer.shadowColor = UIColor.black.cgColor
            line.layer.shadowOpacity = 0.6
            line.layer.shadowRadius = 1
            loupe.addSubview(line)
        }
        addSubview(loupe)

        readout.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
        readout.textColor = .white
        readout.textAlignment = .center
        readout.backgroundColor = UIColor.black.withAlphaComponent(0.62)
        readout.layer.cornerRadius = 8
        readout.clipsToBounds = true
        readout.isHidden = true
        addSubview(readout)

        hint.text = "拖动取色，松手应用"
        hint.font = .preferredFont(forTextStyle: .subheadline)
        hint.textColor = .white
        hint.textAlignment = .center
        hint.backgroundColor = UIColor.black.withAlphaComponent(0.62)
        hint.layer.cornerRadius = 10
        hint.clipsToBounds = true
        addSubview(hint)

        var configuration = UIButton.Configuration.filled()
        configuration.title = "取消取色"
        configuration.cornerStyle = .capsule
        cancelButton.configuration = configuration
        cancelButton.addAction(UIAction { [weak self] _ in self?.finish(applying: false) }, for: .touchUpInside)
        addSubview(cancelButton)
        accessibilityIdentifier = "editor.eyedropper.overlay"
    }

    required init?(coder: NSCoder) { fatalError() }

    func begin() {
        guard let window else { return removeFromSuperview() }
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = true
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            // The overlay itself is clear and its furniture hidden yet.
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        snapshot = image.cgImage
        snapshotScale = image.scale
        layoutFurniture()
        LegacyAccessibility.Announcement("取色：拖动准星，松手应用，取消保持原色").post()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutFurniture()
    }

    private func layoutFurniture() {
        let top = safeAreaInsets.top + 12
        hint.frame = CGRect(x: bounds.midX - 110, y: top, width: 220, height: 36)
        cancelButton.frame = CGRect(x: bounds.midX - 60, y: top + 44, width: 120, height: 40)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        move(to: touch.location(in: self))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        move(to: touch.location(in: self))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Release applies (C03 松手应用）; a release over the cancel
        // button is the button's own touch and never reaches here.
        finish(applying: tint != nil)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(applying: false)
    }

    private func move(to location: CGPoint) {
        point = location
        guard let snapshot, let sampled = OwlEyedropper.sample(snapshot, at: location, scale: snapshotScale) else {
            tint = nil
            loupe.isHidden = true
            readout.isHidden = true
            return
        }
        tint = sampled
        // The loupe floats above the finger, flipping below near the top.
        let loupeY = location.y > 150 ? location.y - 96 : location.y + 96
        loupe.center = CGPoint(x: min(max(location.x, 56), bounds.width - 56), y: loupeY)
        loupe.isHidden = false
        loupe.layer.borderColor = ToolPreset.uiColor(sampled).cgColor
        // Magnify a 24 pt patch of the snapshot into the loupe.
        let patch: CGFloat = 24
        loupeImage.frame = loupe.bounds
        loupeImage.contents = snapshot
        loupeImage.contentsRect = CGRect(
            x: (location.x - patch / 2) / bounds.width,
            y: (location.y - patch / 2) / bounds.height,
            width: patch / bounds.width,
            height: patch / bounds.height)
        let r = sampled >> 24 & 0xFF, g = sampled >> 16 & 0xFF, b = sampled >> 8 & 0xFF
        readout.text = String(format: " #%02X%02X%02X  R%u G%u B%u ", r, g, b, r, g, b)
        readout.sizeToFit()
        readout.frame = CGRect(x: loupe.center.x - readout.frame.width / 2 - 6,
                               y: loupe.frame.maxY + 6,
                               width: readout.frame.width + 12, height: 28)
        readout.isHidden = false
        hint.isHidden = true
    }

    private func finish(applying: Bool) {
        let sampled = tint
        removeFromSuperview()
        if applying, let sampled {
            apply(sampled)
            LegacyAccessibility.Announcement("已取色 \(OwlPenPaletteSelection.hex(sampled))").post()
        } else {
            LegacyAccessibility.Announcement("已取消取色，颜色不变").post()
        }
    }
}
