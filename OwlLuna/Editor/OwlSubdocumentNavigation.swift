import Foundation

extension OwlSubdocumentTree {
    init(notebookPages pages: [NotebookPage]) {
        self.init(pages.map { Page(id: $0.id, parent: $0.owlParentID, group: $0.owlSubDocID) })
    }
}

extension EditorSession {
    private var localPages: [Int]? {
        guard let group = shownPage?.owlSubDocID else { return nil }
        return document.pages.indices.filter { document.pages[$0].owlSubDocID == group }
    }

    var owlPageNumber: Int { (localPages?.firstIndex(of: currentPage) ?? currentPage) + 1 }
    var owlPageCount: Int { localPages?.count ?? document.pages.count }

    func owlAdjacentPage(from index: Int, delta: Int) -> Int? {
        let pages = document.pages
        guard pages.indices.contains(index) else { return nil }
        guard let group = pages[index].owlSubDocID else {
            let target = index + delta
            return pages.indices.contains(target) ? target : nil
        }
        let order = pages.indices.filter { pages[$0].owlSubDocID == group }
        guard let position = order.firstIndex(of: index), order.indices.contains(position + delta) else { return nil }
        return order[position + delta]
    }

    func owlGoToNumber(_ number: Int) {
        guard number > 0, number <= owlPageCount else { return }
        go(to: localPages?[number - 1] ?? number - 1, animated: false)
    }

    func owlNewSibling(at index: Int?) -> NotebookPage {
        var new = document.newPage(after: index)
        guard let index, document.pages.indices.contains(index) else { return new }
        let original = document.pages[index]
        if let group = original.owlSubDocID {
            new.owlParentID = original.owlParentID
            new.owlSubDocID = group
            new.owlSubTitle = original.owlSubTitle
        }
        return new
    }

    /// Direct links and the page manager can leave the route. Keep only
    /// the ancestors of the destination, even when its page number changed.
    func owlNoteSubpage(_ index: Int) {
        guard document.pages.indices.contains(index) else { return }
        let page = document.pages[index]
        if let group = page.owlSubDocID {
            owlSubLastViewed[group] = page.id
            if owlSubReturns.last?.childDocID == group { return }
            if let edge = owlSubReturns.lastIndex(where: { $0.childDocID == group }) {
                owlSubReturns = Array(owlSubReturns.prefix(edge + 1))
                return
            }
        }
        if !owlSubReturns.isEmpty { owlSubReturns = [] }
    }

    func enterSubpage(_ childID: UUID, from parentID: UUID, entryID: UUID?) {
        let pages = document.pages
        let tree = OwlSubdocumentTree(notebookPages: pages)
        guard let source = document.index(of: parentID), let entryID,
              let entry = pages[source].items.first(where: { $0.id == entryID && $0.subpageID == childID }),
              let original = document.index(of: childID), let group = pages[original].owlSubDocID else {
            owlEditNotice = "子文档或入口已删除"
            return
        }
        let follow = entry.raw["owlSubFollow"]?.boolValue ?? pages[original].owlSubPreviewFollows
        guard tree.allows(parent: parentID, child: childID, route: owlSubReturns.map(\.childDocID)),
              let target = tree.target(childID, last: owlSubLastViewed, follow: follow) else {
            owlEditNotice = "不能把自己或上级当成子文档"
            return
        }
        var place = canvas?.place()
        if place?.pageID != parentID, let center = canvas?.visibleCenter(ofPage: source) {
            place?.pageID = parentID
            place?.point = center
            place?.share = CGPoint(x: 0.5, y: 0.5)
            place?.isAtPageTop = false
        }
        let saved = OwlSubReturn(parentPageID: parentID, place: place, mode: mode, entryItemID: entryID,
                                 tools: OwlTabStates.snapshot(session: self), childDocID: group)
        owlNavigatingSubpage = true
        canvas?.select(nil)
        selection = nil
        owlSubReturns.append(saved)
        go(to: target, animated: false)
        owlNavigatingSubpage = false
        owlNoteSubpage(target)
        owlRefreshSubpagePreviews()
        LegacyAccessibility.Announcement("已进入子文档 \(pages[target].owlSubTitle ?? "")").post()
    }

    var owlCanGoUp: Bool {
        !owlSubReturns.isEmpty || shownPage?.owlParentID.flatMap(document.index(of:)) != nil
    }

    var owlDepthTitle: String {
        let name = shownPage?.owlSubTitle ?? "子文档"
        return owlSubReturns.isEmpty ? name : "第 \(owlSubReturns.count) 层 · \(name)"
    }

    func owlCrumbTitle(_ level: Int) -> String {
        guard owlSubReturns.indices.contains(level),
              let i = document.index(of: owlSubReturns[level].parentPageID) else { return "上级已删除" }
        return document.pages[i].owlSubTitle ?? "第 \(i + 1) 页"
    }

    func leaveSubpage() {
        if !owlSubReturns.isEmpty { return owlJumpToAncestor(owlSubReturns.count - 1) }
        if let parent = shownPage?.owlParentID, let i = document.index(of: parent) {
            go(to: i, animated: false)
            owlRefreshSubpagePreviews()
        }
    }

    func owlJumpToAncestor(_ level: Int) {
        guard owlSubReturns.indices.contains(level) else { return }
        let saved = owlSubReturns[level]
        owlSubReturns = Array(owlSubReturns.prefix(level))
        guard let index = document.index(of: saved.parentPageID) else {
            owlEditNotice = "上级页面已删除，已返回可用的上级"
            return leaveSubpage()
        }
        owlNavigatingSubpage = true
        if mode != saved.mode { enter(saved.mode) }
        if let place = saved.place, place.pageID == saved.parentPageID, mode != .presenting {
            restoreView(place)
        } else {
            go(to: index, animated: false)
        }
        owlNavigatingSubpage = false
        owlNoteSubpage(index)
        OwlTabStates.restoreTools(saved.tools, session: self)
        if let id = saved.entryItemID, document.pages[index].items.contains(where: { $0.id == id && $0.subpageID != nil }) {
            canvas?.select(ItemSelection(pageID: saved.parentPageID, itemID: id))
        }
        owlRefreshSubpagePreviews()
    }

    private func protectedPreview(_ item: PageItem, on page: NotebookPage) -> Bool {
        item.owlLocked || OwlLayerLogic.isProtected(tagged: item.raw["layer"]?.stringValue,
                                                    in: OwlLayers.layers(forPage: page, notebook: document.id))
    }

    func owlEditableSubpageEntry() -> Bool {
        guard !document.isReadOnly, !document.isSetAside, let selection, let i = document.index(of: selection.pageID),
              let item = document.pages[i].items.first(where: { $0.id == selection.itemID }),
              item.subpageID != nil, item.id == selectedItem?.id, !protectedPreview(item, on: document.pages[i]) else {
            owlEditNotice = "请先选择可编辑的子文档入口"
            return false
        }
        return true
    }

    var owlSubFollowsSelection: Bool {
        guard let item = selectedItem, let target = item.subpageID, let i = document.index(of: target) else { return false }
        return item.raw["owlSubFollow"]?.boolValue ?? document.pages[i].owlSubPreviewFollows
    }

    func owlSetSubPreview(pageID: UUID, follow: Bool) {
        guard owlEditableSubpageEntry(), let selection, let current = selectedItem?.subpageID,
              owlSubDocPages(of: current).contains(where: { $0.id == pageID }) else { return }
        document.updateItems(onPage: selection.pageID, actionName: "子文档预览") { items in
            guard let i = items.firstIndex(where: { $0.id == selection.itemID }) else { return }
            items[i].content = .subpage(pageID)
            items[i].raw["owlSubFollow"] = .bool(follow)
        }
        owlRefreshSubpagePreviews()
    }

    @discardableResult
    func owlDeletePages(_ ids: [UUID], actionName: String = String(localized: "Delete Page"), whole: UUID? = nil) -> Bool {
        guard !document.isReadOnly, !document.isSetAside else { return false }
        let pages = document.pages, deleted = Set(ids)
        let tree = OwlSubdocumentTree(notebookPages: pages)
        guard let plan = tree.removal(deleted, whole: whole) else {
            owlEditNotice = "请保留上级和至少一页子文档。删除整个子文档请从入口确认。"
            return false
        }
        var changed: Set<UUID> = []
        for page in pages where !deleted.contains(page.id) {
            for item in page.items {
                guard let target = item.subpageID, deleted.contains(target) else { continue }
                guard !protectedPreview(item, on: page) else {
                    owlEditNotice = "有入口已锁定或隐藏，未删除页面"
                    return false
                }
                changed.insert(page.id)
            }
        }
        let current = shownPage?.id
        let destination = current.flatMap { deleted.contains($0) ? plan.redirects[$0] : $0 }
        let trail = owlSubReturns
        owlNavigatingSubpage = true
        document.undoManager.beginUndoGrouping()
        for id in changed.union(plan.parents.keys) {
            document.updatePage(id, actionName: actionName) { page in
                if let newParent = plan.parents[id] { page.owlParentID = newParent }
                if changed.contains(id) {
                    page.items = page.items.compactMap { item -> PageItem? in
                        guard let target = item.subpageID, deleted.contains(target) else { return item }
                        guard let next = plan.redirects[target] else { return nil }
                        var edited = item
                        edited.content = .subpage(next)
                        return edited
                    }
                }
            }
        }
        document.removePages(ids, actionName: actionName)
        document.undoManager.endUndoGrouping()
        document.undoManager.setActionName(actionName)
        canvas?.select(nil)
        selection = nil
        owlSubReturns = trail.compactMap { saved in
            guard deleted.contains(saved.parentPageID) else { return saved }
            guard let replacement = plan.redirects[saved.parentPageID] else { return nil }
            var edited = saved
            edited.parentPageID = replacement
            edited.place = nil
            edited.entryItemID = nil
            return edited
        }
        if let destination, let index = document.index(of: destination) {
            if current != destination { go(to: index, animated: false) } else { pageDidChange(index) }
        } else if !document.pages.indices.contains(currentPage) {
            go(to: 0, animated: false)
        }
        owlNavigatingSubpage = false
        owlNoteSubpage(currentPage)
        owlRefreshSubpagePreviews()
        return true
    }
}
