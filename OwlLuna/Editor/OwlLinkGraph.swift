import Foundation

/// Per-window/session link return stack (spec E07).
/// Isolated per `EditorSession` so split-screen windows of the same notebook
/// never overwrite each other's back history, and deleted pages are skipped
/// cleanly instead of stranding older valid return points.
struct OwlSessionLinkStack: Equatable, Sendable {
    private(set) var pages: [UUID] = []
    private(set) var forwardPages: [UUID] = []

    var depth: Int { pages.count }
    var isEmpty: Bool { pages.isEmpty }
    var canForward: Bool { !forwardPages.isEmpty }

    mutating func push(_ pageID: UUID) {
        forwardPages.removeAll()
        if pages.last == pageID { return }
        pages.append(pageID)
        if pages.count > 64 { pages.removeFirst(pages.count - 64) }
    }

    mutating func popValid(existing: Set<UUID>, current: UUID? = nil) -> UUID? {
        while let candidate = pages.popLast() {
            if existing.contains(candidate) {
                if let current, forwardPages.last != current {
                    forwardPages.append(current)
                    if forwardPages.count > 64 { forwardPages.removeFirst(forwardPages.count - 64) }
                }
                return candidate
            }
        }
        return nil
    }

    mutating func popForwardValid(existing: Set<UUID>, current: UUID? = nil) -> UUID? {
        while let candidate = forwardPages.popLast() {
            if existing.contains(candidate) {
                if let current, pages.last != current {
                    pages.append(current)
                    if pages.count > 64 { pages.removeFirst(pages.count - 64) }
                }
                return candidate
            }
        }
        return nil
    }
}

/// Pure Foundation relation network builder (spec E08).
/// Combines visible page links, subdocument entries, penetration windows,
/// backlinks and cross-notebook references with cycle protection and node caps.
enum OwlRelationGraph {
    struct PageSummary: Equatable, Sendable {
        var id: UUID
        var title: String
        var preview: String
        var outgoingPages: [UUID]
        var crossNotebookNames: [String]
    }

    struct Node: Identifiable, Equatable, Sendable {
        var id: UUID
        var title: String
        var depth: Int
        var preview: String
        var isBacklink: Bool
        var isCrossNotebook: Bool
    }

    static func build(
        startID: UUID,
        pages: [PageSummary],
        depth: Int,
        includeBacklinks: Bool,
        includeCross: Bool,
        limit: Int
    ) -> (nodes: [Node], truncated: Bool) {
        let byID = Dictionary(pages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let start = byID[startID] else { return ([], false) }
        let cap = max(limit, 1)

        var forward: [UUID: [UUID]] = [:]
        var reverse: [UUID: [UUID]] = [:]
        var cross: [UUID: [String]] = [:]
        for page in pages {
            var seenOut: Set<UUID> = []
            for target in page.outgoingPages where target != page.id && seenOut.insert(target).inserted {
                forward[page.id, default: []].append(target)
                reverse[target, default: []].append(page.id)
            }
            if !page.crossNotebookNames.isEmpty {
                var seenCross: Set<String> = []
                cross[page.id] = page.crossNotebookNames.filter { seenCross.insert($0).inserted }
            }
        }

        var visited: Set<UUID> = [start.id]
        var nodes = [Node(id: start.id, title: start.title, depth: 0,
                          preview: start.preview, isBacklink: false, isCrossNotebook: false)]
        var frontier = [start.id]
        var truncated = false

        for level in 1...max(depth, 1) {
            var next: [UUID] = []
            for pageID in frontier {
                let targets = forward[pageID] ?? []
                let targetSet = Set(targets)
                let backTargets = includeBacklinks ? (reverse[pageID] ?? []) : []
                for target in targets + backTargets {
                    guard !visited.contains(target), let page = byID[target] else { continue }
                    if nodes.count >= cap { truncated = true; continue }
                    visited.insert(target)
                    next.append(target)
                    nodes.append(Node(
                        id: target,
                        title: page.title,
                        depth: level,
                        preview: page.preview,
                        isBacklink: !targetSet.contains(target),
                        isCrossNotebook: false))
                }
                if includeCross {
                    for name in cross[pageID] ?? [] {
                        if nodes.count >= cap { truncated = true; continue }
                        nodes.append(Node(
                            id: UUID(),
                            title: name,
                            depth: level,
                            preview: "跨本链接",
                            isBacklink: false,
                            isCrossNotebook: true))
                    }
                }
            }
            frontier = next
            if frontier.isEmpty { break }
        }
        return (nodes, truncated)
    }
}
