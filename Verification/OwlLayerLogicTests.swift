import Foundation

// Compiled with OwlLuna/Editor/OwlLayerLogic.swift by Build-Legacy.sh. Covers the layer
// rules every surface shares: untagged/orphan content resolves to the base layer, hidden
// and locked layers protect content, current-layer writability, delete migration target,
// and protected-stroke restoration order after a canvas commit.
@main struct OwlLayerLogicTests {
    static func main() {
        var failures = 0
        func check(_ condition: Bool, _ name: String) {
            if !condition { failures += 1; print("FAIL \(name)") }
        }

        let base = OwlLayer(name: "图层 1")
        var second = OwlLayer(name: "2")
        var master = OwlLayer(name: "主图层", isMaster: true)
        let layers = [base, second, master]

        let locked = OwlLayer(name: "locked", locked: true)
        let hidden = OwlLayer(name: "hidden", visible: false)
        let selectionTags: [String?] = [nil, locked.id.uuidString, hidden.id.uuidString, base.id.uuidString]
        func replacement(_ indices: [Int]) -> Set<Int>? {
            OwlLayerLogic.replacementIndices(indices, strokeCount: selectionTags.count,
                layers: [base, locked, hidden], tag: { selectionTags[$0] })
        }
        check(replacement([3, 0]) == Set([0, 3]), "non-contiguous editable ink")
        for invalid in [[], [0, 1], [2, 0], [3, 3], [0, -1], [4], [Int.max]] {
            check(replacement(invalid) == nil, "reject whole stale/protected selection")
        }

        // Untagged and orphan-tagged content belongs to the base layer.
        check(OwlLayerLogic.resolve(tagged: nil, in: layers)?.id == base.id, "untagged is base")
        check(OwlLayerLogic.resolve(tagged: UUID().uuidString, in: layers)?.id == base.id, "orphan is base")
        check(OwlLayerLogic.resolve(tagged: second.id.uuidString, in: layers)?.id == second.id, "tagged resolves")

        // Hiding the base layer hides untagged content (the reported bug).
        var hiddenBase = base; hiddenBase.visible = false
        check(OwlLayerLogic.isHidden(tagged: nil, in: [hiddenBase, second]), "hidden base hides untagged")
        check(!OwlLayerLogic.isHidden(tagged: second.id.uuidString, in: [hiddenBase, second]), "hidden base spares layer 2")
        check(OwlLayerLogic.displayAlpha(original: 0.8, tagged: nil, in: [hiddenBase, second]) == 0, "hidden alpha 0")

        // Opacity scales alpha; locked protects without hiding.
        second.opacity = 0.5
        check(abs(OwlLayerLogic.displayAlpha(original: 0.8, tagged: second.id.uuidString,
                                             in: [base, second]) - 0.4) < 0.0001, "opacity scales alpha")
        second.locked = true
        check(OwlLayerLogic.isProtected(tagged: second.id.uuidString, in: [base, second]), "locked protects")
        check(!OwlLayerLogic.isHidden(tagged: second.id.uuidString, in: [base, second]), "locked still shows")
        check(!OwlLayerLogic.isWritable(second), "locked current not writable")
        second.locked = false; second.visible = false
        check(OwlLayerLogic.isWritable(second), "hidden unlocked current IS writable (#22)")
        check(OwlLayerLogic.inkTarget(assignedLayerID: nil, currentID: second.id, in: [base, second])?.id == second.id,
              "hidden unlocked current accepts ink")
        check(OwlLayerLogic.inkTarget(assignedLayerID: second.id, currentID: base.id, in: [base, second])?.id == second.id,
              "pen assigned hidden unlocked layer accepts ink (#15+#22)")
        check(OwlLayerLogic.inkTarget(assignedLayerID: locked.id, currentID: base.id, in: [base, locked]) == nil,
              "pen assigned locked layer blocks ink")
        check(OwlLayerLogic.inkTarget(assignedLayerID: UUID(), currentID: base.id, in: [base, second])?.id == base.id,
              "deleted assigned layer falls back to current")
        second.visible = true
        check(OwlLayerLogic.isWritable(second), "visible unlocked writable")
        check(!OwlLayerLogic.isWritable(nil), "no layer not writable")

        // Deleting a layer: content migrates to the first remaining layer.
        check(OwlLayerLogic.migrationTarget(deleting: second.id, in: layers)?.id == base.id, "migrate to base")
        check(OwlLayerLogic.migrationTarget(deleting: base.id, in: layers)?.id == second.id, "deleting base migrates to next")
        check(OwlLayerLogic.migrationTarget(deleting: base.id, in: [base]) == nil, "last layer no target")

        // Stroke keys are stable and distinct.
        let key = OwlLayerLogic.strokeKey(creationDate: 123.456, randomSeed: 7)
        check(key == OwlLayerLogic.strokeKey(creationDate: 123.456, randomSeed: 7), "key stable")
        check(key != OwlLayerLogic.strokeKey(creationDate: 123.456, randomSeed: 8), "key seed matters")
        check(key != OwlLayerLogic.strokeKey(creationDate: 123.457, randomSeed: 7), "key date matters")

        var clock = OwlLayerLogic.CopyClock(occupied: [key], now: Date(timeIntervalSinceReferenceDate: 123.456))
        let stamp = clock.date(seed: 7)
        let fresh = OwlLayerLogic.strokeKey(creationDate: stamp.timeIntervalSinceReferenceDate, randomSeed: 7)
        check(fresh != key && clock.date(seed: 7) != stamp, "copy keys independent even at identical clock times")
        var visits = 0
        let maps = [[key: "first"], [key: "stale", "moved": "second"]].lazy.map { map in
            visits += 1
            return map
        }
        let tags = OwlLayerLogic.arrivalLayers(keys: [fresh, "moved", "new"], sources: [fresh:key],
            existing: ["kept":"untouched"], otherMaps: maps, current: "active")
        check(tags == [fresh:"first", "moved":"second", "kept":"untouched", "new":"active"], "copy keeps source layer")
        check(visits == 2, "inspect each page only once across a batch")
        let bottom = OwlLayer(name: "base")
        let above = OwlLayer(name: "second")
        let fixed = OwlLayer(name: "locked", locked: true)
        let invisible = OwlLayer(name: "hidden", visible: false)
        let sheet = [bottom, above, fixed, invisible]
        check(OwlLayerLogic.mayErase(tagged: nil, in: sheet, restrictedTo: bottom.id), "untagged base")
        check(!OwlLayerLogic.mayErase(tagged: nil, in: sheet, restrictedTo: above.id), "base protected")
        check(OwlLayerLogic.mayErase(tagged: above.id.uuidString, in: sheet, restrictedTo: nil), "unrestricted")
        for layer in [fixed, invisible] {
            check(!OwlLayerLogic.mayErase(tagged: layer.id.uuidString, in: sheet, restrictedTo: layer.id), "protected current")
            check(!OwlLayerLogic.mayErase(tagged: layer.id.uuidString, in: sheet, restrictedTo: nil), "protected all")
        }
        // Protected strokes dropped by the canvas come back where they were.
        check(OwlLayerLogic.reconciledKeys(before: ["a", "b", "c"], incoming: ["a", "c"],
                                           protected: ["b"]) == ["a", "b", "c"], "protected restored in place")
        check(OwlLayerLogic.reconciledKeys(before: ["a", "b"], incoming: ["a", "b", "d"],
                                           protected: ["b"]) == ["a", "b", "d"], "new stroke kept")
        check(OwlLayerLogic.reconciledKeys(before: ["a", "b"], incoming: ["a"],
                                           protected: []) == ["a"], "unprotected erase stands")
        // Copies share a key: losing one of two protected copies restores exactly one.
        check(OwlLayerLogic.reconciledKeys(before: ["a", "a", "b"], incoming: ["a", "b"],
                                           protected: ["a"]) == ["a", "a", "b"], "duplicate key count restored")
        check(OwlLayerLogic.reconciledKeys(before: ["a", "b"], incoming: [],
                                           protected: ["a", "b"]) == ["a", "b"], "all protected restored")

        // Master exclusion survives Codable round-trip; old payloads without it decode.
        let pageIDs = [UUID(), UUID(), UUID(), UUID()]
        var header = OwlLayer(name: "页眉", isMaster: true, excludedPageIDs: [pageIDs[2]])
        var independent = second
        independent.visible = false
        independent.opacity = 0.2
        let shared = [base, second, header]
        let local = OwlLayerLogic.definitions(shared: shared, local: [base, independent])
        check(local.count == 3 && local[1] == independent && local[2] == header, "shared master reaches independent page")
        check(shared[1].visible && shared[1].opacity == 0.5, "no local changes to shared layer")
        for (i, page) in pageIDs.enumerated() {
            let projected = OwlLayerLogic.effective(local, on: page, editing: nil)
            check(projected[2].visible == (i != 2), "master exclusion on source or copy page \(i)")
            check(projected[2].locked, "master source read-only by default")
            let editing = OwlLayerLogic.effective(local, on: page, editing: header.id)
            check(OwlLayerLogic.isWritable(editing[2]) == (i != 2), "editing cannot bypass excluded pages")
            check(OwlLayerLogic.isHidden(tagged: second.id.uuidString, in: projected), "independent visibility")
            check(OwlLayerLogic.current(in: projected, preference: second.id, editing: nil) == second.id,
                  "no silent switch away from hidden layer")
        }
        check(OwlLayerLogic.current(in: shared, preference: header.id, editing: nil) == base.id, "saved master never auto-armed")
        check(OwlLayerLogic.current(in: shared, preference: header.id, editing: header.id) == header.id, "explicit master selection")
        let frozen = OwlLayer(name: "锁定", locked: true)
        check(OwlLayerLogic.current(in: [header, frozen, independent, base], preference: frozen.id, editing: nil) == independent.id, "skip lock and master")
        check(OwlLayerLogic.current(in: [header, frozen], preference: frozen.id, editing: nil) == nil, "all locked")
        var frozenMaster = header
        frozenMaster.locked = true
        check(OwlLayerLogic.current(in: [frozenMaster, base], preference: header.id, editing: header.id) == base.id, "armed master lock")
        check(OwlLayerLogic.canErase(in: [independent, base], restrictedTo: nil), "hidden current must not block other ink")
        check(!OwlLayerLogic.canErase(in: [independent, base], restrictedTo: independent.id), "respect hidden current only")
        check(!OwlLayerLogic.canErase(in: [header, frozen], restrictedTo: nil), "no erasable ink layer")
        let layerKey = OwlLayerLogic.appearance(shared)
        header.excludedPageIDs = [pageIDs[0]]
        check(layerKey != OwlLayerLogic.appearance([base, second, header]), "replacing an exclusion invalidates previews")
        header.applicablePageIDs = [pageIDs[0], pageIDs[3]]
        let refreshed = OwlLayerLogic.definitions(shared: [base, second, header], local: local)
        check(pageIDs.filter { refreshed[2].showsOn(pageID: $0) } == [pageIDs[3]], "global range beats stale local master")
        check(OwlLayerLogic.affectedByRemoval(layer: second, localPage: pageIDs[0], pageID: pageIDs[0], independent: true),
              "remove local on its own page")
        check(!OwlLayerLogic.affectedByRemoval(layer: second, localPage: pageIDs[0], pageID: pageIDs[1], independent: true),
              "other local pages preserved")
        check(!OwlLayerLogic.affectedByRemoval(layer: second, localPage: nil, pageID: pageIDs[0], independent: true),
              "shared removal leaves independent page alone")
        check(OwlLayerLogic.affectedByRemoval(layer: header, localPage: nil, pageID: pageIDs[0], independent: true),
              "shared master removal includes its independent source page")

        master.excludedPageIDs = [UUID()]
        let encoded = try! JSONEncoder().encode([master])
        let decoded = try! JSONDecoder().decode([OwlLayer].self, from: encoded)
        check(decoded.first?.excludedPageIDs == master.excludedPageIDs, "exclusions codable")
        let legacy = #"[{"id":"\#(UUID().uuidString)","name":"图层 1","visible":true,"locked":false,"opacity":1,"isMaster":false}]"#
        check((try? JSONDecoder().decode([OwlLayer].self, from: Data(legacy.utf8)))?.count == 1, "legacy payload decodes")

        if failures > 0 { print("OwlLayerLogicTests \(failures) failures"); exit(1) }
        print("OwlLayerLogicTests PASS")
    }
}
