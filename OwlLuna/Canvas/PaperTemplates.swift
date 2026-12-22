import SwiftUI
import CoreText

/// The colours a template draws with on a given paper; grids and dots use the line colour at their own alpha.
struct TemplateInk {
    var line: UIColor
    let accent: UIColor
    let strong: UIColor
    var grid: CGFloat = 0.35
    var dots: CGFloat = 0.9

    /// At `night` light paper is shown dark, and is ruled as Charcoal is.
    static func `for`(_ color: PaperColor, night: Bool = false) -> TemplateInk {
        switch night && !color.isDark ? .charcoal : color {
        case .white, .ivory, .yellow, .gray:
            TemplateInk(line: UIColor(red: 0.55, green: 0.68, blue: 0.84, alpha: 0.55),
                        accent: UIColor(red: 0.9, green: 0.35, blue: 0.35, alpha: 0.45), strong: UIColor(white: 0.35, alpha: 0.7))
        case .charcoal:
            TemplateInk(line: UIColor(white: 1, alpha: 0.16), accent: UIColor(red: 1, green: 0.45, blue: 0.45, alpha: 0.35),
                        strong: UIColor(white: 1, alpha: 0.3), grid: 0.12, dots: 0.35)
        case .kraft:
            TemplateInk(line: UIColor(red: 0.42, green: 0.31, blue: 0.19, alpha: 0.45), accent: UIColor(red: 0.72, green: 0.24, blue: 0.18, alpha: 0.45),
                        strong: UIColor(red: 0.3, green: 0.21, blue: 0.12, alpha: 0.72), grid: 0.3, dots: 0.6)
        case .sage:
            TemplateInk(line: UIColor(red: 0.3, green: 0.45, blue: 0.35, alpha: 0.45), accent: UIColor(red: 0.75, green: 0.3, blue: 0.3, alpha: 0.4),
                        strong: UIColor(red: 0.2, green: 0.3, blue: 0.23, alpha: 0.72), grid: 0.3, dots: 0.7)
        case .blush:
            TemplateInk(line: UIColor(red: 0.7, green: 0.42, blue: 0.44, alpha: 0.4), accent: UIColor(red: 0.78, green: 0.28, blue: 0.3, alpha: 0.45),
                        strong: UIColor(red: 0.42, green: 0.22, blue: 0.24, alpha: 0.72), grid: 0.32, dots: 0.7)
        case .chalkboard:
            TemplateInk(line: UIColor(white: 1, alpha: 0.2), accent: UIColor(red: 0.91, green: 0.69, blue: 0.14, alpha: 0.45),
                        strong: UIColor(white: 1, alpha: 0.5), grid: 0.12, dots: 0.35)
        }
    }
}

private extension UIColor {
    func faded(_ factor: CGFloat) -> UIColor { withAlphaComponent(min(1, cgColor.alpha * factor)) }
}

private extension TemplateInk {
    /// The ruling in the colour the reader set for this page, if they set one.
    func styled(_ style: OwlPageStyle?) -> TemplateInk {
        guard let hex = style?.lineColourHex, let colour = UIColor(hexString: hex) else { return self }
        var ink = self
        ink.line = colour
        return ink
    }
}

extension PaperTemplate {
    /// The gap between the lines written on, in units of an 800-wide page; 0 for paper without an even ruling.
    var lineGap: CGFloat {
        switch self {
        case .grid, .dotted: 26
        case .narrowRuled: 28
        case .cornell: 30
        case .wideRuled, .checklist: 38
        default: 0
        }
    }
}

private extension PaperTemplate {
    /// The gap a whiteboard rules this paper at; 0 for the papers a board doesn't rule.
    var boardGap: CGFloat {
        switch self {
        case .grid, .dotted, .narrowRuled, .wideRuled: lineGap
        default: 0
        }
    }
}

extension PageRenderer {
    /// A whiteboard's rules have no margins and never end: the same gaps as a Letter page, drawn only inside the clip.
    /// `origin` is where the piece being drawn sits on its board, so the rules stay under the ink they were under.
    /// Zoomed far out, every second or fourth rule is left out rather than run together.
    static func drawBoardPaper(_ template: PaperTemplate, color: PaperColor, origin: CGPoint, scale: CGFloat, in ctx: CGContext, night: Bool = false,
                               style: OwlPageStyle? = nil) {
        let gap = template.boardGap
        let unit = Whiteboard.unit * scale, clip = ctx.boundingBoxOfClipPath
        guard unit > 0, !clip.isNull, !clip.isInfinite else { return }
        let ink = TemplateInk.for(color, night: night).styled(style)
        if let style { drawTexture(style, ink: ink, scale: scale, origin: origin, bounds: clip, in: ctx) }
        guard gap > 0 else { return }
        let pixels = abs(ctx.ctm.a) + abs(ctx.ctm.b)
        var step = style?.lineSpacing.map { CGFloat($0) * scale } ?? gap * unit
        while step * pixels < 14 { step *= 2 }
        let visible = clip.insetBy(dx: -2 * unit - 2, dy: -2 * unit - 2)
        func marks(from low: CGFloat, to high: CGFloat, offset: CGFloat) -> [CGFloat] {
            let first = Int(((low + offset) / step).rounded(.down)), last = Int(((high + offset) / step).rounded(.up))
            return last - first > 4000 ? [] : (first...last).map { CGFloat($0) * step - offset }
        }
        let xs = marks(from: visible.minX, to: visible.maxX, offset: origin.x * scale)
        let ys = marks(from: visible.minY, to: visible.maxY, offset: origin.y * scale)
        ctx.saveGState()
        ctx.setLineWidth(max(0.5, unit * CGFloat(style?.lineWidth ?? 1)))
        switch template {
        case .dotted:
            let r = max(0.8, 1.6 * unit * CGFloat(style?.lineWidth ?? 1))
            ctx.setFillColor(ink.line.withAlphaComponent(ink.dots).cgColor)
            for y in ys { for x in xs { ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) } }
        case .grid:
            for x in xs {
                ctx.move(to: CGPoint(x: x, y: visible.minY))
                ctx.addLine(to: CGPoint(x: x, y: visible.maxY))
            }
            fallthrough
        default:
            for y in ys {
                ctx.move(to: CGPoint(x: visible.minX, y: y))
                ctx.addLine(to: CGPoint(x: visible.maxX, y: y))
            }
            ctx.setStrokeColor((template == .grid ? ink.line.withAlphaComponent(ink.grid) : ink.line).cgColor)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// Rules scale with the page width (v1's 800-unit grid); only rules inside the clip are drawn.
    static func drawTemplate(_ template: PaperTemplate, color: PaperColor, in ctx: CGContext, size: CGSize, night: Bool = false,
                             style: OwlPageStyle? = nil, scale: CGFloat = 1) {
        let unit = size.width / 800
        let ink = TemplateInk.for(color, night: night).styled(style)
        let rules = TemplateRules(ctx: ctx, size: size)
        let width = size.width, height = size.height
        // The reader's own gap between rules, in page points, where the
        // template has an even ruling to respace; the template's otherwise.
        let gap = style?.lineSpacing.map { CGFloat($0) * scale } ?? template.lineGap * unit
        let rulingWidth = max(0.5, unit * CGFloat(style?.lineWidth ?? 1))
        if let style {
            drawTexture(style, ink: ink, scale: scale, origin: .zero,
                        bounds: CGRect(origin: .zero, size: size), in: ctx)
        }
        ctx.saveGState()
        ctx.setLineWidth(rulingWidth)

        switch template {
        case .blank:
            break
        case .narrowRuled, .wideRuled:
            rules.hLines(rules.steps(from: 120 * unit, by: gap) { $0 < height - 20 * unit }, from: 0, to: width)
            rules.stroke(ink.line)
            rules.vLines([104 * unit], from: 0, to: height)
            rules.stroke(ink.accent)
        case .grid:
            let spacing = gap
            rules.vLines(rules.steps(from: spacing, by: spacing) { $0 < width }, from: 0, to: height)
            rules.hLines(rules.steps(from: spacing, by: spacing) { $0 < height }, from: 0, to: width)
            rules.stroke(ink.line.withAlphaComponent(ink.grid))
        case .dotted:
            let spacing = gap
            ctx.setFillColor(ink.line.withAlphaComponent(ink.dots).cgColor)
            rules.dotGrid(xs: rules.steps(from: spacing, by: spacing) { $0 < width },
                          ys: rules.steps(from: spacing, by: spacing) { $0 < height },
                          radius: max(0.8, 1.6 * unit * CGFloat(style?.lineWidth ?? 1)))
        case .cornell:
            let summaryTop = height * 0.8
            let cueRight = 240 * unit
            rules.hLines(rules.steps(from: 120 * unit, by: gap) { $0 < summaryTop }, from: cueRight, to: width)
            rules.stroke(ink.line)
            ctx.setLineWidth(max(1, 2 * unit))
            rules.hLines([90 * unit], from: 0, to: width)
            rules.vLines([cueRight], from: 90 * unit, to: summaryTop)
            rules.hLines([summaryTop], from: 0, to: width)
            rules.stroke(ink.accent)
        case .music:
            let staffGap = 10 * unit
            let staffHeight = staffGap * 4
            let tops = rules.steps(from: 100 * unit, by: staffHeight + 60 * unit) { $0 + staffHeight < height - 60 * unit }
            rules.hLines(tops.flatMap { top in (0..<5).map { top + CGFloat($0) * staffGap } }, from: 60 * unit, to: width - 60 * unit)
            rules.stroke(ink.strong)
        case .engineering:
            drawEngineering(rules, ink: ink, unit: unit)
        case .isometric:
            let spacing = 24.25 * unit
            rules.vLines(rules.multiples(of: spacing, below: width), from: 0, to: height)
            rules.diagonalFamily(angle: .pi / 6, spacing: spacing)
            rules.diagonalFamily(angle: -.pi / 6, spacing: spacing)
            rules.stroke(ink.line.withAlphaComponent(ink.grid))
        case .checklist:
            let ys = rules.steps(from: 120 * unit, by: gap) { $0 < height - 20 * unit }
            rules.hLines(ys, from: 0, to: width)
            rules.stroke(ink.line)
            rules.boxes(ys.map { CGRect(x: 36 * unit, y: $0 - 20 * unit, width: 14 * unit, height: 14 * unit) }, corner: 2.5 * unit)
            ctx.setLineWidth(max(0.75, 1.25 * unit))
            rules.stroke(ink.strong)
            ctx.setLineWidth(rulingWidth)
            rules.vLines([72 * unit], from: 0, to: height)
            rules.stroke(ink.accent)
        case .penmanship:
            drawPenmanship(rules, ink: ink, unit: unit)
        case .dayPlanner:
            drawDayPlanner(rules, ink: ink, unit: unit)
        case .weekPlanner:
            drawWeekPlanner(rules, ink: ink, unit: unit)
        case .storyboard:
            drawStoryboard(rules, ink: ink, unit: unit)
        }
        ctx.restoreGState()
        drawPageFrame(style: style, size: size, scale: scale, ink: ink, in: ctx)
    }

    /// The page-style frame the reader set in Page Settings: the surround
    /// colour as a band round the page edge, and the margin guide dashed
    /// inside it. Drawn over the ruling, under ink and objects, in the
    /// editor, thumbnails and exports alike; unset, nothing is drawn.
    static func drawPageFrame(style: OwlPageStyle?, size: CGSize, scale: CGFloat,
                              ink: TemplateInk, in ctx: CGContext) {
        guard let style, style.margin != nil || style.surroundHex != nil else { return }
        ctx.saveGState()
        if let hex = style.surroundHex, let colour = UIColor(hexString: hex) {
            let band = max(6 * scale, 3)
            ctx.setFillColor(colour.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: band))
            ctx.fill(CGRect(x: 0, y: size.height - band, width: size.width, height: band))
            ctx.fill(CGRect(x: 0, y: 0, width: band, height: size.height))
            ctx.fill(CGRect(x: size.width - band, y: 0, width: band, height: size.height))
        }
        if let margin = style.margin {
            let inset = CGFloat(margin) * scale
            let guide = CGRect(x: inset, y: inset,
                               width: size.width - inset * 2, height: size.height - inset * 2)
            if guide.width > 8, guide.height > 8 {
                let colour = style.marginColourHex.flatMap { UIColor(hexString: $0) } ?? ink.accent
                ctx.setStrokeColor(colour.withAlphaComponent(0.65).cgColor)
                ctx.setLineWidth(max(0.75, scale))
                ctx.setLineDash(phase: 0, lengths: [6 * scale, 4 * scale])
                let radius = min(CGFloat(style.marginRadius) * scale, min(guide.width, guide.height) / 2)
                ctx.addPath(CGPath(roundedRect: guide, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    /// The page's paper texture under its ruling: 纸纹 fibres, 布纹 weave or a
    /// 细格纹 fine grid, anchored to the page's own origin (`origin` is where
    /// the piece being drawn sits on its page, `scale` drawing points per page
    /// point) so tiles and exports meet seamlessly. Only what the clip reaches
    /// is drawn, in the template ink's own colours, faint enough to write over.
    static func drawTexture(_ style: OwlPageStyle, ink: TemplateInk, scale: CGFloat, origin: CGPoint,
                            bounds: CGRect, in ctx: CGContext) {
        guard style.texture != "none", scale > 0 else { return }
        let pad = max(2 * scale, 2)
        let visible = ctx.boundingBoxOfClipPath.intersection(bounds).insetBy(dx: -pad, dy: -pad)
        guard !visible.isNull, !visible.isInfinite, !visible.isEmpty else { return }
        // The visible part in page points, where the pattern is anchored.
        let page = CGRect(x: origin.x + visible.minX / scale, y: origin.y + visible.minY / scale,
                          width: visible.width / scale, height: visible.height / scale)
        func drawingX(_ pageX: CGFloat) -> CGFloat { (pageX - origin.x) * scale }
        func drawingY(_ pageY: CGFloat) -> CGFloat { (pageY - origin.y) * scale }
        /// Multiples of `pitch` page points reaching the visible part, capped.
        func marks(_ pitch: CGFloat, from low: CGFloat, to high: CGFloat) -> [CGFloat] {
            let first = Int((low / pitch).rounded(.down)), last = Int((high / pitch).rounded(.up))
            return last - first > 4000 ? [] : (first...last).map { CGFloat($0) * pitch }
        }

        ctx.saveGState()
        switch style.texture {
        case "linen", "grid":
            let pitch: CGFloat = style.texture == "linen" ? 6 : 14
            guard pitch * scale >= 1 else { break }
            let xs = marks(pitch, from: page.minX, to: page.maxX)
            let ys = marks(pitch, from: page.minY, to: page.maxY)
            ctx.setLineWidth(max(0.5, 0.7 * scale))
            for x in xs {
                ctx.move(to: CGPoint(x: drawingX(x), y: visible.minY))
                ctx.addLine(to: CGPoint(x: drawingX(x), y: visible.maxY))
            }
            ctx.setStrokeColor((style.texture == "linen" ? ink.strong.withAlphaComponent(0.05)
                                                         : ink.line.withAlphaComponent(0.14)).cgColor)
            ctx.strokePath()
            for y in ys {
                ctx.move(to: CGPoint(x: visible.minX, y: drawingY(y)))
                ctx.addLine(to: CGPoint(x: visible.maxX, y: drawingY(y)))
            }
            ctx.setStrokeColor((style.texture == "linen" ? ink.strong.withAlphaComponent(0.04)
                                                         : ink.line.withAlphaComponent(0.14)).cgColor)
            ctx.strokePath()
        case "paper":
            // One short fibre a cell, placed and turned by a hash of the cell
            // so every tile and export draws the same sheet.
            let cell: CGFloat = 18
            let columns = marks(cell, from: page.minX, to: page.maxX)
            let rows = marks(cell, from: page.minY, to: page.maxY)
            guard columns.count * rows.count <= 20_000 else { break }
            func hash(_ column: Int, _ row: Int, _ salt: UInt64) -> CGFloat {
                var value = UInt64(bitPattern: Int64(column)) &* 0x9E37_79B9_7F4A_7C15
                    ^ UInt64(bitPattern: Int64(row)) &* 0xC2B2_AE3D_27D4_EB4F ^ salt
                value ^= value >> 29
                value &*= 0xBF58_476D_1CE4_E5B9
                value ^= value >> 32
                return CGFloat(value % 10_000) / 10_000
            }
            ctx.setLineWidth(max(0.5, 0.7 * scale))
            ctx.setLineCap(.round)
            for top in rows {
                for left in columns {
                    let column = Int((left / cell).rounded()), row = Int((top / cell).rounded())
                    let centre = CGPoint(x: left + cell * (0.2 + 0.6 * hash(column, row, 1)),
                                         y: top + cell * (0.2 + 0.6 * hash(column, row, 2)))
                    let angle = hash(column, row, 3) * .pi
                    let half = (1.5 + 2 * hash(column, row, 4)) * scale
                    let dx = cos(angle) * half, dy = sin(angle) * half
                    ctx.move(to: CGPoint(x: drawingX(centre.x) - dx, y: drawingY(centre.y) - dy))
                    ctx.addLine(to: CGPoint(x: drawingX(centre.x) + dx, y: drawingY(centre.y) + dy))
                }
            }
            ctx.setStrokeColor(ink.strong.withAlphaComponent(0.08).cgColor)
            ctx.strokePath()
        default:
            break
        }
        ctx.restoreGState()
    }

    private static func drawEngineering(_ rules: TemplateRules, ink: TemplateInk, unit: CGFloat) {
        let step = 18 * unit, left = 40 * unit, top = 80 * unit
        let rows = max(1, Int((rules.size.height - 40 * unit - top) / step))
        let xs = (0...40).map { left + CGFloat($0) * step }, ys = (0...rows).map { top + CGFloat($0) * step }
        let right = xs[xs.count - 1], bottom = ys[ys.count - 1]
        func isMajor(_ index: Int, of count: Int) -> Bool { index % 5 == 0 || index == count - 1 }
        rules.vLines(xs.indices.filter { !isMajor($0, of: xs.count) }.map { xs[$0] }, from: top, to: bottom)
        rules.hLines(ys.indices.filter { !isMajor($0, of: ys.count) }.map { ys[$0] }, from: left, to: right)
        rules.stroke(ink.line.faded(0.5))
        rules.vLines(xs.indices.filter { isMajor($0, of: xs.count) }.map { xs[$0] }, from: top, to: bottom)
        rules.hLines(ys.indices.filter { isMajor($0, of: ys.count) }.map { ys[$0] }, from: left, to: right)
        rules.stroke(ink.line)
        rules.ctx.setLineWidth(max(0.75, 1.5 * unit))
        rules.hLines([60 * unit], from: left, to: right)
        rules.stroke(ink.accent)
    }

    private static func drawPenmanship(_ rules: TemplateRules, ink: TemplateInk, unit: CGFloat) {
        let ctx = rules.ctx, width = rules.size.width
        let band = 20 * unit
        let groups = rules.steps(from: 110 * unit, by: band * 3 + 24 * unit) { $0 + band * 3 < rules.size.height - 20 * unit }
        rules.hLines(groups, from: 0, to: width)
        rules.stroke(ink.line.faded(0.9))
        rules.hLines(groups.map { $0 + band * 3 }, from: 0, to: width)
        rules.stroke(ink.line.faded(0.64))
        ctx.setLineWidth(max(0.75, 1.5 * unit))
        rules.hLines(groups.map { $0 + band * 2 }, from: 0, to: width)
        rules.stroke(ink.line)
        ctx.saveGState()
        ctx.setLineWidth(max(0.5, unit))
        ctx.setLineDash(phase: 0, lengths: [6 * unit, 4 * unit])
        rules.hLines(groups.map { $0 + band }, from: 0, to: width)
        rules.stroke(ink.line)
        ctx.restoreGState()
        rules.vLines([72 * unit], from: 0, to: rules.size.height)
        rules.stroke(ink.accent)
    }

    private static func drawDayPlanner(_ rules: TemplateRules, ink: TemplateInk, unit: CGFloat) {
        let ctx = rules.ctx, width = rules.size.width
        let top = 130 * unit, bottom = rules.size.height - 40 * unit
        let hour = (bottom - top) / 15
        let hourRules = (0...15).map { top + CGFloat($0) * hour }
        rules.hLines(hourRules, from: 104 * unit, to: 540 * unit)
        rules.vLines([560 * unit], from: 100 * unit, to: bottom)
        let boxRules = (0..<6).map { 150 * unit + CGFloat($0) * 38 * unit }
        let notesTop = boxRules[boxRules.count - 1] + 68 * unit
        rules.hLines(boxRules + rules.steps(from: notesTop, by: 30 * unit) { $0 <= bottom }, from: 576 * unit, to: 776 * unit)
        rules.stroke(ink.line)

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineWidth(max(0.75, 1.25 * unit))
        ctx.setLineDash(phase: 0, lengths: [0, 5 * unit])
        rules.hLines((0..<15).map { top + (CGFloat($0) + 0.5) * hour }, from: 104 * unit, to: 540 * unit)
        rules.stroke(ink.line)
        ctx.restoreGState()

        ctx.setLineWidth(max(0.75, 1.25 * unit))
        rules.boxes(boxRules.map { CGRect(x: 576 * unit, y: $0 - 20 * unit, width: 14 * unit, height: 14 * unit) }, corner: 2.5 * unit)
        rules.stroke(ink.strong)
        ctx.setLineWidth(max(1, 2 * unit))
        rules.hLines([100 * unit], from: 0, to: width)
        rules.stroke(ink.accent)

        let labels = TemplateText.labels()
        for (index, y) in hourRules.dropLast().enumerated() {
            TemplateText.draw(labels.hours[index], size: 13 * unit, color: ink.strong, at: CGPoint(x: 88 * unit, y: y + 14 * unit),
                              alignment: .right, in: rules)
        }
    }

    private static func drawWeekPlanner(_ rules: TemplateRules, ink: TemplateInk, unit: CGFloat) {
        let ctx = rules.ctx, size = rules.size
        let (columns, rows) = size.height >= size.width ? (2, 4) : (4, 2)
        let margin = 32 * unit, gap = 16 * unit, header = 30 * unit
        let boxWidth = (size.width - margin * 2 - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let boxHeight = (size.height - margin * 2 - gap * CGFloat(rows - 1)) / CGFloat(rows)
        let boxes = (0..<8).map { index in
            CGRect(x: margin + CGFloat(index % columns) * (boxWidth + gap), y: margin + CGFloat(index / columns) * (boxHeight + gap),
                   width: boxWidth, height: boxHeight)
        }
        let visible = boxes.indices.filter { boxes[$0].intersects(rules.visible) }
        ctx.setFillColor(ink.line.faded(0.18).cgColor)
        for index in visible { ctx.fill(CGRect(x: boxes[index].minX, y: boxes[index].minY, width: boxWidth, height: header)) }
        for index in visible {
            let box = boxes[index]
            rules.hLines(rules.steps(from: box.minY + header * 2, by: 30 * unit) { $0 < box.maxY - 8 * unit }, from: box.minX + 8 * unit, to: box.maxX - 8 * unit)
        }
        rules.stroke(ink.line)
        for index in visible {
            rules.boxes([boxes[index]], corner: 0)
            rules.hLines([boxes[index].minY + header], from: boxes[index].minX, to: boxes[index].maxX)
        }
        rules.stroke(ink.line.faded(0.8 / 0.55))
        let labels = TemplateText.labels().days
        for index in visible {
            TemplateText.draw(labels[index], size: 12 * unit, color: ink.strong,
                              at: CGPoint(x: boxes[index].minX + 10 * unit, y: boxes[index].minY + 19.5 * unit), alignment: .left, in: rules)
        }
    }

    private static func drawStoryboard(_ rules: TemplateRules, ink: TemplateInk, unit: CGFloat) {
        let ctx = rules.ctx, size = rules.size
        let (columns, rows) = size.height >= size.width ? (2, 3) : (3, 2)
        let margin = 40 * unit, gap = 28 * unit, captions = 44 * unit
        var frameWidth = (size.width - margin * 2 - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let tallest = (size.height - margin * 2 - gap * CGFloat(rows - 1)) / CGFloat(rows) - captions
        frameWidth = min(frameWidth, tallest * 16 / 9)
        let frameHeight = frameWidth * 9 / 16
        let gridWidth = frameWidth * CGFloat(columns) + gap * CGFloat(columns - 1)
        let gridHeight = (frameHeight + captions) * CGFloat(rows) + gap * CGFloat(rows - 1)
        let origin = CGPoint(x: (size.width - gridWidth) / 2, y: (size.height - gridHeight) / 2)
        let frames = (0..<(columns * rows)).map { index in
            CGRect(x: origin.x + CGFloat(index % columns) * (frameWidth + gap),
                   y: origin.y + CGFloat(index / columns) * (frameHeight + captions + gap), width: frameWidth, height: frameHeight)
        }
        for frame in frames { rules.hLines([frame.maxY + 22 * unit, frame.maxY + captions], from: frame.minX, to: frame.maxX) }
        rules.stroke(ink.line)
        ctx.setLineWidth(max(0.75, 1.5 * unit))
        rules.boxes(frames, corner: 0)
        rules.stroke(ink.strong)
    }
}

/// Adds only the rules that reach the context's clip, padded so antialiased edges and dots still meet at tile seams.
struct TemplateRules {
    let ctx: CGContext
    let size: CGSize
    let visible: CGRect

    init(ctx: CGContext, size: CGSize) {
        self.ctx = ctx
        self.size = size
        let pad = max(2 * size.width / 800, 2)
        visible = ctx.boundingBoxOfClipPath.insetBy(dx: -pad, dy: -pad)
    }

    /// Positions summed step by step, as the original loops did, so existing paper stays pixel-identical.
    func steps(from start: CGFloat, by step: CGFloat, while condition: (CGFloat) -> Bool) -> [CGFloat] {
        var values: [CGFloat] = []
        var value = start
        while condition(value) {
            values.append(value)
            value += step
        }
        return values
    }

    func multiples(of step: CGFloat, below end: CGFloat) -> [CGFloat] {
        (1..<max(1, Int((end / step).rounded(.up)))).map { CGFloat($0) * step }
    }

    func hLines(_ ys: [CGFloat], from x0: CGFloat, to x1: CGFloat) {
        guard x1 >= visible.minX, x0 <= visible.maxX else { return }
        for y in ys where y >= visible.minY && y <= visible.maxY {
            ctx.move(to: CGPoint(x: x0, y: y))
            ctx.addLine(to: CGPoint(x: x1, y: y))
        }
    }

    func vLines(_ xs: [CGFloat], from y0: CGFloat, to y1: CGFloat) {
        guard y1 >= visible.minY, y0 <= visible.maxY else { return }
        for x in xs where x >= visible.minX && x <= visible.maxX {
            ctx.move(to: CGPoint(x: x, y: y0))
            ctx.addLine(to: CGPoint(x: x, y: y1))
        }
    }

    func dotGrid(xs: [CGFloat], ys: [CGFloat], radius r: CGFloat) {
        let columns = xs.filter { $0 + r >= visible.minX && $0 - r <= visible.maxX }
        for y in ys where y + r >= visible.minY && y - r <= visible.maxY {
            for x in columns { ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
        }
    }

    func boxes(_ rects: [CGRect], corner: CGFloat) {
        for rect in rects where rect.intersects(visible) {
            if corner > 0 {
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
            } else {
                ctx.addRect(rect)
            }
        }
    }

    /// Diagonals laid in short pieces on a fixed grid so they rasterise identically across tile seams.
    func diagonalFamily(angle: CGFloat, spacing: CGFloat) {
        let slope = tan(angle), step = spacing / cos(angle), piece = 32 * size.width / 800
        let area = visible.intersection(CGRect(origin: .zero, size: size))
        guard !area.isNull, step > 0, slope != 0 else { return }
        let low = area.minY - max(area.minX * slope, area.maxX * slope)
        let high = area.maxY - min(area.minX * slope, area.maxX * slope)
        let first = Int((low / step).rounded(.up)), last = Int((high / step).rounded(.down))
        guard first <= last else { return }
        for index in first...last {
            let c = CGFloat(index) * step
            let top = (0 - c) / slope, bottom = (size.height - c) / slope
            let x0 = max(0, min(top, bottom)), x1 = min(size.width, max(top, bottom))
            let enters = (area.minY - c) / slope, leaves = (area.maxY - c) / slope
            let from = max(area.minX, min(enters, leaves)), to = min(x1, area.maxX, max(enters, leaves))
            var cell = Int((from / piece).rounded(.down))
            while CGFloat(cell) * piece < to {
                let start = max(x0, CGFloat(cell) * piece), end = min(x1, CGFloat(cell + 1) * piece)
                if start < end {
                    ctx.move(to: CGPoint(x: start, y: start * slope + c))
                    ctx.addLine(to: CGPoint(x: end, y: end * slope + c))
                }
                cell += 1
            }
        }
    }

    func stroke(_ color: UIColor) {
        ctx.setStrokeColor(color.cgColor)
        ctx.strokePath()
    }
}

/// Planner labels drawn with Core Text into the flipped page context, with cached lines.
enum TemplateText {
    struct SharedLine: @unchecked Sendable { let line: CTLine }

    struct Labels: Sendable {
        let hours: [String]
        let days: [String]
    }

    enum Alignment { case left, right }

    private static let lines = LRUCache<SharedLine>(capacity: 128)
    private static let cachedLabels = LRUCache<Labels>(capacity: 4)

    /// Hours 7 to 21 and the week from the calendar's first weekday, plus Notes, in the current locale.
    static func labels() -> Labels {
        let calendar = Calendar.current, locale = Locale.current
        let key = "\(locale.identifier)|\(locale.hourCycle)|\(calendar.identifier)|\(calendar.firstWeekday)"
        return cachedLabels.value(key) {
            let day = Date(timeIntervalSinceReferenceDate: 0)
            let hours = (7...21).map { hour in
                calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)?
                    .formatted(Date.FormatStyle().hour(.defaultDigits(amPM: .narrow))) ?? "\(hour)"
            }
            let symbols = calendar.shortWeekdaySymbols
            let days = (0..<7).map { symbols[(calendar.firstWeekday - 1 + $0) % symbols.count] } + [String(localized: "Notes")]
            return Labels(hours: hours, days: days)
        } ?? Labels(hours: [], days: [])
    }

    static func draw(_ string: String, size: CGFloat, color: UIColor, at point: CGPoint, alignment: Alignment, in rules: TemplateRules) {
        guard let line = line(string, size: size, color: color)?.line else { return }
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let x = alignment == .right ? point.x - width : point.x
        guard CGRect(x: x, y: point.y - size, width: width, height: size * 1.3).intersects(rules.visible) else { return }
        let ctx = rules.ctx
        ctx.saveGState()
        let matrix = ctx.textMatrix
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x, y: point.y)
        CTLineDraw(line, ctx)
        ctx.textMatrix = matrix
        ctx.restoreGState()
    }

    private static func line(_ string: String, size: CGFloat, color: UIColor) -> SharedLine? {
        let components = color.cgColor.components?.map { String(format: "%.3f", $0) }.joined(separator: ",") ?? ""
        return lines.value("\(string)|\(size)|\(components)") {
            guard let base = CTFontCreateUIFontForLanguage(.system, size, nil) else { return nil }
            let descriptor = CTFontDescriptorCreateCopyWithFeature(CTFontCopyFontDescriptor(base), NSNumber(value: kNumberSpacingType),
                                                                   NSNumber(value: kMonospacedNumbersSelector))
            let font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
            let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                             NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor]
            return SharedLine(line: CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes)))
        }
    }
}
