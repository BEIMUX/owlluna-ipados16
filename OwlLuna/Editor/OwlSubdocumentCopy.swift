import Foundation
import PencilKit

extension EditorSession {
    /// The sources come from one level. A second conversion of the root
    /// must not silently include the children of the first conversion.
    func owlSubDocFromPDF(allPages: Bool) {
        guard let parent = shownPage else { return }
        let sources = document.pages.filter { page in
            guard parent.owlSubDocID == page.owlSubDocID, page.paperID == nil else { return false }
            if case .pdf = page.background { return true }
            return false
        }
        guard !sources.isEmpty else { return owlNotice("当前层没有导入的 PDF 页面") }
        owlCopySubpages(allPages ? sources : Array(sources.prefix(1)), parent: parent, expandAt: nil)
    }

    /// Explicit in-notebook copy. Exporting an expanded PDF is separate
    /// and does not change the notebook.
    func owlExpandSubDocument() {
        guard let entry = selectedItem, let child = entry.subpageID, let selection,
              let index = document.index(of: selection.pageID), owlEditableSubpageEntry() else {
            return owlNotice("先选中一个可编辑的子页面入口")
        }
        let tree = OwlSubdocumentTree(notebookPages: document.pages)
        guard tree.allows(parent: selection.pageID, child: child, route: owlSubReturns.map(\.childDocID)),
              let target = tree.target(child, last: owlSubLastViewed, follow: owlSubFollowsSelection) else {
            return owlNotice("子文档已丢失或指向上级")
        }
        owlCopySubpages(owlSubDocPages(of: child), parent: document.pages[index], expandAt: document.pages[target].id)
    }

    func owlCancelSubCopy() {
        guard owlSubCopyToken != nil else { return }
        owlSubCopyToken = nil
        owlNotice("已取消，原页和批注均保留")
    }

    private func owlCopySubpages(_ sources: [NotebookPage], parent: NotebookPage, expandAt: UUID?) {
        guard owlSubCopyToken == nil else { return owlNotice("已有复制任务正在处理") }
        guard let first = sources.first, let position = document.index(of: parent.id),
              let active = document.writableLayer(on: parent.id), !active.isMaster else {
            return owlNotice("请先选择可写的普通图层")
        }
        let ids = sources.map(\.id)
        guard Set(ids).count == sources.count else { return owlNotice("源页编号重复，未复制") }
        let mapping = Dictionary(uniqueKeysWithValues: ids.map { ($0, UUID()) })
        guard let destination = mapping[expandAt ?? first.id] else { return }
        let group = UUID()
        let name = expandAt == nil ? "PDF 转子文档" : "复制子文档到上级"
        let center = canvas?.visibleCenter(ofPage: position) ?? CGPoint(x: parent.size.width / 2, y: parent.size.height / 2)
        let token = UUID(), revision = document.inkEditRevision
        owlSubCopyToken = token
        owlEditNotice = "正在准备 \(sources.count) 页，可取消"
        document.perform { [self] in
            defer { if owlSubCopyToken == token { owlSubCopyToken = nil } }
            var copies: [NotebookPage] = [], drawings: [UUID: PKDrawing] = [:]
            let targets = Set(mapping.values)
            for (offset, source) in sources.enumerated() {
                if offset % 8 == 0 { await Task.yield() }
                guard owlSubCopyToken == token, !Task.isCancelled else { return }
                guard !document.isSetAside, !document.isReadOnly, document.index(of: source.id) != nil else {
                    return owlNotice("源页或编辑权限已变化，未添加副本")
                }
                let drawing = await document.ink(source.id)
                guard owlSubCopyToken == token, !Task.isCancelled else { return }
                guard !document.damagedPages.contains(source.id) else {
                    return owlNotice("源页笔迹读取失败，未添加不完整的副本")
                }
                var copy = source.duplicated(pageMap: mapping, notebookID: document.id)
                copy.inkHash = nil
                copy.owlSubPreviewFollows = false
                copy.owlParentID = expandAt == nil ? parent.id : parent.owlParentID
                copy.owlSubDocID = expandAt == nil ? group : parent.owlSubDocID
                copy.owlSubTitle = expandAt == nil ? "PDF 子文档" : parent.owlSubTitle
                // Preserve unknown annotation fields as well as page-space
                // rectangles. Only identities of the cloned notes change.
                if let notes = copy.extra["owlPDFNotes"]?.arrayValue {
                    copy.extra["owlPDFNotes"] = .array(notes.map { value in
                        guard var note = value.objectValue, note["id"]?.uuidValue != nil else { return value }
                        note["id"] = .string(UUID().uuidString)
                        return .object(note)
                    })
                }
                copy.items = copy.items.compactMap { item -> PageItem? in
                    // Master objects already project onto their assigned
                    // pages. A second source would change unrelated pages.
                    guard !OwlLayers.isMaster(item, notebook: document.id) || OwlLayers.isMasterCopy(item) else { return nil }
                    guard let id = item.subpageID, targets.contains(id) || id == parent.id else { return item }
                    var link = item
                    link.content = .link(PageLink(target: id, label: item.subpageTitle))
                    return link
                }
                if expandAt != nil {
                    let layers = OwlLayers.layers(forPage: copy, notebook: document.id)
                    guard let layer = layers.first(where: { $0.visible && !$0.locked && !$0.isMaster }) else {
                        return owlNotice("副本没有可显示返回链接的普通图层，未复制")
                    }
                    var back = PageItem(content: .link(PageLink(target: parent.id, label: "返回父页")),
                                        center: CGPoint(x: min(120, copy.size.width / 2), y: 36),
                                        size: CGSize(width: min(160, copy.size.width), height: 32))
                    back.raw["layer"] = .string(layer.id.uuidString)
                    copy.items.append(back)
                }
                copies.append(copy)
                if !drawing.strokes.isEmpty { drawings[copy.id] = drawing }
                if (offset + 1) % 8 == 0 { owlEditNotice = "已准备 \(offset + 1) / \(sources.count) 页" }
            }
            // An async load may finish after navigation, an edit or undo.
            // Never attach to the new current page, nor commit stale ink.
            guard owlSubCopyToken == token, !Task.isCancelled else { return }
            let involved = Set(ids).union([parent.id])
            var live = [UUID: NotebookPage]()
            var order: [UUID] = []
            for var page in document.pages where involved.contains(page.id) {
                page.inkHash = nil
                if page.id != parent.id || mapping[page.id] != nil { order.append(page.id) }
                live[page.id] = page
            }
            guard !document.isSetAside, !document.isReadOnly, document.inkEditRevision == revision,
                  order == ids, let index = document.index(of: parent.id),
                  document.writableLayer(on: parent.id)?.id == active.id,
                  (sources + [parent]).allSatisfy({ page in
                      var original = page
                      original.inkHash = nil
                      return live[page.id] == original
                  }) else { return owlNotice("复制期间原内容或图层发生变化，未添加副本，请重试") }

            var entry: PageItem
            if expandAt == nil {
                entry = PageItem(content: .subpage(destination), center: center, size: OwlSubpageArt.defaultSize)
                entry.subpageTitle = "PDF 子文档"
            } else {
                entry = PageItem(content: .link(PageLink(target: destination, label: "展开版入口")),
                                 center: center, size: CGSize(width: 180, height: 36))
            }
            entry.raw["layer"] = .string(active.id.uuidString)
            document.undoManager.beginUndoGrouping()
            document.insertPages(copies, at: index + 1, ink: drawings, actionName: name)
            document.updateItems(onPage: parent.id, actionName: name) { $0.append(entry) }
            document.undoManager.endUndoGrouping()
            document.undoManager.setActionName(name)
            if shownPage?.id == parent.id { canvas?.select(ItemSelection(pageID: parent.id, itemID: entry.id)) }
            owlRefreshSubpagePreviews()
            owlNotice("已复制 \(copies.count) 页，原页保留，可一次撤销")
        }
    }
}
