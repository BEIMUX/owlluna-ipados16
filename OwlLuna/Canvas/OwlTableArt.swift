import UIKit

/// How a table and a sub-page preview are drawn on the page, in the editor and in exports.
/// Thread-safe; draws in a y-down context, in the printed colours the link tabs use.
enum OwlTableArt {
    /// The size a new table is placed at.
    static func size(rows: Int, cols: Int) -> CGSize {
        CGSize(width: max(160, CGFloat(cols) * 96), height: max(72, CGFloat(rows) * 36))
    }

    /// Draws the table with the look its panel set (border, fill, header and
    /// alternating rows, corner, shadow, alignment, merged cells), the same in
    /// the editor, thumbnails and exports. A table that never had a style set
    /// draws with the panel's defaults, which are the look it always had.
    static func draw(_ table: OwlTable, style: OwlTableStyle = OwlTableStyle(), in ctx: CGContext, rect: CGRect) {
        guard rect.width > 4, rect.height > 4 else { return }
        let unit = rect.height / max(CGFloat(table.rows) * 36, 1)
        // E03: dragged separators make uneven rows/columns; shares say how.
        let colEdges = table.colEdges.map { rect.minX + CGFloat($0) * rect.width }
        let rowEdges = table.rowEdges.map { rect.minY + CGFloat($0) * rect.height }
        let cellHeight = rect.height / CGFloat(table.rows)
        let line = UIColor(hexString: style.lineHex) ?? UIColor(hex: 0x1C2130)
        let fill = UIColor(hexString: style.fillHex) ?? .white
        let headerFill = UIColor(hexString: style.headerHex) ?? UIColor(hex: 0xF2C14E)
        let lineWidth = min(max(CGFloat(style.lineWidth) * unit, 0.5), min(rect.width, rect.height) / 4)
        let corner = min(max(CGFloat(style.cornerRadius) * unit, 0), min(rect.width, rect.height) / 2)
        let merges = sanitisedMerges(style, table: table)
        func merge(atRow row: Int, col: Int) -> (row: Int, col: Int, rowSpan: Int, colSpan: Int)? {
            merges.first { $0.row == row && $0.col == col }
        }
        func covered(row: Int, col: Int) -> Bool {
            merges.contains {
                row >= $0.row && row < $0.row + $0.rowSpan
                    && col >= $0.col && col < $0.col + $0.colSpan
                    && !(row == $0.row && col == $0.col)
            }
        }
        func cellRect(row: Int, col: Int) -> CGRect {
            let span = merge(atRow: row, col: col)
            let lastCol = min(col + (span?.colSpan ?? 1), table.cols)
            let lastRow = min(row + (span?.rowSpan ?? 1), table.rows)
            return CGRect(x: colEdges[col], y: rowEdges[row],
                          width: colEdges[lastCol] - colEdges[col],
                          height: rowEdges[lastRow] - rowEdges[row])
        }

        let plate = CGPath(roundedRect: rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2),
                           cornerWidth: corner, cornerHeight: corner, transform: nil)
        if style.shadow {
            // Offset plates rather than a context shadow, whose direction
            // flips with the tile and SVG contexts this is also drawn in.
            ctx.saveGState()
            for (drop, alpha) in [(4 * unit, CGFloat(0.08)), (2 * unit, CGFloat(0.14))] {
                ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
                                       .offsetBy(dx: 0, dy: drop),
                                   cornerWidth: corner, cornerHeight: corner, transform: nil))
                ctx.setFillColor(UIColor.black.withAlphaComponent(alpha).cgColor)
                ctx.fillPath()
            }
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.addPath(plate)
        ctx.clip()
        ctx.setFillColor(fill.cgColor)
        ctx.fill(rect)
        // Header and alternating-row washes, a merged region washed as one.
        for row in 0..<table.rows {
            for col in 0..<table.cols where !covered(row: row, col: col) {
                if table.headerRow, row == 0 {
                    ctx.setFillColor(headerFill.withAlphaComponent(0.55).cgColor)
                    ctx.fill(cellRect(row: row, col: col))
                } else if style.alternateRows, row % 2 == 1 {
                    // Cream over the fill, as the wash always was, so the
                    // alternation shows whatever colour the fill is.
                    ctx.setFillColor(ArtPalette.cream.withAlphaComponent(0.45).cgColor)
                    ctx.fill(cellRect(row: row, col: col))
                }
            }
        }
        // The grid, leaving out the edges a merged region spans across.
        ctx.setStrokeColor(line.cgColor)
        ctx.setLineWidth(lineWidth)
        for col in 1..<table.cols {
            let x = colEdges[col]
            for row in 0..<table.rows
            where !merges.contains(where: {
                row >= $0.row && row < $0.row + $0.rowSpan && col > $0.col && col < $0.col + $0.colSpan
            }) {
                ctx.move(to: CGPoint(x: x, y: rowEdges[row]))
                ctx.addLine(to: CGPoint(x: x, y: rowEdges[row + 1]))
            }
        }
        for row in 1..<table.rows {
            let y = rowEdges[row]
            for col in 0..<table.cols
            where !merges.contains(where: {
                col >= $0.col && col < $0.col + $0.colSpan && row > $0.row && row < $0.row + $0.rowSpan
            }) {
                ctx.move(to: CGPoint(x: colEdges[col], y: y))
                ctx.addLine(to: CGPoint(x: colEdges[col + 1], y: y))
            }
        }
        ctx.strokePath()

        let fontSize = min(max(CGFloat(style.fontSize) * unit, 6 * unit), cellHeight * 0.75)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.alignment = style.cellAlignment == "center" ? .center
            : style.cellAlignment == "trailing" ? .right : .left
        // Has text off: the cells keep their words but the table draws as a
        // plain grid (editor, thumbnails and exports alike).
        UIGraphicsPushContext(ctx)
        for row in 0..<table.rows where style.hasText {
            for col in 0..<table.cols where !covered(row: row, col: col) {
                let text = table.cell(row: row, col: col)
                guard !text.isEmpty else { continue }
                let header = table.headerRow && row == 0
                let string = NSAttributedString(string: text, attributes: [
                    .font: UIFont.systemFont(ofSize: fontSize, weight: header ? .semibold : .regular),
                    .foregroundColor: ArtPalette.ink,
                    .paragraphStyle: paragraph,
                ])
                let cell = cellRect(row: row, col: col).insetBy(dx: 6 * unit, dy: 0)
                guard cell.width > 1 else { continue }
                let lineHeight = string.size().height
                string.draw(with: CGRect(x: cell.minX, y: cell.minY + (cell.height - lineHeight) / 2,
                                         width: cell.width, height: lineHeight),
                            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            }
        }
        UIGraphicsPopContext()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(plate)
        ctx.setStrokeColor(line.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// The merges that fit this table: clamped to its edges, spans of one let
    /// go, and where two overlap the first one set wins.
    private static func sanitisedMerges(_ style: OwlTableStyle, table: OwlTable)
        -> [(row: Int, col: Int, rowSpan: Int, colSpan: Int)] {
        var kept: [(row: Int, col: Int, rowSpan: Int, colSpan: Int)] = []
        for merge in style.merges {
            guard (0..<table.rows).contains(merge.row), (0..<table.cols).contains(merge.col) else { continue }
            let rowSpan = min(max(merge.rowSpan, 1), table.rows - merge.row)
            let colSpan = min(max(merge.colSpan, 1), table.cols - merge.col)
            guard rowSpan > 1 || colSpan > 1 else { continue }
            let candidate = (row: merge.row, col: merge.col, rowSpan: rowSpan, colSpan: colSpan)
            let overlaps = kept.contains {
                candidate.row < $0.row + $0.rowSpan && $0.row < candidate.row + candidate.rowSpan
                    && candidate.col < $0.col + $0.colSpan && $0.col < candidate.col + candidate.colSpan
            }
            if !overlaps { kept.append(candidate) }
        }
        return kept
    }
}

/// The card a sub-page shows in its parent page: a small page with its name on it.
/// Double-tapping it drills in; the name is the child's, kept on the preview.
enum OwlSubpageArt {
    static let defaultSize = CGSize(width: 180, height: 240)

    /// E06 content preview: the child document's first lines and page
    /// count, registered by the editor whenever it can see the pages
    /// (the draw call itself only carries title/resolved, so the registry
    /// is keyed by the preview title; same-titled children share the
    /// latest registration).
    private static let lock = NSLock()
    private static var previews: [String: (lines: [String], pages: Int)] = [:]

    static func register(title: String, lines: [String], pages: Int) {
        lock.lock(); defer { lock.unlock() }
        previews[title] = (Array(lines.prefix(6)), pages)
    }

    static func preview(forTitle title: String) -> (lines: [String], pages: Int)? {
        lock.lock(); defer { lock.unlock() }
        return previews[title]
    }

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

        if let registered, !registered.lines.isEmpty {
            // The child document's own first lines, as a real preview.
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            UIGraphicsPushContext(ctx)
            var y = rect.minY + band + 8 * unit
            for line in registered.lines where y < rect.maxY - 30 * unit {
                NSAttributedString(string: line, attributes: [
                    .font: UIFont.systemFont(ofSize: max(11 * unit, 7)),
                    .foregroundColor: ArtPalette.ink.withAlphaComponent(0.8),
                    .paragraphStyle: paragraph,
                ]).draw(with: CGRect(x: rect.minX + 12 * unit, y: y,
                                     width: max(rect.width - 24 * unit, 1), height: 16 * unit),
                        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                y += 17 * unit
            }
            UIGraphicsPopContext()
        } else {
            // Ruled lines under the band: a page waiting to be written on.
            ctx.setStrokeColor(ArtPalette.ink.withAlphaComponent(0.18).cgColor)
            ctx.setLineWidth(max(unit, 0.5))
            var y = rect.minY + band + 22 * unit
            while y < rect.maxY - 14 * unit {
                ctx.move(to: CGPoint(x: rect.minX + 14 * unit, y: y))
                ctx.addLine(to: CGPoint(x: rect.maxX - 14 * unit, y: y))
                y += 22 * unit
            }
        }
        ctx.strokePath()

        let registered = preview(forTitle: title)
        let name = title.isEmpty ? String(localized: "子页面") : title
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let string = NSAttributedString(string: name, attributes: [
            .font: UIFont.systemFont(ofSize: max(14 * unit, 8), weight: .semibold),
            .foregroundColor: ArtPalette.ink,
            .paragraphStyle: paragraph,
        ])
        let hintText = !resolved ? String(localized: "子页面已删除")
            : registered.map { "共 \($0.pages) 页 · 双击进入" } ?? String(localized: "双击进入")
        let hint = NSAttributedString(string: hintText,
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
