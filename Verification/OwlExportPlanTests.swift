import Foundation

@main struct OwlExportPlanTests {
    static func main() {
        func indices(_ scope: OwlExportScope, picked: [Int] = [], annotations: [Int] = []) -> [Int] {
            scope.indices(count: 5, current: 3, picked: picked, annotated: annotations)
        }
        precondition(indices(.current) == [3])
        precondition(indices(.all) == Array(0..<5))
        precondition(indices(.selected).isEmpty && indices(.annotated).isEmpty)
        precondition(indices(.selected, picked: [3, 1, 1, -1, 9]) == [3, 1])
        precondition(indices(.annotated, picked: [2], annotations: [4, 0]) == [4, 0])
        precondition(OwlExportScope.current.indices(count: 3, current: nil, picked: [], annotated: []).isEmpty)
        precondition(OwlExportNaming.title(" .\n.. ", fallback: "笔记") == "笔记")
        precondition(OwlExportNaming.title("  课堂\n手写 ", fallback: "") == "课堂 手写")
        var order = OwlExportPageOrder()
        order.update([4])
        order.update([1, 4])
        let saved = OwlExportSelectionSnapshot(scope: .selected, range: 1...4, order: order)
        order.update([3])
        precondition(order.picked == [3])
        order = saved.order
        precondition(saved.range == 1...4)
        precondition(indices(saved.scope, picked: order.indices(inTapOrder: true)) == [4, 1])
        precondition(indices(saved.scope, picked: order.indices(inTapOrder: false)) == [1, 4])
        let paper = CGSize(width: 600, height: 800)
        for source in [paper, CGSize(width: 1200, height: 800), CGSize(width: 600, height: 1600)] {
            let fit = OwlPDFPlacement(content: source, fitTo: paper)
            let mapped = fit.map(CGRect(origin: .zero, size: source))
            precondition(mapped.midX == 300 && mapped.midY == 400)
            precondition(mapped.minX >= 0 && mapped.minY >= 0)
            precondition(mapped.maxX <= 600 && mapped.maxY <= 800)
            let box = CGRect(x: 5, y: 100, width: 10, height: 28)
            var flipped = box
            flipped.origin.y = source.height - box.maxY
            precondition(fit.map(flipped).minY == paper.height - fit.map(box).maxY)
            precondition(OwlPDFPlacement(content: source, fitTo: nil).map(box) == box)
        }
        print("PASS: export scopes, sparse selection, empty safeguards, file titles and fitted PDF hotspots")
    }
}
