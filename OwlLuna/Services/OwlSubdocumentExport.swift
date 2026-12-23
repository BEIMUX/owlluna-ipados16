import Foundation

/// Pure planning engine for E06 external PDF/HTML subdocument expansion.
///
/// Rules (spec E06 / H01 / H02):
/// - Default (`expand == false`) is preview-only: never broaden a partial
///   selection, and report how many referenced subdocuments/pages stay
///   unexpanded.
/// - When `expand == true`, place referenced subdocuments depth-first right
///   after their parent, even if the user selected the whole notebook.
/// - Deduplicate by subdocument ID so shared previews expand once while
///   all preview hotspots still jump to the single exported copy.
/// - Enforce depth and extra-page limits, reporting any omitted subdocuments
///   explicitly instead of silently dropping pages.
struct OwlSubdocumentExportPlan: Equatable, Sendable {
    struct PageNode: Equatable, Sendable {
        var id: UUID
        var parentID: UUID?
        var subDocID: UUID?
        var title: String?
        /// Visible subpage IDs referenced by preview items on this page, in order.
        var referencedSubpages: [UUID]
    }

    struct OmittedSubdocument: Equatable, Sendable {
        enum Reason: String, Equatable, Sendable {
            case depthLimit = "超出嵌套深度上限"
            case pageLimit = "超出单次展开页数上限"
        }

        var subDocID: UUID
        var title: String
        var pageCount: Int
        var reason: Reason
    }

    struct Result: Equatable, Sendable {
        /// Ordered page IDs to export.
        var pageIDs: [UUID]
        /// For each page expanded under a parent, the parent page ID to link back to.
        var returnTargetByPage: [UUID: UUID]
        /// For each parent page, expanded child first-page IDs that lacked a direct
        /// preview item on that parent and therefore need a temporary entry link.
        var entryTargetsByParent: [UUID: [UUID]]
        /// Referenced subdocuments/pages not expanded when `expand == false`.
        var unexpandedSubdocCount: Int
        var unexpandedPageCount: Int
        /// Subdocuments skipped due to depth or page caps when `expand == true`.
        var omitted: [OmittedSubdocument]
    }

    static let defaultMaxDepth = 8
    static let defaultMaxExpandedPages = 120

    static func plan(
        selected: [UUID],
        all: [PageNode],
        includeSubpages: Bool,
        expand: Bool,
        maxDepth: Int = defaultMaxDepth,
        maxExpandedPages: Int = defaultMaxExpandedPages
    ) -> Result {
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var orderedSelected: [UUID] = []
        var selectedSeen: Set<UUID> = []
        for id in selected where byID[id] != nil && selectedSeen.insert(id).inserted {
            orderedSelected.append(id)
        }

        if !includeSubpages {
            let kept = orderedSelected.filter { byID[$0]?.parentID == nil }
            return Result(pageIDs: kept, returnTargetByPage: [:], entryTargetsByParent: [:],
                          unexpandedSubdocCount: 0, unexpandedPageCount: 0, omitted: [])
        }

        // Group pages by subdocument ID (in notebook order).
        var groupPages: [UUID: [PageNode]] = [:]
        for node in all {
            if let docID = node.subDocID {
                groupPages[docID, default: []].append(node)
            }
        }

        func pages(forGroup docKey: UUID) -> [PageNode] {
            if let members = groupPages[docKey], !members.isEmpty { return members }
            if let single = byID[docKey] { return [single] }
            return []
        }

        /// Direct child subdocument keys referenced by `page`, in deterministic order:
        /// preview items first, then pages whose `parentID` names `page.id`.
        func childGroups(of page: PageNode) -> [(docKey: UUID, pages: [PageNode], hasDirectPreview: Bool)] {
            let selfGroup = page.subDocID
            var orderedKeys: [UUID] = []
            var seenKeys: Set<UUID> = []
            var previewHits: Set<UUID> = []
            for targetID in page.referencedSubpages {
                guard let target = byID[targetID] else { continue }
                let key = target.subDocID ?? target.id
                guard key != selfGroup && target.id != page.id else { continue }
                previewHits.insert(key)
                if seenKeys.insert(key).inserted { orderedKeys.append(key) }
            }
            for candidate in all where candidate.parentID == page.id {
                let key = candidate.subDocID ?? candidate.id
                guard key != selfGroup && candidate.id != page.id else { continue }
                if seenKeys.insert(key).inserted { orderedKeys.append(key) }
            }
            return orderedKeys.compactMap { key in
                let members = pages(forGroup: key)
                guard !members.isEmpty else { return nil }
                let direct = members.first.map { page.referencedSubpages.contains($0.id) } ?? false
                return (key, members, direct || previewHits.contains(key))
            }
        }

        if !expand {
            // Preview-only default: never broaden selected pages, just count
            // referenced subdocuments whose pages are not all already selected.
            let selectedSet = Set(orderedSelected)
            var countedDocs: Set<UUID> = []
            var unexpandedPages = 0
            for id in orderedSelected {
                guard let node = byID[id] else { continue }
                for child in childGroups(of: node) {
                    let missing = child.pages.filter { !selectedSet.contains($0.id) }
                    guard !missing.isEmpty else { continue }
                    if countedDocs.insert(child.docKey).inserted {
                        unexpandedPages += missing.count
                    }
                }
            }
            return Result(pageIDs: orderedSelected, returnTargetByPage: [:], entryTargetsByParent: [:],
                          unexpandedSubdocCount: countedDocs.count, unexpandedPageCount: unexpandedPages,
                          omitted: [])
        }

        // Expand mode: defer selected subdocument pages whose parent/container
        // is also selected, so even a whole-notebook export places subdocuments
        // depth-first right after their parent with return links.
        let selectedSet = Set(orderedSelected)
        var deferred: Set<UUID> = []
        for id in orderedSelected {
            guard let node = byID[id] else { continue }
            for child in childGroups(of: node) {
                for member in child.pages where selectedSet.contains(member.id) && member.id != id {
                    // Only defer genuine child pages (never pull a root page under a subpage).
                    if member.parentID != nil || member.subDocID != nil {
                        deferred.insert(member.id)
                    }
                }
            }
        }
        let roots = orderedSelected.filter { !deferred.contains($0) }

        var output: [UUID] = []
        var emittedPages: Set<UUID> = []
        var expandedDocs: Set<UUID> = []
        var returnTargetByPage: [UUID: UUID] = [:]
        var entryTargetsByParent: [UUID: [UUID]] = [:]
        var omitted: [OmittedSubdocument] = []
        var omittedDocs: Set<UUID> = []
        var extraAdded = 0
        let depthCap = max(maxDepth, 1)
        let pageCap = max(maxExpandedPages, 0)

        func emitSubtree(of node: PageNode, depth: Int, activeDocs: Set<UUID>) {
            for child in childGroups(of: node) {
                let docKey = child.docKey
                // Prevent cycles and deduplicate by subdocument ID.
                if activeDocs.contains(docKey) || expandedDocs.contains(docKey) { continue }
                let toAdd = child.pages.filter { !emittedPages.contains($0.id) }
                guard !toAdd.isEmpty else {
                    expandedDocs.insert(docKey)
                    continue
                }
                let title = child.pages.first?.title?.isEmpty == false ? child.pages.first!.title! : "子文档"
                if depth + 1 > depthCap {
                    if omittedDocs.insert(docKey).inserted {
                        omitted.append(OmittedSubdocument(subDocID: docKey, title: title,
                                                          pageCount: toAdd.count, reason: .depthLimit))
                    }
                    continue
                }
                let newlyPulled = toAdd.filter { !selectedSet.contains($0.id) }.count
                if extraAdded + newlyPulled > pageCap {
                    if omittedDocs.insert(docKey).inserted {
                        omitted.append(OmittedSubdocument(subDocID: docKey, title: title,
                                                          pageCount: toAdd.count, reason: .pageLimit))
                    }
                    continue
                }
                expandedDocs.insert(docKey)
                extraAdded += newlyPulled
                if let firstID = toAdd.first?.id, !node.referencedSubpages.contains(firstID) {
                    entryTargetsByParent[node.id, default: []].append(firstID)
                }
                var nextActive = activeDocs
                nextActive.insert(docKey)
                for member in toAdd {
                    if emittedPages.insert(member.id).inserted {
                        output.append(member.id)
                        returnTargetByPage[member.id] = node.id
                        emitSubtree(of: member, depth: depth + 1, activeDocs: nextActive)
                    }
                }
            }
        }

        for rootID in roots {
            guard let node = byID[rootID], emittedPages.insert(rootID).inserted else { continue }
            output.append(rootID)
            var active: Set<UUID> = []
            if let docID = node.subDocID { active.insert(docID) }
            emitSubtree(of: node, depth: 0, activeDocs: active)
        }

        // Never silently lose an explicitly selected page (e.g., mutual cycle or capped parent).
        for id in orderedSelected where emittedPages.insert(id).inserted {
            output.append(id)
        }

        return Result(pageIDs: output,
                      returnTargetByPage: returnTargetByPage,
                      entryTargetsByParent: entryTargetsByParent,
                      unexpandedSubdocCount: 0,
                      unexpandedPageCount: 0,
                      omitted: omitted)
    }
}
