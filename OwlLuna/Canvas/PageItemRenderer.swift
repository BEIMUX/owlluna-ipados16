import UIKit

/// Draws everything placed on a page, back to front, in a y-down context scaled to `size`. Thread-safe.
enum PageItemRenderer {
    /// Without `links`, a link shows its own label or a plain "Page": enough for a thumbnail.
    /// Draws what lies under the ink, or with `overInk` the study tape that lies over it, leaving out any that is lifted.
    static func draw(_ items: [PageItem], pageSize: CGSize, assets: URL, in ctx: CGContext, size: CGSize, onDark: Bool = false, links: LinkTitles? = nil,
                     overInk: Bool = false, lifted: Set<UUID> = []) {
        guard !items.isEmpty, pageSize.width > 0 else { return }
        let scale = size.width / pageSize.width
        for item in OwlConnectorLayout.reconciled(items) where item.isOverInk == overInk && !lifted.contains(item.id) {
            // Layer opacity (hidden items are filtered before rendering; exportPage writes
            // the resolved layer into untagged items so this registry read is exact).
            ctx.saveGState()
            ctx.setAlpha(CGFloat(OwlLayers.opacity(of: item) * item.owlOpacity))
            ctx.translateBy(x: item.center.x * scale, y: item.center.y * scale)
            ctx.rotate(by: item.rotation)
            let rect = CGRect(x: -item.size.width * scale / 2, y: -item.size.height * scale / 2, width: item.size.width * scale, height: item.size.height * scale)
            switch item.content {
            case .sticker:
                item.sticker?.draw(in: ctx, rect: rect)
            case .image(let file):
                if let image = image(file, assets: assets, crop: item.crop) {
                    ctx.saveGState()
                    let mirror = item.owlImageScale
                    ctx.translateBy(x: 0, y: rect.maxY + rect.minY)
                    ctx.scaleBy(x: mirror.width, y: -mirror.height)
                    ctx.interpolationQuality = .high
                    ctx.draw(PageRenderer.limited(image, for: rect.size), in: rect)
                    ctx.restoreGState()
                }
                if item.isLocalVideo { OwlLocalVideoBadge.draw(in: ctx, rect: rect, duration: item.localVideoDurationLabel) }
            case .text:
                ctx.scaleBy(x: scale, y: scale)
                // D05/D06: rich-registered draw, reflowing round neighbours
                // when wrap is on. Exclusions are in box points; the rect
                // here is centred, so shift them to match.
                let exclusions = item.owlRich?.wrapEnabled == true
                    ? OwlTextWrap.exclusions(for: item, among: items).map {
                        $0.offsetBy(dx: -item.size.width / 2, dy: -item.size.height / 2)
                      }
                    : []
                item.owlDrawText(in: ctx, rect: CGRect(x: -item.size.width / 2, y: -item.size.height / 2, width: item.size.width, height: item.size.height),
                                 onDark: onDark, exclusions: exclusions)
            case .link(let link) where item.isPDFLink:
                PageLinkArt.drawWash(kind: link.kind, resolved: links?.resolves(link) ?? true, in: ctx, rect: rect)
            case .link(let link):
                let title = links?.title(for: link) ?? (link.target == nil ? LinkTitles().title(for: link) : link.label.isEmpty ? String(localized: "Page") : link.label)
                PageLinkArt.draw(title: title, kind: link.kind, resolved: links?.resolves(link) ?? true,
                                 compact: link.owlVideoLink || link.owlRecordingLink, recording: link.owlRecordingLink,
                                 compactScale: scale, in: ctx, rect: rect)
            case .table(let table):
                OwlTableArt.draw(table, style: OwlTableStyle(item: item), in: ctx, rect: rect)
            case .subpage(let target):
                OwlSubpageArt.draw(title: item.subpageTitle,
                                   resolved: links?.resolves(PageLink(target: target)) ?? true, preview: links?.previews[item.id],
                                   in: ctx, rect: rect)
            case .tape(let color):
                TapeArt.draw(color, in: ctx, rect: rect)
            case .shape(let spec):
                OwlShapeArt.draw(spec, in: ctx, rect: rect, scale: scale)
            case .connector(let spec):
                OwlShapeArt.draw(spec, item: item, in: ctx, rect: rect, scale: scale)
            case .unknown:
                break
            }
            if item.attachedLink != nil {
                // A small link badge on an object that opens something when tapped.
                let badge = CGRect(x: rect.maxX - 18 * scale, y: rect.minY, width: 18 * scale, height: 18 * scale)
                ctx.setFillColor(ArtPalette.mustard.cgColor)
                ctx.fillEllipse(in: badge.insetBy(dx: scale, dy: scale))
                ctx.setStrokeColor(ArtPalette.ink.cgColor)
                ctx.setLineWidth(1.4 * scale)
                ctx.setLineCap(.round)
                ctx.move(to: CGPoint(x: badge.minX + 5.5 * scale, y: badge.maxY - 5.5 * scale))
                ctx.addLine(to: CGPoint(x: badge.maxX - 5.5 * scale, y: badge.minY + 5.5 * scale))
                ctx.move(to: CGPoint(x: badge.maxX - 9 * scale, y: badge.minY + 5 * scale))
                ctx.addLine(to: CGPoint(x: badge.maxX - 5 * scale, y: badge.minY + 5 * scale))
                ctx.addLine(to: CGPoint(x: badge.maxX - 5 * scale, y: badge.minY + 9 * scale))
                ctx.strokePath()
            }
            ctx.restoreGState()
        }
    }

    /// The picture, or just its `crop` at the file's own pixels, so an export carries nothing that was cropped away.
    /// Reading its words passes `cached: false`, so it doesn't push what the editor shows out of the cache.
    static func image(_ file: String, assets: URL, crop: CGRect? = nil, cached: Bool = true) -> CGImage? {
        let path = assets.appending(path: file).path(percentEncoded: false)
        let whole = cached ? PageRenderer.images.value(path) { UIImage(contentsOfFile: path)?.cgImage.map(SharedImage.init) }?.image
            : UIImage(contentsOfFile: path)?.cgImage
        guard let whole, let crop else { return whole }
        return whole.cropping(to: pixels(of: crop, width: whole.width, height: whole.height))
    }

    /// A crop in whole pixels of a picture `width` by `height`, at least one each way.
    static func pixels(of crop: CGRect, width: Int, height: Int) -> CGRect {
        let w = CGFloat(width), h = CGFloat(height)
        let x = min((crop.minX * w).rounded(), w - 1), y = min((crop.minY * h).rounded(), h - 1)
        return CGRect(x: x, y: y, width: max(min((crop.maxX * w).rounded(), w) - x, 1), height: max(min((crop.maxY * h).rounded(), h) - y, 1))
    }
}

/// The play badge over a placed local video's poster: a dark disc with a white triangle, and the length in a
/// pill at the foot when it is known. Drawn the same on the page, in thumbnails and in exports, sized from the
/// poster's own rect so it follows the object as it is scaled.
enum OwlLocalVideoBadge {
    static func draw(in ctx: CGContext, rect: CGRect, duration: String?) {
        guard rect.width > 8, rect.height > 8 else { return }
        let side = min(max(min(rect.width, rect.height) * 0.34, 18), 72)
        let disc = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        ctx.saveGState()
        ctx.setFillColor(UIColor.black.withAlphaComponent(0.55).cgColor)
        ctx.fillEllipse(in: disc)
        ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.85).cgColor)
        let rim = max(side * 0.03, 1)
        ctx.setLineWidth(rim)
        ctx.strokeEllipse(in: disc.insetBy(dx: rim / 2, dy: rim / 2))
        let w = side * 0.34, h = side * 0.42, cx = rect.midX + side * 0.03, cy = rect.midY
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: cx - w / 2, y: cy - h / 2))
        ctx.addLine(to: CGPoint(x: cx - w / 2, y: cy + h / 2))
        ctx.addLine(to: CGPoint(x: cx + w / 2, y: cy))
        ctx.closePath()
        ctx.fillPath()
        if let duration, rect.height > 44 {
            let font = UIFont.monospacedDigitSystemFont(ofSize: min(max(rect.height * 0.09, 10), 15), weight: .semibold)
            let text = NSAttributedString(string: duration, attributes: [.font: font, .foregroundColor: UIColor.white])
            let textSize = text.size()
            let pill = CGRect(x: rect.maxX - textSize.width - 14, y: rect.maxY - textSize.height - 12,
                              width: textSize.width + 10, height: textSize.height + 5)
            if pill.minX > rect.minX {
                ctx.setFillColor(UIColor.black.withAlphaComponent(0.55).cgColor)
                ctx.addPath(CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil))
                ctx.fillPath()
                UIGraphicsPushContext(ctx)
                text.draw(at: CGPoint(x: pill.minX + 5, y: pill.minY + 2.5))
                UIGraphicsPopContext()
            }
        }
        ctx.restoreGState()
    }
}
