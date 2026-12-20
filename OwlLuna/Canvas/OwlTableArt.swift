import UIKit

/// How a table and a sub-page preview are drawn on the page, in the editor and in exports.
/// Thread-safe; draws in a y-down context, in the printed colours the link tabs use.
enum OwlTableArt {
    /// The size a new table is placed at.
    static func size(rows: Int, cols: Int) -> CGSize {
        CGSize(width: max(160, CGFloat(cols) * 96), height: max(72, CGFloat(rows) * 36))
    }

    static func draw(_ table: OwlTable, in ctx: CGContext, rect: CGRect) {
        guard rect.width > 4, rect.height > 4 else { return }
        let unit = rect.height / max(CGFloat(table.rows) * 36, 1)
        let cellWidth = rect.width / CGFloat(table.cols)
        let cellHeight = rect.height / CGFloat(table.rows)
        ctx.saveGState()
        let plate = CGPath(roundedRect: rect.insetBy(dx: unit / 2, dy: unit / 2),
                           cornerWidth: 6 * unit, cornerHeight: 6 * unit, transform: nil)
        ctx.addPath(plate)
        ctx.clip()
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(rect)
        if table.headerRow {
            ctx.setFillColor(ArtPalette.mustard.withAlphaComponent(0.35).cgColor)
            ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: cellHeight))
        }
        // Alternating row wash, so a wide table stays readable across.
        ctx.setFillColor(ArtPalette.cream.withAlphaComponent(0.55).cgColor)
        for row in 0..<table.rows where row % 2 == 1 && !(table.headerRow && row == 0) {
            ctx.fill(CGRect(x: rect.minX, y: rect.minY + CGFloat(row) * cellHeight,
                            width: rect.width, height: cellHeight))
        }
        ctx.setStrokeColor(ArtPalette.ink.withAlphaComponent(0.35).cgColor)
        ctx.setLineWidth(max(unit, 0.5))
        for col in 1..<table.cols {
            let x = rect.minX + CGFloat(col) * cellWidth
            ctx.move(to: CGPoint(x: x, y: rect.minY))
            ctx.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        for row in 1..<table.rows {
            let y = rect.minY + CGFloat(row) * cellHeight
            ctx.move(to: CGPoint(x: rect.minX, y: y))
            ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        ctx.strokePath()

        let fontSize = min(max(cellHeight * 0.42, 8 * unit), 15 * max(unit, 0.6))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        UIGraphicsPushContext(ctx)
        for row in 0..<table.rows {
            for col in 0..<table.cols {
                let text = table.cell(row: row, col: col)
                guard !text.isEmpty else { continue }
                let header = table.headerRow && row == 0
                let string = NSAttributedString(string: text, attributes: [
                    .font: UIFont.systemFont(ofSize: fontSize, weight: header ? .semibold : .regular),
                    .foregroundColor: ArtPalette.ink,
                    .paragraphStyle: paragraph,
                ])
                let cell = CGRect(x: rect.minX + CGFloat(col) * cellWidth + 6 * unit,
                                  y: rect.minY + CGFloat(row) * cellHeight,
                                  width: max(cellWidth - 12 * unit, 1), height: cellHeight)
                let line = string.size().height
                string.draw(with: CGRect(x: cell.minX, y: cell.minY + (cellHeight - line) / 2,
                                         width: cell.width, height: line),
                            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            }
        }
        UIGraphicsPopContext()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(plate)
        ctx.setStrokeColor(ArtPalette.ink.withAlphaComponent(0.45).cgColor)
        ctx.setLineWidth(max(unit, 0.5))
        ctx.strokePath()
        ctx.restoreGState()
    }
}

/// The card a sub-page shows in its parent page: a small page with its name on it.
/// Double-tapping it drills in; the name is the child's, kept on the preview.
enum OwlSubpageArt {
    static let defaultSize = CGSize(width: 180, height: 240)

    static func draw(title: String, resolved: Bool, in ctx: CGContext, rect: CGRect) {
        guard rect.width > 8, rect.height > 8 else { return }
        let unit = rect.width / defaultSize.width
        ctx.saveGState()
        // The page behind, offset, so the card reads as a page inside the page.
        let behind = CGPath(roundedRect: rect.offsetBy(dx: 6 * unit, dy: 6 * unit).insetBy(dx: unit / 2, dy: unit / 2),
                            cornerWidth: 8 * unit, cornerHeight: 8 * unit, transform: nil)
        ctx.addPath(behind)
        ctx.setFillColor(ArtPalette.cream.cgColor)
        ctx.fillPath()
        ctx.addPath(behind)
        ctx.setStrokeColor(ArtPalette.ink.withAlphaComponent(0.3).cgColor)
        ctx.setLineWidth(max(unit, 0.5))
        ctx.strokePath()

        let plate = CGPath(roundedRect: rect.insetBy(dx: unit / 2, dy: unit / 2),
                           cornerWidth: 8 * unit, cornerHeight: 8 * unit, transform: nil)
        ctx.addPath(plate)
        ctx.clip()
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(rect)
        let band = min(rect.height * 0.22, 44 * max(unit, 0.5))
        ctx.setFillColor((resolved ? ArtPalette.mustard : ArtPalette.ink.withAlphaComponent(0.25))
            .withAlphaComponent(0.45).cgColor)
        ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: band))

        // Ruled lines under the band: a page waiting to be written on.
        ctx.setStrokeColor(ArtPalette.ink.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(max(unit, 0.5))
        var y = rect.minY + band + 22 * unit
        while y < rect.maxY - 14 * unit {
            ctx.move(to: CGPoint(x: rect.minX + 14 * unit, y: y))
            ctx.addLine(to: CGPoint(x: rect.maxX - 14 * unit, y: y))
            y += 22 * unit
        }
        ctx.strokePath()

        let name = title.isEmpty ? String(localized: "子页面") : title
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let string = NSAttributedString(string: name, attributes: [
            .font: UIFont.systemFont(ofSize: max(14 * unit, 8), weight: .semibold),
            .foregroundColor: ArtPalette.ink,
            .paragraphStyle: paragraph,
        ])
        let hint = NSAttributedString(string: resolved ? String(localized: "双击进入") : String(localized: "子页面已删除"),
                                      attributes: [
                                        .font: UIFont.systemFont(ofSize: max(11 * unit, 7), weight: .regular),
                                        .foregroundColor: ArtPalette.ink.withAlphaComponent(0.55),
                                        .paragraphStyle: paragraph,
                                      ])
        UIGraphicsPushContext(ctx)
        let nameHeight = string.size().height
        string.draw(with: CGRect(x: rect.minX + 12 * unit, y: rect.minY + (band - nameHeight) / 2,
                                 width: max(rect.width - 24 * unit, 1), height: nameHeight),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        let hintHeight = hint.size().height
        hint.draw(with: CGRect(x: rect.minX + 12 * unit, y: rect.maxY - hintHeight - 8 * unit,
                               width: max(rect.width - 24 * unit, 1), height: hintHeight),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        UIGraphicsPopContext()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(plate)
        ctx.setStrokeColor(ArtPalette.ink.withAlphaComponent(0.45).cgColor)
        ctx.setLineWidth(max(unit, 0.5))
        ctx.strokePath()
        ctx.restoreGState()
    }
}
