import SwiftUI
import PencilKit

/// ZoomNotes-style bookmarks: saved views (page + point + zoom), not just pages.
/// Saving keeps where the reader is now; tapping one goes back to exactly that view.
struct OwlViewBookmarksPanel: View {
    @ObservedObject var session: EditorSession
    @State private var bookmarks: [OwlViewBookmark] = []
    @State private var managing = false
    @State private var renaming: OwlViewBookmark?
    @State private var draft = ""
    @State private var status: String?
    @State private var holdSeconds: Double = 4
    @State private var loops = false
    @State private var fitPageFirst = false
    @State private var showingTimeline = false
    @State private var transitionSeconds: Double = OwlPresentationConfig.load().transition
    @State private var autoPlay = OwlPresentationConfig.load().autoPlay
    @State private var replayGroup = 0
    @State private var replayGroups: [[Int]] = []
    @State private var replayPageID: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            rule
            if bookmarks.isEmpty {
                VStack(spacing: Space.x2) {
                    Image(systemName: "bookmark").font(.title2).foregroundStyle(Color.textSecondary)
                    Text("还没有视图书签。\n先把页面移到想保存的位置和缩放，再点「保存当前视图」。")
                        .font(.subheadline).foregroundStyle(Color.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(Space.x4)
            } else {
                List {
                    ForEach(bookmarks) { bookmark in
                        row(bookmark)
                            .listRowBackground(Color.board)
                            .listRowInsets(EdgeInsets(top: 1, leading: Space.x3, bottom: 1, trailing: Space.x3))
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { remove(bookmark) } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button { beginRename(bookmark) } label: { Label("改名", systemImage: "pencil") }
                                    .tint(Color.accentColor)
                                Button { updateView(bookmark) } label: { Label("更新视野", systemImage: "eye") }
                            }
                    }
                    .onMove { from, to in
                        bookmarks.move(fromOffsets: from, toOffset: to)
                        persist()
                    }
                    .onDelete { offsets in
                        bookmarks.remove(atOffsets: offsets)
                        persist()
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(managing ? .active : .inactive))
                .accessibilityIdentifier("editor.bookmarks.list")
            }
            if showingTimeline, !bookmarks.isEmpty {
                rule
                timeline
            }
            rule
            footer
        }
        .frame(idealWidth: 366, maxWidth: 400, idealHeight: 460, maxHeight: 600)
        .background(Color.board)
        .foregroundStyle(Color.ink)
        .onAppear {
            bookmarks = OwlViewBookmarks.all(notebook: session.document.id)
            let config = OwlPresentationConfig.load()
            holdSeconds = config.hold; loops = config.loops
            fitPageFirst = config.fitPageFirst; transitionSeconds = config.transition
            autoPlay = config.autoPlay
            // 打开即播放 (spec G05): start at once when configured.
            let firstOpen = !session.bookmarkAutoPlayChecked
            session.bookmarkAutoPlayChecked = true
            if firstOpen, config.autoPlay, !bookmarks.isEmpty, session.bookmarkPlayback == nil {
                session.startBookmarkPlayback(bookmarks, holdSeconds: holdSeconds,
                                              loops: loops, fitPageFirst: fitPageFirst)
                dismiss()
            }
        }
        .onDisappear {
            OwlPresentationConfig(hold: holdSeconds, transition: transitionSeconds, loops: loops,
                                  autoPlay: autoPlay, fitPageFirst: fitPageFirst).save()
        }
        .notice("书签名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            OwlField("名称", text: $draft)
            OwlAction("取消", role: .cancel) { renaming = nil }
            OwlAction("保存") {
                if let renaming, let index = bookmarks.firstIndex(where: { $0.id == renaming.id }) {
                    let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty {
                        bookmarks[index].name = name
                        persist()
                    }
                }
                renaming = nil
            }
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("视图书签").font(.headline).foregroundStyle(Color.onPrimaryCloth)
                    .accessibilityAddTraits(.isHeader)
                Text("保存当前页、位置和缩放，点一下回到那个视图")
                    .font(.caption).foregroundStyle(Color.onPrimaryCloth)
            }
            Spacer(minLength: 0)
            Button("完成") { dismiss() }
                .foregroundStyle(Color.onPrimaryCloth)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("editor.bookmarks.done")
        }
        .padding(.horizontal, Space.x3)
        .frame(minHeight: 54)
        .background { Rectangle().fill(Color.primaryCloth).clothWeave(in: Rectangle()) }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let status {
                Text(status).font(.footnote).foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, Space.x2)
                    .accessibilityIdentifier("editor.bookmarks.status")
            }
            if !bookmarks.isEmpty {
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: Space.x2) {
                        Stepper("停留 \(Int(holdSeconds)) 秒", value: Binding(get: { holdSeconds }, set: changeDefaultHold),
                                in: 1...60, step: 1)
                            .font(.caption)
                            .fixedSize()
                        Toggle("循环", isOn: $loops).font(.caption).fixedSize()
                        Toggle("先缩整页", isOn: $fitPageFirst).font(.caption).fixedSize()
                        Stepper("转场 \(Int(transitionSeconds)) 秒", value: $transitionSeconds, in: 0...10, step: 1)
                            .font(.caption).fixedSize()
                        Toggle("打开即播", isOn: $autoPlay).font(.caption).fixedSize()
                        Button(showingTimeline ? "收起时间轴" : "时间轴") { showingTimeline.toggle() }
                            .font(.caption)
                            .accessibilityIdentifier("editor.bookmarks.timeline.toggle")
                        Spacer(minLength: 0)
                        Button {
                            OwlPresentationConfig(hold: holdSeconds, transition: transitionSeconds,
                                                  loops: loops, autoPlay: autoPlay,
                                                  fitPageFirst: fitPageFirst).save()
                            session.startBookmarkPlayback(bookmarks, holdSeconds: holdSeconds,
                                                          loops: loops, fitPageFirst: fitPageFirst)
                            dismiss()
                        } label: {
                            Label("按书签演示", systemImage: "play.rectangle.fill")
                        }
                        .buttonStyle(.owlLuna(.primary, compact: true))
                        .accessibilityIdentifier("editor.bookmarks.play")
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.vertical, Space.x2)
            }
            // Handwriting replay by group (spec G05): jump to a middle
            // frame; the canvas swaps only the difference.
            HStack(spacing: Space.x2) {
                Button(replayGroups.isEmpty ? "手写回放（按组）" : "回放第 \(replayGroup + 1)/\(replayGroups.count) 组") {
                    loadReplay()
                }
                .buttonStyle(.owlLuna(.secondary, compact: true))
                .accessibilityIdentifier("editor.bookmarks.replay")
                if !replayGroups.isEmpty {
                    Button("上一组") { stepReplay(-1) }.font(.caption)
                    Button("下一组") { stepReplay(1) }.font(.caption)
                    Button("结束回放") {
                        session.canvas?.showReplay(nil, at: 0)
                        replayGroups = []
                    }.font(.caption)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, Space.x2)
            HStack(spacing: 0) {
                Button(action: saveCurrent) {
                    Label("保存当前视图", systemImage: "bookmark.fill")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .accessibilityIdentifier("editor.bookmarks.save")
                if !bookmarks.isEmpty {
                    Button { managing.toggle() } label: {
                        Label(managing ? "完成排序" : "管理", systemImage: managing ? "checkmark" : "line.3.horizontal")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .accessibilityIdentifier("editor.bookmarks.manage")
                }
            }
            .font(.subheadline)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Space.x3)
    }

    private var rule: some View { Rectangle().fill(Color.hairline).frame(height: 1).allowsHitTesting(false) }

    private func row(_ bookmark: OwlViewBookmark) -> some View {
        let page = session.document.index(of: bookmark.place.pageID)
        return Button {
            guard renaming == nil, !managing else { return }
            session.jump(to: bookmark)
            dismiss()
        } label: {
            HStack(spacing: Space.x3) {
                bookmarkThumbnail(bookmark)
                Image(systemName: "bookmark.fill").foregroundStyle(Color.accentColor).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(bookmark.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(detail(bookmark, page: page))
                        .font(.caption.monospacedDigit()).foregroundStyle(Color.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                    .foregroundStyle(Color.textSecondary)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(page == nil)
        // Long-press the name to rename in place (spec G05); updating the
        // saved view is the separate swipe action above.
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            if !managing { beginRename(bookmark) }
        })
        .accessibilityHint(Text(page == nil ? "这一页已被删除" : "回到保存的视图，长按改名"))
        .accessibilityActions {
            Button("改名") { beginRename(bookmark) }
            Button("更新视野") { updateView(bookmark) }
            Button("删除") { remove(bookmark) }
        }
    }

    private func detail(_ bookmark: OwlViewBookmark, page: Int?) -> String {
        let zoom = String(format: "%.1f", bookmark.place.zoom)
        let when = bookmark.createdAt.formatted(date: .abbreviated, time: .shortened)
        guard let page else { return "原页已删除 · \(when)" }
        let layers = bookmark.layerVisibility.map { visibility in
            " · 图层 \(visibility.values.filter { $0 }.count)/\(visibility.count) 显示"
        } ?? ""
        let hold = bookmark.holdSeconds.map { " · 停留 \(Int($0)) 秒" } ?? ""
        let extras = OwlBookmarkExtrasStore.get(bookmark.id)
        let rotation = extras.rotationDegrees != 0 ? " · 旋转 \(Int(extras.rotationDegrees))°" : ""
        let transition = extras.transitionSeconds.map { " · 转场 \(Int($0)) 秒" } ?? ""
        return "第 \(page + 1) 页 · 缩放 \(zoom)×\(rotation)\(layers)\(hold)\(transition) · \(when)"
    }

    private func saveCurrent() {
        guard let place = session.place else {
            status = "现在还读不到当前视图，稍后再试。"
            return
        }
        let page = session.document.index(of: place.pageID).map { $0 + 1 } ?? session.currentPage + 1
        var bookmark = OwlViewBookmark(name: "第 \(page) 页视图 \(bookmarks.count + 1)", place: place)
        bookmark.layerVisibility = session.currentLayerVisibility()
        bookmarks.append(bookmark)
        persist()
        status = "已保存「\(bookmark.name)」（含当前图层显示）。点它回到这个位置、缩放和图层；长按改名，左滑可更新视野。"
        UISelectionFeedbackGenerator().selectionChanged()
        if let status { LegacyAccessibility.Announcement(status).post() }
    }

    private func beginRename(_ bookmark: OwlViewBookmark) {
        draft = bookmark.name
        renaming = bookmark
    }

    private func remove(_ bookmark: OwlViewBookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
        persist()
    }

    private func loadReplay() {
        guard let page = session.shownPage else { return }
        Task { @MainActor in
            let ink = await session.document.ink(page.id)
            replayGroups = OwlHandwritingReplay.groups(in: ink)
            replayPageID = page.id
            replayGroup = 0
            if replayGroups.isEmpty {
                status = "这一页还没有可回放的手写。"
            } else {
                OwlHandwritingReplay.show(group: 0, groups: replayGroups,
                                          pageID: page.id, ink: ink, canvas: session.canvas)
                status = "手写回放共 \(replayGroups.count) 组，未写到的笔迹淡淡显示。"
            }
        }
    }

    private func stepReplay(_ delta: Int) {
        guard let pageID = replayPageID, !replayGroups.isEmpty else { return }
        replayGroup = min(max(replayGroup + delta, 0), replayGroups.count - 1)
        Task { @MainActor in
            let ink = await session.document.ink(pageID)
            OwlHandwritingReplay.show(group: replayGroup, groups: replayGroups,
                                      pageID: pageID, ink: ink, canvas: session.canvas)
        }
    }

    private func persist() {
        OwlViewBookmarks.save(bookmarks, notebook: session.document.id)
    }

    /// Replace the saved view (and layer visibility) with where the reader
    /// is now, keeping the name — separate from renaming (spec G05).
    private func updateView(_ bookmark: OwlViewBookmark) {
        guard let place = session.place,
              let index = bookmarks.firstIndex(where: { $0.id == bookmark.id }) else {
            status = "现在还读不到当前视图，稍后再试。"
            return
        }
        bookmarks[index].place = place
        bookmarks[index].layerVisibility = session.currentLayerVisibility()
        persist()
        status = "已把「\(bookmark.name)」更新为当前视图和图层。"
    }

    @ViewBuilder
    private func bookmarkThumbnail(_ bookmark: OwlViewBookmark) -> some View {
        if let index = session.document.index(of: bookmark.place.pageID) {
            OwlBookmarkThumbnail(document: session.document, page: session.document.pages[index])
                .frame(width: 40, height: 52)
        } else {
            RoundedRectangle(cornerRadius: 4).fill(Color.well).frame(width: 40, height: 52)
        }
    }

    // MARK: Timeline

    /// Bookmarks on a time ruler: block width is the stay, position is the
    /// timeline start. Drag a block to move its start (locked blocks stay
    /// put); overlaps tint red and are named, instead of silently pushing
    /// neighbours. Playback follows this order when any block is placed.
    private var timeline: some View {
        let scale: CGFloat = 26 // points per second
        let placed = OwlBookmarkPlayback.placed(bookmarks, hold: holdSeconds)
            .sorted { ($0.timelineStart ?? 0) < ($1.timelineStart ?? 0) }.map { bookmark in
            (bookmark: bookmark, start: bookmark.timelineStart ?? 0,
             hold: bookmark.holdSeconds ?? holdSeconds)
        }
        let total = max(placed.map { $0.start + $0.hold }.max() ?? holdSeconds, holdSeconds)
        let overlaps = placed.indices.filter { index in
            placed.indices.contains(index + 1)
                && placed[index].start + placed[index].hold > placed[index + 1].start + 0.01
        }
        return VStack(alignment: .leading, spacing: Space.x2) {
            Text("演示时间轴（拖动色块改开始时间，点锁固定）")
                .font(.caption.weight(.semibold)).foregroundStyle(Color.ink)
            ScrollView(.horizontal, showsIndicators: false) {
                ZStack(alignment: .topLeading) {
                    ForEach(0...Int(total.rounded(.up)), id: \.self) { second in
                        VStack(spacing: 2) {
                            Text("\(second)s").font(.caption2.monospacedDigit())
                                .foregroundStyle(Color.textSecondary)
                            Rectangle().fill(Color.hairline).frame(width: 1, height: 10)
                        }
                        .offset(x: CGFloat(second) * scale)
                    }
                    ForEach(placed.indices, id: \.self) { index in
                        timelineBlock(placed[index].bookmark, start: placed[index].start,
                                      hold: placed[index].hold, scale: scale,
                                      overlapping: overlaps.contains(index))
                    }
                }
                .frame(width: CGFloat(total) * scale + 60, height: 92, alignment: .topLeading)
                .padding(.horizontal, Space.x2)
            }
            if !overlaps.isEmpty {
                Text("有色块重叠：播放时后一个会在前一个停留结束前开始，拖开或改停留秒数。")
                    .font(.caption).foregroundStyle(Color.red)
            }
            Text("色段：深色为转场，浅色为停留。")
                .font(.caption2).foregroundStyle(Color.textSecondary)
            ScrollView {
                LazyVStack {
                    ForEach(bookmarks) { bookmark in
                        HStack(spacing: Space.x2) {
                            Text(bookmark.name).font(.caption).lineLimit(1)
                            Spacer()
                            Stepper("旋转 \(Int(OwlBookmarkExtrasStore.get(bookmark.id).rotationDegrees))°",
                                    value: Binding(get: { OwlBookmarkExtrasStore.get(bookmark.id).rotationDegrees },
                                                   set: { setExtras(bookmark, rotation: $0) }),
                                    in: 0...270, step: 90)
                                .font(.caption).fixedSize()
                            Stepper("停留 \(Int(bookmark.holdSeconds ?? holdSeconds)) 秒",
                                    value: Binding(get: { bookmark.holdSeconds ?? holdSeconds },
                                                   set: { value in setHold(bookmark, seconds: value) }),
                                    in: 1...60, step: 1)
                                .font(.caption).fixedSize()
                                .disabled(bookmark.timelineLocked == true)
                        }
                    }
                }
            }
            .frame(minHeight: 46, maxHeight: 116)
        }
        .padding(.horizontal, Space.x3)
        .padding(.vertical, Space.x2)
        .frame(maxHeight: 300)
        .accessibilityIdentifier("editor.bookmarks.timeline")
    }

    private func timelineBlock(_ bookmark: OwlViewBookmark, start: Double, hold: Double,
                               scale: CGFloat, overlapping: Bool) -> some View {
        let locked = bookmark.timelineLocked == true
        return HStack(spacing: 2) {
            Text(bookmark.name).font(.caption2.weight(.semibold)).lineLimit(1)
            Button {
                setLocked(bookmark, locked: !locked)
            } label: {
                Image(systemName: locked ? "lock.fill" : "lock.open")
                    .font(.caption2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(locked ? "解锁时间轴位置" : "锁定时间轴位置"))
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 6)
        .frame(width: max(CGFloat(hold) * scale - 3, 44), height: 34, alignment: .leading)
        .background {
            // Transition segment (darker) then stay segment (lighter).
            HStack(spacing: 0) {
                Color.accentColor.opacity(overlapping ? 0.55 : 0.5)
                    .frame(width: min(CGFloat(transitionSeconds) * scale, max(CGFloat(hold) * scale - 3, 44)))
                (overlapping ? Color.red : Color.accentColor).opacity(0.22)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor.opacity(0.6)) }
        .offset(x: CGFloat(start) * scale, y: 30)
        .gesture(
            DragGesture(minimumDistance: 4)
                .onEnded { value in
                    guard !locked else { return }
                    let moved = max(0, start + Double(value.translation.width / scale))
                    setTimelineStart(bookmark, seconds: (moved * 2).rounded() / 2)
                }
        )
        .accessibilityLabel(Text("\(bookmark.name)，\(Int(start)) 秒开始，停留 \(Int(hold)) 秒\(locked ? "，已锁定" : "")"))
    }

    private func changeDefaultHold(_ seconds: Double) {
        if let reason = OwlBookmarkPlayback.conflict(before: bookmarks, after: bookmarks,
                                                     hold: holdSeconds, newHold: seconds) {
            status = reason
            return
        }
        holdSeconds = seconds
        status = nil
    }

    private func setHold(_ bookmark: OwlViewBookmark, seconds: Double) {
        var proposal = bookmarks
        if let reason = OwlBookmarkPlayback.edit(&proposal, id: bookmark.id, hold: holdSeconds, duration: seconds) {
            status = reason
            return
        }
        bookmarks = proposal
        persist()
        status = nil
    }

    /// Per-bookmark override （单书签覆盖）: rotation + transition, separate
    /// from rename and from updating the saved view.
    private func setExtras(_ bookmark: OwlViewBookmark, rotation: Double? = nil, transition: Double?? = nil) {
        var extras = OwlBookmarkExtrasStore.get(bookmark.id)
        if let rotation { extras.rotationDegrees = rotation }
        if let transition { extras.transitionSeconds = transition }
        OwlBookmarkExtrasStore.set(extras, for: bookmark.id)
        status = "「\(bookmark.name)」旋转 \(Int(extras.rotationDegrees))°\(extras.transitionSeconds.map { "，转场 \(Int($0)) 秒" } ?? "")。"
    }

    private func setTimelineStart(_ bookmark: OwlViewBookmark, seconds: Double) {
        var proposal = bookmarks
        if let reason = OwlBookmarkPlayback.edit(&proposal, id: bookmark.id, hold: holdSeconds, start: seconds) {
            status = reason
            return
        }
        bookmarks = proposal
        persist()
        status = "「\(bookmark.name)」移到 \(seconds.formatted()) 秒开始，播放按时间轴顺序。"
    }

    private func setLocked(_ bookmark: OwlViewBookmark, locked: Bool) {
        guard let index = bookmarks.firstIndex(where: { $0.id == bookmark.id }) else { return }
        if locked {
            // Pin both the current position and the effective duration even
            // before the first drag or a later change to the global stay.
            let placement = OwlBookmarkPlayback.placed(bookmarks, hold: holdSeconds)[index]
            bookmarks[index].timelineStart = placement.timelineStart
            bookmarks[index].holdSeconds = placement.holdSeconds ?? holdSeconds
        }
        bookmarks[index].timelineLocked = locked
        persist()
    }
}

/// A page thumbnail for a bookmark row.
private struct OwlBookmarkThumbnail: View {
    @ObservedObject var document: NotebookDocument
    let page: NotebookPage
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(Color.well)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.hairline) }
        .task(id: "\(page.id)-\(page.inkHash ?? "")") { image = await document.thumbnail(for: page) }
        .accessibilityHidden(true)
    }
}

// MARK: - G05 presentation config, bookmark extras, handwriting replay

/// Global presentation settings (spec G05 播放配置）, persisted so 打开即播
/// and the rest survive relaunch. A single bookmark may override hold,
/// transition, rotation and layer visibility.
struct OwlPresentationConfig: Codable, Equatable {
    var hold: Double = 4
    var transition: Double = 1
    var loops = false
    var autoPlay = false
    var fitPageFirst = false
    static func load(defaults: UserDefaults = .standard) -> OwlPresentationConfig {
        guard let data = defaults.data(forKey: "owlPresentationConfig"),
              let config = try? JSONDecoder().decode(OwlPresentationConfig.self, from: data)
        else { return OwlPresentationConfig() }
        return config
    }
    func save(defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: "owlPresentationConfig")
        }
    }
}

struct OwlBookmarkExtras: Codable, Equatable {
    var rotationDegrees: Double = 0
    var transitionSeconds: Double?
}

enum OwlBookmarkExtrasStore {
    private static let key = "owlBookmarkExtras"
    static func get(_ id: UUID, defaults: UserDefaults = .standard) -> OwlBookmarkExtras {
        guard let data = defaults.data(forKey: key),
              let map = try? JSONDecoder().decode([String: OwlBookmarkExtras].self, from: data)
        else { return OwlBookmarkExtras() }
        return map[id.uuidString] ?? OwlBookmarkExtras()
    }
    static func set(_ extras: OwlBookmarkExtras, for id: UUID, defaults: UserDefaults = .standard) {
        var map: [String: OwlBookmarkExtras] = [:]
        if let data = defaults.data(forKey: key) {
            map = (try? JSONDecoder().decode([String: OwlBookmarkExtras].self, from: data)) ?? [:]
        }
        map[id.uuidString] = extras
        if let data = try? JSONEncoder().encode(map) { defaults.set(data, forKey: key) }
    }
}

/// Handwriting replay by recorded time or by group (spec G05 手写回放）:
/// strokes are grouped by writing bursts; jumping to a middle frame first
/// computes the visible set at that moment, so finished strokes are never
/// redrawn and untimed content stays as a static base.
enum OwlHandwritingReplay {
    /// Stroke indices grouped by bursts (gap > `gap` seconds starts a new
    /// group), in writing order.
    static func groups(in ink: PKDrawing, gap: TimeInterval = 2) -> [[Int]] {
        let order = ink.strokes.indices.sorted {
            ink.strokes[$0].path.creationDate < ink.strokes[$1].path.creationDate
        }
        var groups: [[Int]] = []
        var last: Date?
        for index in order {
            let date = ink.strokes[index].path.creationDate
            if let last, date.timeIntervalSince(last) <= gap, !groups.isEmpty {
                groups[groups.count - 1].append(index)
            } else {
                groups.append([index])
            }
            last = date
        }
        return groups
    }

    /// Strokes visible after `group` groups have been redrawn.
    static func visible(groups: [[Int]], through group: Int) -> Set<Int> {
        Set(groups.prefix(max(group + 1, 0)).flatMap { $0 })
    }

    /// A timeline the existing canvas replay can show: a synthetic entry
    /// spanning the ink's own recorded times.
    static func timeline(pageID: UUID, ink: PKDrawing) -> ReplayTimeline? {
        guard let first = ink.strokes.map(\.path.creationDate).min(),
              let last = ink.strokes.map(\.path.creationDate).max() else { return nil }
        var entry = RecordingEntry(id: UUID(), file: "", createdAt: last,
                                   duration: max(last.timeIntervalSince(first), 0.1))
        entry.startedAt = first
        return ReplayTimeline(recording: entry, drawings: [pageID: ink])
    }

    /// Show the frame at a group boundary on the canvas (jump without
    /// redrawing finished strokes: the canvas swaps only the difference).
    @MainActor
    static func show(group: Int, groups: [[Int]], pageID: UUID, ink: PKDrawing,
                     canvas: EditorCanvasControlling?) {
        guard let timeline = timeline(pageID: pageID, ink: ink) else { return }
        let shown = visible(groups: groups, through: group)
        let lastDate = shown.compactMap { ink.strokes.indices.contains($0) ? ink.strokes[$0].path.creationDate : nil }.max()
        let firstDate = ink.strokes.map(\.path.creationDate).min() ?? .now
        canvas?.showReplay(timeline, at: lastDate.map { $0.timeIntervalSince(firstDate) } ?? 0)
    }
}
