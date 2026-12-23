import Foundation

@main
struct TreeTests {
    static func main() {
        let a = UUID(), b = UUID(), b2 = UUID(), b3 = UUID(), c = UUID(), x = UUID()
        let tree = OwlSubdocumentTree([
            .init(id: a, parent: nil, group: nil),
            .init(id: b, parent: a, group: b),
            .init(id: x, parent: nil, group: nil),
            .init(id: b2, parent: a, group: b),
            .init(id: c, parent: b2, group: c),
            .init(id: b3, parent: a, group: b)
        ])
        precondition(tree.siblings(b2) == [1, 3, 5])
        precondition(tree.target(b, last: [b: b2], follow: true) == 3)
        precondition(tree.target(b, last: [b: b2], follow: false) == 1)
        precondition(tree.target(b, last: [b: c], follow: true) == 1)
        precondition(tree.target(b2, last: [b: UUID()], follow: true) == 3)
        precondition(tree.allows(parent: b2, child: c, route: [b]))
        precondition(!tree.allows(parent: c, child: b3, route: []))
        precondition(!tree.allows(parent: b2, child: b, route: []))
        precondition(!tree.allows(parent: x, child: b2, route: [b, c]))
        precondition(tree.removal([b, b2])?.redirects == [b: b3, b2: b3])
        precondition(tree.removal([b, b2])?.parents[c] == b3)
        precondition(tree.removal([b3])?.redirects[b3] == b2)
        precondition(tree.removal([b, b2, b3]) == nil)
        precondition(tree.removal([b], whole: b) == nil)
        precondition(tree.removal([b, b2, b3], whole: b)?.parents[c] == a)
        precondition(tree.removal([a])?.parents[b] == x)
        precondition(tree.removal([a, x]) == nil)
        let cycle = OwlSubdocumentTree([.init(id: b, parent: b2, group: b),
                                        .init(id: b2, parent: b, group: b2),
                                        .init(id: c, parent: x, group: c)])
        precondition(!cycle.allows(parent: b, child: c, route: []))
        precondition(tree.forbiddenSubpageTargets(from: a) == [a])
        precondition(tree.forbiddenSubpageTargets(from: b2) == [a, b, b2, b3])
        precondition(tree.forbiddenSubpageTargets(from: c) == [a, b, b2, b3, c])
        print("Nested document routing, last-viewed targets, deletion and cycle tests passed")
    }
}
