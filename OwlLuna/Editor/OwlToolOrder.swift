import Foundation

enum OwlToolOrder {
    /// Same move semantics as a native List: its insertion offset is
    /// expressed in the original array, before the picked rows are removed.
    static func moving<Element>(_ items: [Element], from offsets: IndexSet, to insertion: Int) -> [Element] {
        guard (0...items.count).contains(insertion),
              !offsets.isEmpty,
              offsets.allSatisfy({ items.indices.contains($0) }) else { return items }
        let moved = offsets.map { items[$0] }
        var result = items.enumerated().compactMap { offsets.contains($0.offset) ? nil : $0.element }
        let target = insertion - offsets.filter { $0 < insertion }.count
        result.insert(contentsOf: moved, at: target)
        return result
    }
}
