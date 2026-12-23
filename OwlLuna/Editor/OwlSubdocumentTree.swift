import Foundation

/// Indices always belong to the original notebook. A document key can outlive
/// the first page that supplied it, and siblings need not be contiguous.
struct OwlSubdocumentTree {
    struct Page {
        let id: UUID
        let parent: UUID?
        let group: UUID?
    }

    let pages: [Page]
    private var indices: [UUID: Int] = [:]
    private var groups: [UUID: [Int]] = [:]

    init(_ pages: [Page]) {
        self.pages = pages
        for (index, page) in pages.enumerated() where indices[page.id] == nil {
            indices[page.id] = index
            if let group = page.group { groups[group, default: []].append(index) }
        }
    }

    func siblings(_ id: UUID) -> [Int] {
        guard let index = indices[id], let group = pages[index].group else { return [] }
        return groups[group] ?? []
    }

    func target(_ id: UUID, last: [UUID: UUID], follow: Bool) -> Int? {
        guard let index = indices[id], let group = pages[index].group else { return nil }
        if follow, let recent = last[group], let candidate = indices[recent],
           pages[candidate].group == group { return candidate }
        return index
    }

    /// Container edges may not point up the ownership chain or the actual
    /// route taken through shared previews. Ordinary page links never call this.
    func allows(parent: UUID, child: UUID, route: [UUID]) -> Bool {
        guard let target = indices[child], let group = pages[target].group,
              !route.contains(group), indices[parent] != nil else { return false }
        var next: UUID? = parent
        var seen: Set<UUID> = [group]
        while let id = next, let index = indices[id] {
            let page = pages[index]
            guard id != child, seen.insert(page.group ?? page.id).inserted else { return false }
            next = page.parent
        }
        return true
    }

    /// Every page whose adoption as a `.subpage` inside or under `parent` would
    /// form a container cycle: `parent`, its same-subdocument siblings, and
    /// every ancestor page along with that ancestor's sibling pages.
    func forbiddenSubpageTargets(from parent: UUID) -> Set<UUID> {
        var forbidden: Set<UUID> = [parent]
        var seenGroups: Set<UUID> = []
        var next: UUID? = parent
        var visitedPages: Set<UUID> = []
        while let id = next, visitedPages.insert(id).inserted, let index = indices[id] {
            forbidden.insert(id)
            let page = pages[index]
            if let group = page.group, seenGroups.insert(group).inserted {
                for member in groups[group] ?? [] { forbidden.insert(pages[member].id) }
            }
            next = page.parent
        }
        return forbidden
    }

    /// A page delete is local. Removing the final child page requires the
    /// separate whole-document confirmation. Nested documents survive that
    /// operation and inherit the deleted document's parent.
    struct Removal {
        var redirects: [UUID: UUID] = [:]
        var parents: [UUID: UUID] = [:]
    }

    func removal(_ ids: Set<UUID>, whole: UUID? = nil) -> Removal? {
        guard !ids.isEmpty, ids.allSatisfy({ indices[$0] != nil }) else { return nil }
        if let whole, Set((groups[whole] ?? []).map({ pages[$0].id })) != ids { return nil }
        var result = Removal()
        for (group, members) in groups {
            let removed = members.filter { ids.contains(pages[$0].id) }
            guard !removed.isEmpty, group != whole else { continue }
            let kept = members.filter { !ids.contains(pages[$0].id) }
            guard let last = kept.last else { return nil }
            for deleted in removed {
                let replacement = kept.first(where: { $0 > deleted }) ?? last
                result.redirects[pages[deleted].id] = pages[replacement].id
            }
        }
        for page in pages where !ids.contains(page.id) {
            guard let old = page.parent, ids.contains(old), let index = indices[old] else { continue }
            let candidate = result.redirects[old] ?? pages[index].parent
                ?? pages.first(where: { $0.group == nil && !ids.contains($0.id) })?.id
            guard let parent = candidate, !ids.contains(parent), indices[parent] != nil,
                  allows(parent: parent, child: page.id, route: []) else { return nil }
            result.parents[page.id] = parent
        }
        return result
    }
}
