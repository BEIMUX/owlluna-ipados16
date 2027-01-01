import UIKit
import EventKit

/// One picture, sticker, text box or link in the editor, under the canvas, or a strip of study tape over it.
/// Its frame follows the page's baked scale.
final class PageItemView: UIView {
    private(set) var item: PageItem
    private let assets: URL
    private var loadedFile: String?
    /// A picture is shown by its own layer and nothing is drawn behind it, so it has no bitmap the size of the item.
    private let picture = CALayer()
    /// Where a sticker, text box, link or tape is drawn. A picture has none.
    private var art: ItemArtView?
    /// The play badge over a placed local video's poster.
    private var badge: ItemArtView?
    private var onDark = false
    private var subPreview: OwlSubPreview?
    private var linkTitle = ""
    private var linkResolved = true
    private var isLifted = false
    var onActivate: ((UUID) -> Void)?
    /// D06 绕排： exclusion rects in the box's own points, kept current by
    /// the slot sync and by live drags; changing them redraws the text.
    var wrapExclusions: [CGRect] = [] {
        didSet { if wrapExclusions != oldValue { art?.setNeedsDisplay() } }
    }
    /// Ticks a line of a checklist, or takes its tick off, for VoiceOver. False when the page can't be changed now.
    var onTick: ((UUID, Int) -> Bool)?
    /// Moving, turning and layering the item while it is selected, for VoiceOver.
    var arrangeActions: [UIAccessibilityCustomAction] = [] {
        didSet { accessibilityCustomActions = ticks + arrangeActions }
    }
    private var ticks: [UIAccessibilityCustomAction] = []

    init(item: PageItem, assets: URL) {
        self.item = item
        self.assets = assets
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        picture.contentsGravity = .resize
        layer.addSublayer(picture)
        isAccessibilityElement = true
        reload()
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(_ newItem: PageItem, onDark: Bool = false, links: LinkTitles = LinkTitles(), lifted: Bool = false, notebook: UUID? = nil, layers: [OwlLayer]? = nil) {
        let title = newItem.link.map(links.title(for:)) ?? "", resolved = newItem.subpageID.map { links.resolves(PageLink(target: $0)) } ?? newItem.link.map(links.resolves) ?? true
        let nextPreview = links.previews[newItem.id]
        let changed = nextPreview != subPreview || newItem.content != item.content || onDark != self.onDark || title != linkTitle || resolved != linkResolved || lifted != isLifted
            || newItem.localVideoFile != item.localVideoFile || newItem.localVideoDuration != item.localVideoDuration
            || newItem.attachedLink != item.attachedLink || newItem.subpageTitle != item.subpageTitle
            || OwlTableStyle(item: newItem) != OwlTableStyle(item: item)
            || newItem.shape != item.shape || newItem.connector != item.connector
            || (newItem.connector != nil && (newItem.center != item.center || newItem.size != item.size))
        subPreview = nextPreview
        item = newItem
        let definition = layers.flatMap { OwlLayerLogic.resolve(tagged: newItem.raw["layer"]?.stringValue, in: $0) }
        isHidden = definition.map { !$0.visible } ?? OwlLayers.isHidden(newItem, notebook: notebook)
        alpha = CGFloat((definition?.opacity ?? OwlLayers.opacity(of: newItem, notebook: notebook)) * newItem.owlOpacity)
        let mirror = newItem.owlImageScale
        CATransaction.withoutActions {
            picture.setAffineTransform(CGAffineTransform(scaleX: mirror.width, y: mirror.height))
        }
        self.onDark = onDark
        linkTitle = title
        linkResolved = resolved
        isLifted = lifted
        // Tape takes the touches that land on it, so a tap lifts it and nothing is written on it.
        // A locked layer's tape can't be lifted either.
        isUserInteractionEnabled = newItem.isOverInk && !(definition?.locked ?? OwlLayers.isLocked(newItem, notebook: notebook))
        if changed { reload() }
    }

    func layout(scale: CGFloat) {
        placeTurned(bounds: CGRect(x: 0, y: 0, width: item.size.width * scale, height: item.size.height * scale),
                    center: CGPoint(x: item.center.x * scale, y: item.center.y * scale), transform: CGAffineTransform(rotationAngle: item.rotation))
        CATransaction.withoutActions {
            // A transformed CALayer's frame is derived from bounds and position.
            picture.bounds = CGRect(origin: .zero, size: bounds.size)
            picture.position = CGPoint(x: bounds.midX, y: bounds.midY)
            picture.contentsRect = item.crop ?? PageItem.wholePicture
        }
        art?.frame = bounds
        art?.fitScale()
        badge?.frame = bounds
        badge?.fitScale()
    }

    /// The picture as shown, the whole file, for cropping it without reading it again.
    var shownPicture: Any? { picture.contents }

    /// Width over height of the part of the file that shows, once it has loaded.
    var naturalAspect: CGFloat? {
        guard let contents = picture.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
        let image = contents as! CGImage, crop = item.crop ?? PageItem.wholePicture
        guard image.height > 0, crop.height > 0 else { return nil }
        return CGFloat(image.width) * crop.width / (CGFloat(image.height) * crop.height)
    }

    /// Pixels per point for drawn art: the screen's, until its bitmap would pass about a screenful of pixels.
    static func drawingScale(for size: CGSize, screen: CGFloat) -> CGFloat {
        let budget: CGFloat = 2400 * 2400, side: CGFloat = 8192
        return min(screen, (budget / max(size.width * size.height, 1)).squareRoot(), side / max(size.width, size.height, 1))
    }

    private var scheduleTask: Task<Void, Never>?
    private var scheduleLines: [String] = []

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshSchedule()
    }

    private func refreshSchedule() {
        guard item.shape?.schedule != nil || scheduleTask != nil else { return }
        scheduleTask?.cancel()
        scheduleTask = nil
        scheduleLines = []
        art?.setNeedsDisplay()
        let center = NotificationCenter.default
        let notifications: [Notification.Name] = [.EKEventStoreChanged, UIApplication.didBecomeActiveNotification,
                                                  UIApplication.significantTimeChangeNotification, .NSCalendarDayChanged]
        for name in notifications { center.removeObserver(self, name: name, object: nil) }
        guard let query = item.shape?.schedule, window != nil else { return }
        for name in notifications {
            center.addObserver(self, selector: #selector(scheduleChanged(_:)), name: name, object: nil)
        }
        scheduleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let lines = await OwlScheduleReader.lines(query)
            guard !Task.isCancelled, let self, self.item.shape?.schedule == query else { return }
            self.scheduleLines = lines
            self.art?.setNeedsDisplay()
        }
    }

    @objc nonisolated private func scheduleChanged(_ notification: Notification) {
        Task { @MainActor [weak self] in self?.refreshSchedule() }
    }

    private func reload() {
        refreshSchedule()
        accessibilityHint = String(localized: "Touch and hold to move or resize")
        accessibilityTraits = .image
        accessibilityValue = nil
        ticks = []
        defer { accessibilityCustomActions = ticks + arrangeActions }
        isAccessibilityElement = true
        if item.assetFile == nil {
            picture.contents = nil
            loadedFile = nil
            showArt()
        } else if item.attachedLink != nil {
            // A picture with a link attached still needs its badge drawn over it.
            showArt()
        } else {
            art?.removeFromSuperview()
            art = nil
        }
        switch item.content {
        case .sticker:
            accessibilityLabel = item.sticker.map { String(localized: "Sticker, \($0.displayName)") } ?? String(localized: "Sticker")
        case .image(let file):
            if item.isLocalVideo {
                accessibilityLabel = String(localized: "视频，\(item.localVideoTitle ?? "相册视频")")
                accessibilityHint = String(localized: "点按播放。长按可移动或缩放。")
                accessibilityTraits = .button
                showBadge()
            } else {
                badge?.removeFromSuperview()
                badge = nil
                accessibilityLabel = item.source == nil ? String(localized: "Picture") : String(localized: "Sticker")
            }
            guard file != loadedFile else { return }
            loadedFile = file
            let assets = assets
            Task { [weak self] in
                let image = await Task.detached(priority: .userInitiated) { PageItemRenderer.image(file, assets: assets).map(SharedImage.init) }.value
                guard let self, self.loadedFile == file else { return }
                self.picture.contents = image?.image
            }
        case .text(let box):
            accessibilityLabel = MathRun.spoken(box.string)
            accessibilityTraits = .staticText
            guard box.list == .check else { break }
            let lines = box.lines.enumerated().filter { TextBox.isItem($0.element) }.map { (offset: $0.offset, element: MathRun.spoken($0.element)) }
            accessibilityLabel = lines.map { box.checked.contains($0.offset) ? String(localized: "\($0.element), ticked") : $0.element }
                .joined(separator: "\n")
            ticks = lines.map { line, text in
                let name = box.checked.contains(line) ? String(localized: "Untick \(text)") : String(localized: "Tick \(text)")
                return UIAccessibilityCustomAction(name: name) { [weak self] _ in
                    guard let self, let onTick = self.onTick else { return false }
                    return onTick(self.item.id, line)
                }
            }
        case .link(let link):
            accessibilityTraits = .link
            switch link.kind {
            case .page:
                accessibilityLabel = linkResolved ? String(localized: "Link to \(linkTitle)") : String(localized: "Link to a page that was deleted")
                accessibilityHint = String(localized: "Opens the page. Touch and hold to move or resize.")
            case .notebook:
                accessibilityLabel = linkResolved ? String(localized: "Link to the notebook \(linkTitle)") : String(localized: "Link to a notebook that was deleted")
                accessibilityHint = String(localized: "Opens the notebook. Touch and hold to move or resize.")
            case .web:
                accessibilityLabel = String(localized: "Web link, \(linkTitle)")
                accessibilityHint = String(localized: "Opens the address in your browser. Touch and hold to move or resize.")
            }
        case .table(let table):
            accessibilityLabel = String(localized: "表格，\(table.rows) 行 \(table.cols) 列")
            accessibilityHint = String(localized: "双击编辑表格。长按移动或调整大小。")
            accessibilityTraits = .button
        case .subpage:
            accessibilityLabel = String(localized: "子页面，\(item.subpageTitle.isEmpty ? String(localized: "未命名") : item.subpageTitle)")
            accessibilityHint = String(localized: "双击进入子页面。长按移动或调整大小。")
            accessibilityTraits = .button
        case .shape(let spec):
            accessibilityLabel = String(localized: "形状，\(spec.kind.title)")
            accessibilityHint = String(localized: "长按移动或调整大小。选中后在上方栏改填充和描边。")
            accessibilityTraits = .button
        case .connector(let spec):
            accessibilityLabel = spec.label.isEmpty ? String(localized: "连接线") : String(localized: "连接线，\(spec.label)")
            accessibilityHint = String(localized: "选中后在上方栏改线型、箭头和标签。")
            accessibilityTraits = .button
        case .tape:
            accessibilityLabel = String(localized: "Study tape")
            accessibilityValue = isLifted ? String(localized: "Lifted") : String(localized: "Covering")
            accessibilityTraits = .button
            accessibilityHint = String(localized: "Lifts the tape or puts it back. Touch and hold to move or resize.")
        case .unknown:
            isAccessibilityElement = false
        }
    }

    private func showBadge() {
        if badge == nil {
            let badge = ItemArtView(frame: bounds)
            badge.paint = { [weak self] ctx, rect in
                guard let self else { return }
                OwlLocalVideoBadge.draw(in: ctx, rect: rect, duration: self.item.localVideoDurationLabel)
            }
            addSubview(badge)
            self.badge = badge
            badge.fitScale()
        }
        badge?.setNeedsDisplay()
    }

    private func showArt() {
        if art == nil {
            let art = ItemArtView(frame: bounds)
            art.paint = { [weak self] ctx, rect in self?.drawArt(in: ctx, rect: rect) }
            addSubview(art)
            self.art = art
            art.fitScale()
        }
        art?.setNeedsDisplay()
    }

    private func drawArt(in ctx: CGContext, rect: CGRect) {
        ctx.saveGState()
        defer {
            ctx.restoreGState()
            if item.attachedLink != nil {
                let unit = rect.width / max(item.size.width, 1)
                let badge = CGRect(x: rect.maxX - 18 * unit, y: rect.minY, width: 18 * unit, height: 18 * unit)
                ctx.setFillColor(ArtPalette.mustard.cgColor)
                ctx.fillEllipse(in: badge.insetBy(dx: unit, dy: unit))
                ctx.setStrokeColor(ArtPalette.ink.cgColor)
                ctx.setLineWidth(1.4 * unit)
                ctx.setLineCap(.round)
                ctx.move(to: CGPoint(x: badge.minX + 5.5 * unit, y: badge.maxY - 5.5 * unit))
                ctx.addLine(to: CGPoint(x: badge.maxX - 5.5 * unit, y: badge.minY + 5.5 * unit))
                ctx.move(to: CGPoint(x: badge.maxX - 9 * unit, y: badge.minY + 5 * unit))
                ctx.addLine(to: CGPoint(x: badge.maxX - 5 * unit, y: badge.minY + 5 * unit))
                ctx.addLine(to: CGPoint(x: badge.maxX - 5 * unit, y: badge.minY + 9 * unit))
                ctx.strokePath()
            }
        }
        switch item.content {
        case .sticker:
            item.sticker?.draw(in: ctx, rect: rect)
        case .text:
            let scale = rect.width / max(item.size.width, 1)
            ctx.scaleBy(x: scale, y: scale)
            item.owlDrawText(in: ctx, rect: CGRect(origin: .zero, size: item.size),
                             onDark: onDark, exclusions: wrapExclusions)
        case .link(let link) where item.isPDFLink:
            PageLinkArt.drawWash(kind: link.kind, resolved: linkResolved, in: ctx, rect: rect)
        case .link(let link):
            PageLinkArt.draw(title: linkTitle, kind: link.kind, resolved: linkResolved,
                             compact: link.owlVideoLink || link.owlRecordingLink, recording: link.owlRecordingLink,
                             compactScale: rect.width / max(item.size.width, 1), in: ctx, rect: rect)
        case .table(let table):
            OwlTableArt.draw(table, style: OwlTableStyle(item: item), in: ctx, rect: rect)
        case .subpage:
            OwlSubpageArt.draw(title: item.subpageTitle, resolved: linkResolved, preview: subPreview, in: ctx, rect: rect)
        case .tape(let color):
            TapeArt.draw(color, lifted: isLifted, in: ctx, rect: rect)
        case .shape(let spec):
            let unit = rect.width / max(item.size.width, 1)
            OwlShapeArt.draw(spec, in: ctx, rect: rect, scale: unit)
            if spec.schedule != nil, !scheduleLines.isEmpty {
                ctx.saveGState()
                ctx.translateBy(x: rect.minX, y: rect.minY)
                ctx.scaleBy(x: unit, y: unit)
                ctx.addPath(spec.outline(in: item.size))
                ctx.clip(using: .evenOdd)
                let box = CGRect(origin: .zero, size: item.size).insetBy(dx: 8, dy: 6)
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                let attributes: [NSAttributedString.Key:Any] = [
                    .font: UIFont.systemFont(ofSize: 13), .paragraphStyle: style,
                    .foregroundColor: onDark ? UIColor.white : UIColor.black
                ]
                if !box.isEmpty {
                    (scheduleLines.joined(separator: "\n") as NSString).draw(in: box, withAttributes: attributes)
                }
                ctx.restoreGState()
            }
        case .connector(let spec):
            OwlShapeArt.draw(spec, item: item, in: ctx, rect: rect, scale: rect.width / max(item.size.width, 1))
        case .image, .unknown:
            break
        }
    }

    override func accessibilityActivate() -> Bool {
        onActivate?(item.id)
        return onActivate != nil
    }
}

/// The bitmap an item is drawn into, at no more pixels than `PageItemView.drawingScale` allows.
private final class ItemArtView: UIView {
    var paint: (CGContext, CGRect) -> Void = { _, _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        fitScale()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        paint(ctx, bounds)
    }
}

private extension UIView {
    /// Draws at the screen's scale, or fewer pixels once the bitmap would pass `PageItemView.drawingScale`'s budget.
    func fitScale() {
        let screen = window?.traitCollection.displayScale ?? traitCollection.displayScale
        guard screen > 0 else { return }
        let wanted = PageItemView.drawingScale(for: bounds.size, screen: screen)
        if contentScaleFactor != wanted { contentScaleFactor = wanted }
    }
}

/// A list's bullets, numbers and boxes under the words of a text box being typed in, where its text view leaves room.
final class TextMarkersView: UIView {
    private var box: TextBox?
    private var onDark = false
    private var scale: CGFloat = 1

    init() {
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        fitScale()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitScale()
    }

    func show(_ box: TextBox?, onDark: Bool, scale: CGFloat) {
        isHidden = box == nil
        fitScale()
        guard box != self.box || onDark != self.onDark || scale != self.scale else { return }
        self.box = box
        self.onDark = onDark
        self.scale = scale
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let box, let ctx = UIGraphicsGetCurrentContext() else { return }
        box.draw(in: ctx, rect: bounds, onDark: onDark, scale: scale, markersOnly: true)
    }
}

