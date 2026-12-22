import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// The production layout is platform-independent. These are only the two
// notebook dependencies that its layout calculation reads.
struct NotebookPage {
    var size: CGSize
    var isBoard = false
}

enum Whiteboard {
    static let size = CGSize(width: 10_000, height: 10_000)
    static let sheet = CGSize(width: 612, height: 792)
    static let shownSize = CGSize(width: 400, height: 300)
}

@main struct OwlWorkspaceTests {
    static func main() {
        let a = NotebookPage(size: CGSize(width: 612, height: 792))
        let paper = CGRect(origin: .zero, size: a.size)
        func extent(_ content: CGRect?) -> CGRect {
            PageStackLayout.exportBounds(paper: a.size, content: content)
        }
        precondition(extent(nil) == paper)
        precondition(extent(CGRect(x: 0, y: 1, width: 10, height: 20)) == paper)
        precondition(extent(CGRect(x: -10.2, y: -3.1, width: 2, height: 1)) ==
                     CGRect(x: -11, y: -4, width: 623, height: 796))
        precondition(extent(CGRect(x: 610, y: 790, width: 42, height: 12.25)) ==
                     CGRect(x: 0, y: 0, width: 652, height: 803))
        precondition(extent(.null) == paper)
        let b = NotebookPage(size: CGSize(width: 400, height: 660))
        let card = NotebookPage(size: Whiteboard.size, isBoard: true)
        let pages = [a, b, card]
        for layout in [PageStackLayout(pages: pages), PageStackLayout(pages: pages, single: 1), PageStackLayout(pages: pages, solo: 2)] {
            for index in pages.indices where layout.isLaidOut(index, in: pages) {
                let physical = layout.frames[index], world = layout.workspaces[index], local = layout.localWorkspace(index)
                precondition(physical.size == pages[index].size && world.contains(physical))
                precondition(local.size == world.size)
                precondition(local.origin == CGPoint(x: world.minX - physical.minX, y: world.minY - physical.minY))
                // Same saved paper coordinate for physically identical ink
                // regardless of page stack, narrower page, or zoom.
                for point in [CGPoint.zero, CGPoint(x: 22.25, y: 98.5), CGPoint(x: local.minX + 10, y: local.minY + 10)] {
                    for s in [0.25, 1, 3, 5] as [CGFloat] {
                        let native = CGPoint(x: (point.x - local.minX) * s, y: (point.y - local.minY) * s)
                        let stack = CGPoint(x: world.minX * s + native.x, y: world.minY * s + native.y)
                        precondition(abs(stack.x / s - physical.minX - point.x) < 1e-9)
                        precondition(abs(stack.y / s - physical.minY - point.y) < 1e-9)
                    }
                }
                if !pages[index].isBoard {
                    precondition(local.minX <= -PageStackLayout.side && local.minY == -PageStackLayout.aboveBelow)
                    precondition(local.maxY >= physical.height + PageStackLayout.aboveBelow)
                }
                // Ownership follows the paper, not the workspace's reach across the gap.
                precondition(layout.pageIndex(atY: physical.minY + 1) == index)
                precondition(layout.pageIndex(atY: physical.maxY - 1) == index)
            }
        }
        let stack = PageStackLayout(pages: pages)
        // Papers stack a small gap apart, board card included, while the workspaces still reach
        // aboveBelow past each paper and so overlap the neighbours.
        precondition(stack.frames[1].minY - stack.frames[0].maxY == PageStackLayout.pageGap)
        precondition(stack.frames[2].minY - stack.frames[1].maxY == PageStackLayout.pageGap)
        precondition(stack.workspaces[0].maxY > stack.frames[1].minY)
        precondition(stack.workspaces[1].minY < stack.frames[0].maxY)
        // The gap's midpoint divides ownership inside the overlap, on paper and beside it.
        let mid = stack.frames[0].maxY + PageStackLayout.pageGap / 2
        precondition(stack.pageIndex(atY: mid - 1) == 0 && stack.pageIndex(atY: mid + 1) == 1)
        precondition(stack.ownerIndex(at: CGPoint(x: stack.frames[1].midX, y: stack.frames[1].minY + 10)) == 1)
        precondition(stack.ownerIndex(at: CGPoint(x: stack.workspaces[0].minX + 1, y: mid - 1)) == 0)
        precondition(stack.ownerIndex(at: CGPoint(x: stack.workspaces[1].minX + 1, y: mid + 1)) == 1)
        precondition(stack.ownerIndex(at: CGPoint(x: stack.workspaces[0].minX - 1, y: mid)) == nil)
        // A stretch just inside the second paper still builds the first page, whose off-paper ink
        // beside that paper may show.
        precondition(stack.range(from: stack.frames[1].minY + 1, to: stack.frames[1].minY + 3) == (0...1))
        precondition(!stack.isLaidOut(2, in: pages))
        print("Workspace: paper/board separation, stacked ownership and geometry round trips passed")
    }
}
