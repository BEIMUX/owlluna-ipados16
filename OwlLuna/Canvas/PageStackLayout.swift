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

    init(pages: [NotebookPage] = [], solo: Int? = nil, single: Int? = nil) {
        self.solo = solo.flatMap { pages.indices.contains($0) && pages[$0].isBoard ? $0 : nil }
        if let solo = self.solo {
            self.single = nil
            frames = pages.indices.map { $0 == solo ? CGRect(origin: .zero, size: Whiteboard.size) : .zero }
            workspaces = frames
            size = Whiteboard.size
            return
        }
        self.single = single.flatMap { pages.indices.contains($0) ? $0 : nil }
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
        var low = 0, high = frames.count - 1
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].maxY + Self.pageGap / 2 < y { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// The page that owns a point of the stack, or nil where no workspace reaches. In the overlap the gap's
    /// midpoint decides, so a point on the next paper is that page's even inside this page's workspace.
    func ownerIndex(at point: CGPoint) -> Int? {
        if let alone { return workspaces[alone].contains(point) ? alone : nil }
        guard !frames.isEmpty else { return nil }
        let index = pageIndex(atY: point.y)
        return workspaces[index].contains(point) ? index : nil
    }

    /// The pages whose workspace meets the stretch from `top` to `bottom`, so off-paper ink beside a paper
    /// just out of sight is still built. Wider than the pages that own the stretch, by the overlap.
    func range(from top: CGFloat, to bottom: CGFloat) -> ClosedRange<Int>? {
        if let alone { return alone...alone }
        guard !frames.isEmpty else { return nil }
        var first = pageIndex(atY: top)
        while first > 0, workspaces[first - 1].maxY > top { first -= 1 }
        var last = max(first, pageIndex(atY: bottom))
        while last + 1 < workspaces.count, workspaces[last + 1].minY <= bottom { last += 1 }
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
