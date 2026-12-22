import SwiftUI

/// Bookmark presentation (spec G05): play the saved views in list or
/// timeline order, each with its own zoom and layer visibility, then put
/// the working view back exactly as it was.
extension EditorSession {
    /// Current layer visibility, for a bookmark to save or a stop to restore.
    func currentLayerVisibility() -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: OwlLayers.layers(notebook: document.id).map { ($0.id.uuidString, $0.visible) })
    }

    func applyLayerVisibility(_ visibility: [String: Bool]?) {
        guard let visibility, !visibility.isEmpty else { return }
        var layers = OwlLayers.layers(notebook: document.id)
        var changed = false
        for index in layers.indices {
            if let visible = visibility[layers[index].id.uuidString], layers[index].visible != visible {
                layers[index].visible = visible
                changed = true
            }
        }
        if changed {
            OwlLayers.save(layers, notebook: document.id)
            canvas?.refreshItemViews()
        }
    }

    func startBookmarkPlayback(_ bookmarks: [OwlViewBookmark], holdSeconds: Double,
                               loops: Bool, fitPageFirst: Bool) {
        let ordered = OwlBookmarkPlayback.ordered(bookmarks, hold: holdSeconds)
            .filter { document.index(of: $0.place.pageID) != nil }
        guard !ordered.isEmpty else {
            owlEditNotice = "没有可播放的书签（书签的页面可能已被删除）"
            return
        }
        stopBookmarkPlayback(restoring: false, leavingPresenting: false)
        bookmarkPlayback = OwlBookmarkPlayback(
            bookmarks: ordered, holdSeconds: holdSeconds, loops: loops,
            fitPageFirst: fitPageFirst,
            restorePlace: place, restoreLayers: currentLayerVisibility())
        if mode != .presenting { enter(.presenting) }
        showBookmarkPlayback(at: 0)
        scheduleBookmarkAdvance()
        LegacyAccessibility.Announcement("按书签演示开始，共 \(ordered.count) 个书签").post()
    }

    /// Stop and, unless told otherwise, restore the pre-presentation view
    /// and layer visibility.
    func stopBookmarkPlayback(restoring: Bool = true, leavingPresenting: Bool = true) {
        guard let playback = bookmarkPlayback else { return }
        bookmarkPlaybackTask?.cancel()
        bookmarkPlaybackTask = nil
        bookmarkPlaybackGeneration += 1
        bookmarkViewTask?.cancel()
        bookmarkViewTask = nil
        bookmarkPlayback = nil
        if leavingPresenting, mode == .presenting { enter(.writing) }
        if restoring {
            applyLayerVisibility(playback.restoreLayers)
            if let restorePlace = playback.restorePlace {
                // Let the presenting exit settle its own scroll first.
                bookmarkViewTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled, let self, self.bookmarkPlayback == nil,
                          let index = self.document.index(of: restorePlace.pageID) else { return }
                    self.canvas?.restore(place: restorePlace)
                    self.pageDidChange(index)
                }
            }
            LegacyAccessibility.Announcement("演示停止，已恢复演示前的视图和图层").post()
        }
    }

    func stepBookmarkPlayback(_ delta: Int) {
        guard var playback = bookmarkPlayback else { return }
        let next = playback.index + delta
        guard playback.bookmarks.indices.contains(next) else { return }
        playback.index = next
        bookmarkPlayback = playback
        showBookmarkPlayback(at: next)
        scheduleBookmarkAdvance()
    }

    func toggleBookmarkPlaybackPause() {
        guard var playback = bookmarkPlayback else { return }
        playback.paused.toggle()
        bookmarkPlayback = playback
        if playback.paused {
            bookmarkPlaybackTask?.cancel()
            bookmarkPlaybackTask = nil
            bookmarkPlaybackGeneration += 1
        } else {
            scheduleBookmarkAdvance()
        }
        LegacyAccessibility.Announcement(playback.paused ? "演示暂停" : "演示继续").post()
    }

    private func showBookmarkPlayback(at index: Int) {
        guard let playback = bookmarkPlayback, playback.bookmarks.indices.contains(index) else { return }
        // The timer is rearmed immediately after a slide is shown. It
        // must never invalidate the pending view restore for that slide.
        bookmarkViewTask?.cancel()
        let bookmark = playback.bookmarks[index]
        if playback.fitPageFirst, let pageIndex = document.index(of: bookmark.place.pageID) {
            canvas?.present(page: pageIndex)
            let delay = min(0.45, max(0, playback.stay(for: index) * 0.5))
            bookmarkViewTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, self.bookmarkPlayback?.current?.id == bookmark.id,
                      self.document.index(of: bookmark.place.pageID) != nil else { return }
                self.applyLayerVisibility(bookmark.layerVisibility)
                self.canvas?.restore(place: bookmark.place)
                if let pageIndex = self.document.index(of: bookmark.place.pageID) {
                    self.pageDidChange(pageIndex)
                }
            }
        } else {
            applyLayerVisibility(bookmark.layerVisibility)
            canvas?.restore(place: bookmark.place)
            if let pageIndex = document.index(of: bookmark.place.pageID) {
                pageDidChange(pageIndex)
            }
        }
        LegacyAccessibility.Announcement(
            "书签 \(index + 1)/\(playback.bookmarks.count)：\(bookmark.name)").post()
    }

    private func scheduleBookmarkAdvance() {
        bookmarkPlaybackTask?.cancel()
        guard let playback = bookmarkPlayback, !playback.paused else { return }
        bookmarkPlaybackGeneration += 1
        let generation = bookmarkPlaybackGeneration
        let stay = max(playback.stay(for: playback.index), 0.5)
        bookmarkPlaybackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(stay))
            guard !Task.isCancelled, let self,
                  self.bookmarkPlaybackGeneration == generation,
                  var current = self.bookmarkPlayback, !current.paused else { return }
            if current.index + 1 < current.bookmarks.count {
                current.index += 1
                self.bookmarkPlayback = current
                self.showBookmarkPlayback(at: current.index)
                self.scheduleBookmarkAdvance()
            } else if current.loops {
                current.index = 0
                self.bookmarkPlayback = current
                self.showBookmarkPlayback(at: 0)
                self.scheduleBookmarkAdvance()
            } else {
                self.stopBookmarkPlayback(restoring: true)
            }
        }
    }
}
