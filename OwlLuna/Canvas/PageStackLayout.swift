import Foundation
import CoreGraphics

/// Page frames in page points, stacked vertically and centred on the widest page. A whiteboard has no size to
/// stack: among the pages it is a card, and once opened it is laid out alone, with every other page put away.
/// In single flow one page is laid out alone the same way, and the others wait their turn.
///
/// The papers themselves stack `pageGap` apart, as they did before there was a workspace round them (the old
/// stack's only spacing was `margin`, 16). The workspace still reaches `aboveBelow` past the paper at each end,
/// so in continuous flow neighbouring workspaces overlap: the off-paper room is not paid for with a 256-point
/// chasm between papers (120 + 16 + 120). Which page owns a point in the overlap is settled by the midpoint of
/// the gap between the papers, in `pageIndex(atY:)` and `ownerIndex(at:)`; the workspace remains the extent a
/// page's ink and objects may occupy and be drawn in, unchanged in single flow.
struct PageStackLayout {
    /// How the papers run (B06): down the stack, across in one row, or in
    /// facing pairs (cover single when asked) with rows down the stack.
    enum Flow: Equatable { case vertical, horizontal, spread }

    /// Enlarge a paper only on the sides actually used. Snap outwards to
    /// whole points so fractional strokes at a boundary survive rasterisation.
    static func exportBounds(paper: CGSize, content: CGRect?) -> CGRect {
        let sheet = CGRect(origin: .zero, size: paper)
        guard let content, !content.isEmpty, !content.isNull,
              [content.minX, content.minY, content.maxX, content.maxY].allSatisfy(\.isFinite),
              !sheet.contains(content) else { return sheet }
        return sheet.union(content.integral)
    }

    static let margin: CGFloat = 16
    static let side: CGFloat = 320
    static let aboveBelow: CGFloat = 120
    /// Paper to paper in the stack.
    static let pageGap: CGFloat = 8

    private(set) var frames: [CGRect] = []
    /// Editable workspace in stack points. `frames` always refers to the physical
    /// paper, including PDF backgrounds and saved page-local coordinates.
    private(set) var workspaces: [CGRect] = []
    private(set) var size = CGSize(width: 1, height: 1)
    /// The whiteboard that is open, in place of the stack.
    let solo: Int?
    /// The page shown on its own in single flow, when no whiteboard is open.
    let single: Int?
    let flow: Flow
    /// The width a fit-to-width zoom should frame: the whole stack across
    /// in vertical flow, one paper (plus its side room) in horizontal, one
    /// facing row in spread — never the whole row of papers.
    private(set) var fitWidth: CGFloat = 1

    init(pages: [NotebookPage] = [], solo: Int? = nil, single: Int? = nil,
         flow: Flow = .vertical, coverSingle: Bool = true) {
        self.flow = flow
        self.solo = solo.flatMap { pages.indices.contains($0) && pages[$0].isBoard ? $0 : nil }
        if let solo = self.solo {
            self.single = nil
            frames = pages.indices.map { $0 == solo ? CGRect(origin: .zero, size: Whiteboard.size) : .zero }
            workspaces = frames
            size = Whiteboard.size
            fitWidth = size.width
            return
        }
        self.single = single.flatMap { pages.indices.contains($0) ? $0 : nil }
        if self.single == nil, flow != .vertical, !pages.isEmpty {
            let built = flow == .horizontal
                ? Self.horizontal(pages: pages)
                : Self.spread(pages: pages, coverSingle: coverSingle)
            frames = built.frames
            workspaces = built.workspaces
            size = built.size
            fitWidth = built.fitWidth
            return
        }
        let shown = self.single.map { [pages[$0]] } ?? pages
        let sheet = Self.sheetWidth(shown)
        let width = sheet + (Self.margin + Self.side) * 2
        // The first paper sits where it always did, a workspace's reach below the top margin (a board card,
        // which has no workspace of its own, at the margin itself); each next paper follows `pageGap` below
        // the one before, however far their workspaces reach into one another.
        var y: CGFloat?
        var shownWorkspaces: [CGRect] = []
        let stacked = shown.map { page -> CGRect in
            let size = page.isBoard ? CGSize(width: sheet, height: (sheet * Whiteboard.shownSize.height / Whiteboard.shownSize.width).rounded()) : page.size
            let top = y ?? (page.isBoard ? Self.margin : Self.margin + Self.aboveBelow)
            let paper = CGRect(x: ((width - size.width) / 2).rounded(), y: top, width: size.width, height: size.height)
            let work = page.isBoard ? paper : CGRect(x: Self.margin, y: top - Self.aboveBelow, width: width - Self.margin * 2, height: size.height + 2 * Self.aboveBelow)
            shownWorkspaces.append(work)
            y = paper.maxY + Self.pageGap
            return paper
        }
        frames = self.single.map { single in pages.indices.map { $0 == single ? stacked[0] : .zero } } ?? stacked
        workspaces = self.single.map { single in pages.indices.map { $0 == single ? shownWorkspaces[0] : .zero } } ?? shownWorkspaces
        let bottom = shownWorkspaces.map(\.maxY).max() ?? 0
        size = CGSize(width: width, height: max(bottom + Self.margin, 1))
        fitWidth = width
    }

    private static func paperSize(_ page: NotebookPage, sheet: CGFloat) -> CGSize {
        page.isBoard
            ? CGSize(width: sheet, height: (sheet * Whiteboard.shownSize.height / Whiteboard.shownSize.width).rounded())
            : page.size
    }

    /// Papers in one row, left to right. Each workspace keeps the full
    /// off-paper reach above and below, but sideways only half the gap
    /// toward a neighbour (the full side room at the row's two ends), so a
    /// touch beside one paper is never claimed by the next.
    private static func horizontal(pages: [NotebookPage])
        -> (frames: [CGRect], workspaces: [CGRect], size: CGSize, fitWidth: CGFloat) {
        let sheet = sheetWidth(pages)
        var frames: [CGRect] = []
        var workspaces: [CGRect] = []
        var x = margin + side
        var tallest: CGFloat = 0
        for (index, page) in pages.enumerated() {
            let size = paperSize(page, sheet: sheet)
            let top = page.isBoard ? margin : margin + aboveBelow
            let paper = CGRect(x: x, y: top, width: size.width, height: size.height)
            let leftReach = index == 0 ? side : pageGap / 2
            let rightReach = index == pages.count - 1 ? side : pageGap / 2
            let work = page.isBoard ? paper : CGRect(
                x: paper.minX - leftReach, y: top - aboveBelow,
                width: size.width + leftReach + rightReach,
                height: size.height + 2 * aboveBelow)
            frames.append(paper)
            workspaces.append(work)
            tallest = max(tallest, work.maxY)
            x = paper.maxX + pageGap
        }
        let width = (workspaces.map(\.maxX).max() ?? 0) + margin
        return (frames, workspaces,
                CGSize(width: max(width, 1), height: max(tallest + margin, 1)),
                sheet + (margin + side) * 2)
    }

    /// Facing pairs in rows down the stack (cover single when asked).
    /// A lone cover centres on the row; a pair sits side by side with the
    /// gap between. Workspaces keep their above/below reach but only half
    /// the gap toward the facing page, so the pair never fights for a touch.
    private static func spread(pages: [NotebookPage], coverSingle: Bool)
        -> (frames: [CGRect], workspaces: [CGRect], size: CGSize, fitWidth: CGFloat) {
        let sheet = sheetWidth(pages)
        let rows = OwlReadingFlow.spreads(pageCount: pages.count, coverSingle: coverSingle)
        let rowWidth = sheet * 2 + pageGap
        let width = rowWidth + (margin + side) * 2
        var frames = [CGRect](repeating: .zero, count: pages.count)
        var workspaces = [CGRect](repeating: .zero, count: pages.count)
        var y: CGFloat?
        for row in rows {
            let sizes = row.map { paperSize(pages[$0], sheet: sheet) }
            let rowPaperWidth = sizes.map(\.width).reduce(0, +) + pageGap * CGFloat(max(row.count - 1, 0))
            var x = ((width - rowPaperWidth) / 2).rounded()
            let rowTop = y ?? (margin + aboveBelow)
            var rowBottom = rowTop
            for (position, index) in row.enumerated() {
                let page = pages[index]
                let size = sizes[position]
                let top = page.isBoard ? max(margin, rowTop - aboveBelow) : rowTop
                let paper = CGRect(x: x, y: top, width: size.width, height: size.height)
                let leftReach = position == 0 ? side : pageGap / 2
                let rightReach = position == row.count - 1 ? side : pageGap / 2
                let work = page.isBoard ? paper : CGRect(
                    x: paper.minX - leftReach, y: top - aboveBelow,
                    width: size.width + leftReach + rightReach,
                    height: size.height + 2 * aboveBelow)
                frames[index] = paper
                workspaces[index] = work
                rowBottom = max(rowBottom, paper.maxY)
                x = paper.maxX + pageGap
            }
            y = rowBottom + pageGap
        }
        let bottom = workspaces.map(\.maxY).max() ?? 0
        return (frames, workspaces,
                CGSize(width: width, height: max(bottom + margin, 1)), width)
    }

    /// The widest page that has a width; a whiteboard counts as a Letter page when there is none.
    static func sheetWidth(_ pages: [NotebookPage]) -> CGFloat {
        pages.lazy.filter { !$0.isBoard }.map(\.size.width).max() ?? Whiteboard.sheet.width
    }

    /// The page laid out in place of the stack, if one is.
    var alone: Int? { solo ?? single }

    /// How far above a paper's top a scroll to that page stops: half the gap, so the page before ends exactly
    /// at the bar. A page on its own keeps the old half-margin.
    var pageTopInset: CGFloat { alone == nil ? Self.pageGap / 2 : Self.margin / 2 }

    /// Whether the page is on show at its own size: the open whiteboard, or any page but a whiteboard in the stack
    /// or on its own.
    func isLaidOut(_ index: Int, in pages: [NotebookPage]) -> Bool {
        guard pages.indices.contains(index), frames.indices.contains(index) else { return false }
        if let solo { return solo == index }
        return (single.map { $0 == index } ?? true) && !pages[index].isBoard
    }

    /// The page at `y`: the papers divide the stack between them at the midpoint of the gap, however far the
    /// workspaces reach across it.
    func pageIndex(atY y: CGFloat) -> Int {
        if let alone { return alone }
        guard !frames.isEmpty else { return 0 }
        if flow == .spread {
            // Facing pages may differ in height, so rows are not strictly
            // ordered by maxY; a short linear walk is exact.
            var best = 0
            for index in frames.indices where frames[index].minY - Self.pageGap / 2 <= y {
                if frames[index].minY >= frames[best].minY { best = index }
            }
            return best
        }
        var low = 0, high = frames.count - 1
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].maxY + Self.pageGap / 2 < y { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// The page at `x` in horizontal flow: papers divide the row at the
    /// midpoint of the gap, as they do down the stack.
    func pageIndex(atX x: CGFloat) -> Int {
        if let alone { return alone }
        guard !frames.isEmpty else { return 0 }
        var low = 0, high = frames.count - 1
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].maxX + Self.pageGap / 2 < x { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// The page that owns a point of the stack, or nil where no workspace reaches. In the overlap the gap's
    /// midpoint decides, so a point on the next paper is that page's even inside this page's workspace.
    func ownerIndex(at point: CGPoint) -> Int? {
        if let alone { return workspaces[alone].contains(point) ? alone : nil }
        guard !frames.isEmpty else { return nil }
        if flow == .horizontal {
            let index = pageIndex(atX: point.x)
            return workspaces[index].contains(point) ? index : nil
        }
        if flow == .spread {
            // Either facing page may own the point; the workspace that
            // contains it decides (they meet at the gap's midpoint).
            let near = pageIndex(atY: point.y)
            for index in [near - 1, near, near + 1] where frames.indices.contains(index) {
                if workspaces[index].contains(point) { return index }
            }
            return nil
        }
        let index = pageIndex(atY: point.y)
        return workspaces[index].contains(point) ? index : nil
    }

    /// The pages whose workspace meets the stretch from `top` to `bottom`, so off-paper ink beside a paper
    /// just out of sight is still built. Wider than the pages that own the stretch, by the overlap.
    func range(from top: CGFloat, to bottom: CGFloat) -> ClosedRange<Int>? {
        if let alone { return alone...alone }
        guard !frames.isEmpty else { return nil }
        if flow == .spread {
            let hits = workspaces.indices.filter {
                workspaces[$0].maxY > top && workspaces[$0].minY <= bottom
            }
            guard let first = hits.first, let last = hits.last else {
                let near = pageIndex(atY: top)
                return near...near
            }
            return first...last
        }
        var first = pageIndex(atY: top)
        while first > 0, workspaces[first - 1].maxY > top { first -= 1 }
        var last = max(first, pageIndex(atY: bottom))
        while last + 1 < workspaces.count, workspaces[last + 1].minY <= bottom { last += 1 }
        return first...last
    }

    /// The pages whose workspace meets the stretch from `left` to `right`
    /// in horizontal flow.
    func rangeX(from left: CGFloat, to right: CGFloat) -> ClosedRange<Int>? {
        if let alone { return alone...alone }
        guard !frames.isEmpty else { return nil }
        var first = pageIndex(atX: left)
        while first > 0, workspaces[first - 1].maxX > left { first -= 1 }
        var last = max(first, pageIndex(atX: right))
        while last + 1 < workspaces.count, workspaces[last + 1].minX <= right { last += 1 }
        return first...last
    }

    func localWorkspace(_ index: Int) -> CGRect {
        guard frames.indices.contains(index) else { return .zero }
        let paper = frames[index]
        return workspaces[index].offsetBy(dx: -paper.minX, dy: -paper.minY)
    }
}

extension CGRect {
    /// The rectangle with its origin and size multiplied by `scale`.
    func scaled(by scale: CGFloat) -> CGRect {
        return CGRect(x: self.minX * scale, y: self.minY * scale,
                      width: self.width * scale, height: self.height * scale)
    }
}

enum OwlReadingFlow {
    static let minimumZoom: CGFloat = 0.05   // 5%
    static let maximumZoom: CGFloat = 64     // 6400%

    static func clampedZoom(_ zoom: CGFloat) -> CGFloat {
        min(max(zoom, minimumZoom), maximumZoom)
    }

    /// Page indices grouped for spread reading: cover single, then
    /// pairs; without cover-single, plain pairs from the first page.
    static func spreads(pageCount: Int, coverSingle: Bool) -> [[Int]] {
        guard pageCount > 0 else { return [] }
        var result: [[Int]] = []
        var index = 0
        if coverSingle {
            result.append([0])
            index = 1
        }
        while index < pageCount {
            if index + 1 < pageCount {
                result.append([index, index + 1])
                index += 2
            } else {
                result.append([index])
                index += 1
            }
        }
        return result
    }
}
