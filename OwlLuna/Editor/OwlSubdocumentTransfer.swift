import Foundation
import PencilKit

/// Plans one move across potentially non-contiguous pages. No canvas or
/// document changes are made until every affected page has been validated.
struct OwlSubdocumentMove {
    var children: [NotebookPage] = []
    var ink: [UUID: PKDrawing] = [:]
    var kept: [UUID: PKDrawing] = [:]
    var items: [UUID: [PageItem]] = [:]
    var entries: [UUID: UUID] = [:]

    /// Groups, comments and screenshot/time pairs form units. Table data
    /// bindings and connector ends may not be silently severed or cause
    /// unrelated objects to be taken without the reader selecting them.
    static func movingIDs(_ selected: Set<UUID>, in items: [PageItem], layers: [OwlLayer]) -> Set<UUID>? {
        guard !selected.isEmpty else { return [] }
        let all = Set(items.map(\.id))
        guard all.count == items.count, selected.isSubset(of: all) else { return nil }
        let pairs = OwlVideoItemPairs(items)
        var groups: [UUID: UUID] = [:], companions: [UUID: Set<UUID>] = [:]
        func join(_ id: UUID, _ other: UUID?) {
            guard let other, all.contains(other) else { return }
            companions[id, default: []].insert(other)
            companions[other, default: []].insert(id)
        }
        for item in items {
            if let group = item.owlGroupID {
                join(item.id, groups[group])
                groups[group] = item.id
            }
            join(item.id, item.raw["owlCommentFor"]?.uuidValue)
            join(item.id, pairs.companion(of: item.id))
        }
        var ids = selected, pending = Array(selected)
        while let id = pending.popLast() {
            for other in companions[id] ?? [] where ids.insert(other).inserted { pending.append(other) }
        }
        for item in items {
            let picked = ids.contains(item.id)
            if picked {
                let layer = OwlLayerLogic.resolve(tagged: item.raw["layer"]?.stringValue, in: layers)
                guard !item.owlLocked, !item.isPDFLink, item.content != .unknown,
                      item.subpageID == nil, layer?.isMaster != true,
                      OwlLayerLogic.isWritable(layer) else { return nil }
            }
            let refs = [item.owlCellBinding?.tableID, item.owlChart?.sourceTableID,
                        item.connector?.sourceID, item.connector?.targetID]
            for other in refs.compactMap({ $0 }) where all.contains(other) {
                guard picked == ids.contains(other) else { return nil }
            }
        }
        return ids
    }

    /// Selection is index-based, never a set of stroke dates. Older
    /// drawings may legitimately have two strokes with the same layer key.
    mutating func split(_ drawing: PKDrawing, selected: [Int], from page: NotebookPage,
                        into child: inout NotebookPage, layers: [OwlLayer]) -> Bool {
        let tags = OwlLayers.inkLayerMap(of: page)
        let strokes = drawing.strokes
        guard !selected.isEmpty, let indices = OwlLayerLogic.replacementIndices(
            selected, strokeCount: strokes.count, layers: layers,
            tag: { tags[InkLasso.key(strokes[$0])] }) else { return false }
        var taken: [PKStroke] = [], remaining: [PKStroke] = []
        var movedTags: [String: JSONValue] = [:]
        for (index, stroke) in strokes.enumerated() {
            if indices.contains(index) {
                let key = InkLasso.key(stroke)
                guard OwlLayerLogic.resolve(tagged: tags[key], in: layers)?.isMaster != true else { return false }
                if let tag = tags[key] { movedTags[key] = .string(tag) }
                taken.append(stroke)
            } else { remaining.append(stroke) }
        }
        child.extra["owlInkLayers"] = movedTags.isEmpty ? nil : .object(movedTags)
        kept[page.id] = PKDrawing(strokes: remaining)
        ink[child.id] = PKDrawing(strokes: taken)
        return true
    }
}

extension EditorSession {
    func owlMoveSelectionToSubpage() {
        if owlHasLasso {
            guard let indices = canvas?.subdocumentStrokeIndices(),
                  owlLassoObjects.values.reduce(0, { $0 + $1.count }) == lassoObjectCount else {
                return owlNotice("选区发生变化，请重新圈选。原内容已保留。")
            }
            owlMoveSubpageContents(objects: owlLassoObjects, strokes: indices)
        } else if let (pageID, selected) = owlTargets() {
            owlMoveSubpageContents(objects: [pageID: Set(selected.map(\.id))], strokes: [:])
        } else {
            owlNotice("请先选择要迁入的笔迹或对象")
        }
    }

    @discardableResult
    func owlMoveSubpageContents(objects: [UUID: Set<UUID>], strokes: [UUID: [Int]]) -> Bool {
        let rawPages = Set(objects.keys).union(strokes.keys)
        let objectPages = objects.filter { !$0.value.isEmpty }
        let strokePages = strokes.filter { !$0.value.isEmpty }
        let affected = Set(objectPages.keys).union(strokePages.keys)
        let sources = document.pages.filter { affected.contains($0.id) }
        guard !document.isReadOnly, !document.isSetAside, !affected.isEmpty,
              rawPages.allSatisfy({ document.index(of: $0) != nil }),
              sources.count == affected.count,
              let first = sources.first, sources.allSatisfy({ $0.owlSubDocID == first.owlSubDocID }) else {
            owlNotice("请选择同一层级内可编辑的页面")
            return false
        }
        let parent = sources.first(where: { $0.id == shownPage?.id }) ?? first
        guard let position = document.index(of: parent.id) else { return false }
        var plan = OwlSubdocumentMove()
        let groupID = UUID()
        for source in sources {
            guard let index = document.index(of: source.id),
                  let active = document.writableLayer(on: source.id), !active.isMaster,
                  !document.damagedPages.contains(source.id) else {
                owlNotice("有页面或当前图层不可写，未移动任何内容")
                return false
            }
            let layers = OwlLayers.layers(forPage: source, notebook: document.id)
            let original = source.items
            guard let ids = OwlSubdocumentMove.movingIDs(objectPages[source.id] ?? [], in: original, layers: layers),
                  !ids.isEmpty || strokePages[source.id] != nil else {
                owlNotice("请完整选中表格和连接线的关联对象，并排除受保护的内容和子文档入口")
                return false
            }
            var child = document.newPage(after: index)
            child.size = source.size
            child.extra["owlPageLayers"] = source.extra["owlPageLayers"]
            child.owlParentID = parent.id
            child.owlSubDocID = groupID
            child.owlSubTitle = "选区子文档"
            let pairs = OwlVideoItemPairs(original)
            child.items = original.filter { ids.contains($0.id) }.map { pairs.retargeted($0) }
            if let indices = strokePages[source.id] {
                guard let drawing = document.loadedInk(source.id),
                      plan.split(drawing, selected: indices, from: source, into: &child, layers: layers) else {
                    owlNotice("笔迹已变化或图层受到保护，请重新圈选。原内容已保留。")
                    return false
                }
            }
            let center = canvas?.visibleCenter(ofPage: index) ?? CGPoint(x: source.size.width / 2, y: source.size.height / 2)
            var preview = PageItem(content: .subpage(child.id), center: center, size: OwlSubpageArt.defaultSize)
            preview.subpageTitle = child.owlSubTitle ?? ""
            preview.raw["layer"] = .string(active.id.uuidString)
            plan.entries[source.id] = preview.id
            plan.items[source.id] = original.filter { !ids.contains($0.id) } + [preview]
            plan.children.append(child)
        }

        let name = "选区迁入子文档"
        document.undoManager.beginUndoGrouping()
        let committed = document.updateLasso(ink: plan.kept, items: plan.items, actionName: name)
        if committed {
            document.insertPages(plan.children, at: position + 1, ink: plan.ink, actionName: name)
        }
        document.undoManager.endUndoGrouping()
        guard committed else { owlNotice("原页已变化，未迁移"); return false }
        document.undoManager.setActionName(name)
        canvas?.clearInkSelection()
        owlClearMulti()
        if let entry = plan.entries[parent.id] {
            canvas?.select(ItemSelection(pageID: parent.id, itemID: entry))
        }
        owlRefreshSubpagePreviews()
        let count = plan.children.reduce(0) { $0 + $1.items.count }
        let marks = plan.ink.values.reduce(0) { $0 + $1.strokes.count }
        owlNotice("已按原页顺序迁入 \(count) 个对象、\(marks) 条笔迹，共 \(plan.children.count) 页，可一次撤销")
        return true
    }
}
