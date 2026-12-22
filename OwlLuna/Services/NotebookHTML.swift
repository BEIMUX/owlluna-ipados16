import UIKit
@preconcurrency import AVFoundation

/// A portable, self-contained reader, not a new editable notebook format.
/// Only local notebook-owned media bytes are embedded; online providers keep
/// their authentication, playback controls, availability and embedding rules.
enum NotebookHTML {
    private struct Asset {
        var id: String
        var title: String
        var url: URL
        var video: Bool
    }

    enum Failure: LocalizedError {
        case empty, asset(String), tooLarge, needsChoice
        var errorDescription: String? {
            switch self {
            case .needsChoice: "预计超过 150 MB。请在导出面板选择压缩副本、排除本地音视频或减少选页。"
            case .empty: "没有可导出的页面。"
            case .asset(let title): "无法读取或转换「\(title)」。请先在笔记中确认该媒体能播放，再重新导出。没有生成缺少媒体的文件。"
            case .tooLarge: "这个单文件 HTML 超过 240 MB。为了避免收件人的浏览器打不开，请少选几页，或先换成较小的视频。没有生成不完整的文件。"
            }
        }
    }

    /// Suggested budget (spec H03 容量）: over this the reader is offered a
    /// compressed copy or excluding media, never a silent ZIP.
    static let budget = 150 * 1_000_000

    struct Estimate: Equatable, Sendable {
        var bytes: Int
        var decodePeakBytes: Int
        var mediaBytes: Int
        var overBudget: Bool { bytes > budget }
        var summary: String {
            "预计约 \(bytes / 1_000_000) MB（媒体 \(mediaBytes / 1_000_000) MB，Base64 约增三分之一；解码峰值约 \(decodePeakBytes / 1_000_000) MB）\(overBudget ? "，超过 150 MB 建议预算" : "")"
        }
    }

    static func canIncludeLibrary(_ input: NotebookExporter.Input, area: NotebookExporter.Options.Area) -> Bool {
        area == .everything && input.includeObjectMedia && input.includeObjectLinks &&
            Set(input.pages.map(\.id)) == Set(input.allPages.map(\.id))
    }

    /// The estimate and the writer share the same page filters, media scope,
    /// hotspot precedence and file identity. One poster and several time
    /// chips referring to the same movie only cost one encoded payload.
    static func estimate(_ input: NotebookExporter.Input,
                         area: NotebookExporter.Options.Area = .pageOnly) -> Estimate {
        let assets = input.package.assetsDirectory
        let routing = ExportLinks(input), labels = LinkTitles(pages: input.allPages)
        var seen = Set<MediaKey>()
        var bytes = 0
        func add(_ url: URL, video: Bool) {
            guard validFile(url, in: assets), seen.insert(MediaKey(url: url, video: video)).inserted else { return }
            bytes += (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        }
        func addSource(_ source: OwlVideoSource) {
            if case .local = source.location, let url = source.url(in: assets) { add(url, video: true) }
        }
        func addTarget(_ target: ExportLinks.Destination) {
            switch target {
            case .recording(let entry): add(assets.appending(path: entry.file), video: false)
            case .video(let source, _): addSource(source)
            default: break
            }
        }
        if input.includeEntireMediaLibrary && canIncludeLibrary(input, area: area) {
            for entry in input.recordings { addTarget(.recording(entry)) }
            for source in input.videos?.sources ?? [] { addSource(source) }
        }
        if input.includeObjectMedia {
            for original in input.pages {
                if Task.isCancelled { break }
                let (filtered, ink) = input.exportContent(for: original)
                let page = Whiteboard.exportPage(filtered, ink: ink, includingSurroundings: area == .everything)
                for item in page.items {
                    guard ExportLinks.visibleBox(item, pageSize: page.size) != nil else { continue }
                    if let file = item.localVideoFile { add(assets.appending(path: file), video: true) }
                    if let link = routing.hotspotLink(for: item) {
                        if ExportLinks.rect(item, link: link, pageSize: page.size, title: labels.title(for: link)) != nil {
                            addTarget(routing.destination(link))
                        }
                    } else {
                        for time in routing.timeTargets(for: item, pageID: page.id) { addTarget(time.target) }
                    }
                }
            }
        }
        let total = input.pages.count * 900_000 + bytes + bytes / 3
        return Estimate(bytes: total, decodePeakBytes: total + bytes, mediaBytes: bytes)
    }

    private struct MediaKey: Hashable {
        let url: URL
        let video: Bool
    }

    private static func validFile(_ url: URL, in directory: URL) -> Bool {
        guard url.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path,
              !url.lastPathComponent.hasPrefix("."),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    static func export(_ input: NotebookExporter.Input, options: NotebookExporter.Options,
                       choice: OverBudget = .ask,
                       progress: @escaping @Sendable (Double) async -> Void) async throws -> URL {
        guard !input.pages.isEmpty else { throw Failure.empty }
        try Task.checkCancellation()
        let sized = estimate(input, area: options.area)
        try Task.checkCancellation()
        guard !sized.overBudget || choice != .ask else { throw Failure.needsChoice }
        return try await ExportFolder.make(.export) { directory in
            let url = directory.appending(path: NotebookExporter.fileName(input.title, extension: "html"))
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }

            var out = Writer(file: file)
            let nonce = UUID().uuidString
            let routing = ExportLinks(input), labels = LinkTitles(pages: input.allPages)
            let numbers = input.numbers
            let packageAssets = input.package.assetsDirectory
            var assets: [String: Asset] = [:]
            var mediaRows: [String: String] = [:]
            var mediaOrder: [String] = []
            let excludeMedia = choice == .excludeMedia
            let compress = choice == .compress

            func register(_ destination: ExportLinks.Destination) {
                if excludeMedia {
                    // Pages/links/time text stay; media bytes are left out
                    // by the reader's explicit choice, with the degrade
                    // wording in the file.
                    switch destination {
                    case .recording(let entry):
                        let id = "audio-" + entry.id.uuidString
                        if mediaRows[id] == nil {
                            mediaOrder.append(id)
                            mediaRows[id] = "<span>\(escape(entry.name))（未内嵌，请在原笔记播放）</span>"
                        }
                    case .video(let source, _):
                        let id = "video-" + source.id.uuidString
                        if mediaRows[id] == nil {
                            mediaOrder.append(id)
                            if case .local = source.location {
                                mediaRows[id] = "<span>\(escape(source.displayTitle))（未内嵌，请在原笔记播放）</span>"
                            } else {
                                mediaRows[id] = action(destination, title: source.displayTitle, style: "")
                            }
                        }
                    default: break
                    }
                    return
                }
                switch destination {
                case .recording(let entry):
                    let id = "audio-" + entry.id.uuidString
                    guard assets[id] == nil else { return }
                    let title = entry.name
                    let url = packageAssets.appending(path: entry.file)
                    assets[id] = Asset(id: id, title: title, url: url, video: false)
                    mediaOrder.append(id)
                    mediaRows[id] = action(destination, title: title, style: "")
                case .video(let source, _):
                    let id = "video-" + source.id.uuidString
                    guard mediaRows[id] == nil else { return }
                    let title = source.displayTitle
                    if case .local = source.location, let url = source.url(in: packageAssets) {
                        assets[id] = Asset(id: id, title: title, url: url, video: true)
                    }
                    let start = OwlVideoBookmark(sourceID: source.id, episode: source.initialEpisode,
                                                 milliseconds: Int64(min(max(source.initialSeconds.flatMap { $0.isFinite ? $0 : nil } ?? 0, 0), 315_360_000) * 1_000),
                                                 pageID: input.pages[0].id)
                    mediaOrder.append(id)
                    mediaRows[id] = action(.video(source, start), title: title, style: "")
                default: break
                }
            }

            // Whole notebook exports include the video/recording lists too. A
            // range includes only the media referenced by visible page chips.
            if input.includeEntireMediaLibrary && canIncludeLibrary(input, area: options.area) {
                for entry in input.recordings { register(.recording(entry)) }
                for source in input.videos?.sources ?? [] {
                    register(.video(source, OwlVideoBookmark(sourceID: source.id, milliseconds: 0, pageID: input.pages[0].id)))
                }
            }

            // Links to pages outside this export degrade to a tappable note
            // (see `action`'s unavailable case), never a wrong jump and never
            // a failed file; say so up front in the file itself.
            let outsideLinks = routing.outsideLinkCount(in: options.area)
            try out.write(head(title: input.title.orUntitled, nonce: nonce, outsideLinks: outsideLinks))
            try out.write("<nav aria-label=\"页面\"><ul>")
            for page in input.pages {
                let label = page.bookmarkTitle(number: numbers[page.id] ?? 1)
                try out.write("<li><a href=\"#page-\(page.id.uuidString)\">\(escape(label))</a></li>")
            }
            try out.write("</ul></nav>")
            // Capture metadata from the same clipped, layer-filtered objects
            // that emit visible hotspots. Never rescan the unfiltered manifest.
            var exportedPages: [[String: Any]] = []
            var exportedLinks: [[String: Any]] = []
            try out.write("<main>")

            for (index, original) in input.pages.enumerated() {
                try Task.checkCancellation()
                let (exported, ink) = input.exportContent(for: original)
                let page = Whiteboard.exportPage(exported, ink: ink, includingSurroundings: options.area == .everything)
                let label = original.bookmarkTitle(number: numbers[original.id] ?? index + 1)
                guard page.size.width.isFinite, page.size.height.isFinite, page.size.width > 0, page.size.height > 0 else {
                    throw ImportError.unreadable
                }
                let png = autoreleasepool {
                    PageRenderer.image(of: page, ink: ink, assets: packageAssets, width: page.size.width,
                                       scale: Whiteboard.scale(for: page.size, wanted: compress ? 1 : 2,
                                                               limit: compress ? 1600 : 3200), links: labels,
                                       paper: options.paper, evenHighlights: options.evenHighlights, originalPaper: exported.size).pngData()
                }
                guard let png else { throw ImportError.unreadable }
                let ratio = Double(page.size.width / page.size.height)
                let width = Int(min(1_200, max(160, page.size.width)))
                try out.write("""
                <section class="page" id="page-\(page.id.uuidString)" aria-label="\(escape(label))">
                <h2>\(escape(label))</h2>
                <div class="sheet" style="width:\(width)px;aspect-ratio:\(ratio)">
                <img loading="lazy" alt="\(escape(label))" src="data:image/png;base64,
                """)
                try out.writeBase64(png)
                try out.write("\">")
                exportedPages.append(["id": page.id.uuidString, "number": numbers[page.id] ?? 0,
                    "title": page.bookmark ?? "", "day": page.day ?? "",
                    "width": Double(page.size.width), "height": Double(page.size.height)])
                var choices: [String] = []
                for item in page.items {
                    try Task.checkCancellation()
                    guard let box = ExportLinks.visibleBox(item, pageSize: page.size) else { continue }
                    let style = position(box, on: page.size)
                    if let file = item.localVideoFile, input.includeObjectMedia, !excludeMedia {
                        let id = "video-file-" + item.id.uuidString
                        if assets[id] == nil {
                            assets[id] = Asset(id: id, title: item.localVideoTitle ?? "本地视频",
                                               url: packageAssets.appending(path: file), video: true)
                            mediaOrder.append(id)
                            mediaRows[id] = "<button type=\"button\" data-local=\"\(id)\" data-seconds=\"0\" data-title=\"\(escape(item.localVideoTitle ?? "本地视频"))\">\(escape(item.localVideoTitle ?? "本地视频"))</button>"
                        }
                        try out.write("<button type=\"button\" class=\"spot\" style=\"\(style)\" data-local=\"\(id)\" data-seconds=\"0\" data-title=\"\(escape(item.localVideoTitle ?? "本地视频"))\" aria-label=\"播放本地视频\"></button>")
                    }
                    if let link = routing.hotspotLink(for: item) {
                        guard let region = ExportLinks.rect(item, link: link, pageSize: page.size,
                                                            title: labels.title(for: link)) else { continue }
                        let target = routing.destination(link)
                        register(target)
                        exportedLinks.append(metadata(target, page: page.id, item: item.id, label: link.label))
                        try out.write(action(target, title: labels.title(for: link),
                                             style: position(region, on: page.size), excludeMedia: excludeMedia))
                        continue
                    }
                    let times = routing.timeTargets(for: item, pageID: page.id)
                    guard !times.isEmpty else { continue }
                    for time in times {
                        register(time.target)
                        exportedLinks.append(metadata(time.target, page: page.id, item: item.id, label: time.title))
                    }
                    if times.count == 1 {
                        try out.write(action(times[0].target, title: times[0].title, style: style, excludeMedia: excludeMedia))
                    } else {
                        let id = "times-\(index)-\(choices.count)"
                        let label = "播放此处 · \(times.count) 个时间点"
                        try out.write("<a class=\"spot\" style=\"\(style)\" href=\"#\(id)\" aria-label=\"\(label)\" title=\"\(label)\"></a>")
                        choices.append(timeChoices(times, id: id, pageID: page.id, excludeMedia: excludeMedia))
                    }
                }
                try out.write("</div>")
                for choice in choices { try out.write(choice) }
                try out.write("<p class=\"hint\"><a href=\"#top\">回到目录</a> · <button type=\"button\" data-back>上一处</button></p></section>")
                await progress(0.50 * Double(index + 1) / Double(input.pages.count))
            }
            try out.write("</main>")
            try out.write(dataBlock(title: input.title, pages: exportedPages,
                                    links: exportedLinks, bytes: sized.bytes))

            if !mediaOrder.isEmpty {
                try out.write("<section class=\"media\" aria-label=\"录音与视频\"><h2>录音与视频</h2><ul>")
                for key in mediaOrder {
                    if let row = mediaRows[key] { try out.write("<li>\(row)</li>") }
                }
                try out.write("</ul></section>")
            }

            // Binary chunks become one Blob only on playback, no repeated copy
            // per timestamp. The writer retains no large Base64 strings.
            let media = mediaOrder.compactMap { assets[$0] }
            var payloads: [MediaKey: String] = [:]
            for (index, asset) in media.enumerated() {
                try Task.checkCancellation()
                let key = MediaKey(url: asset.url, video: asset.video)
                if let original = payloads[key] {
                    try out.write("<template id=\"\(asset.id)\" data-ref=\"\(original)\"></template>")
                } else {
                    try await writeMedia(asset, in: directory, assets: packageAssets, compress: compress, to: &out)
                    payloads[key] = asset.id
                }
                await progress(0.50 + 0.48 * Double(index + 1) / Double(media.count))
            }

            try out.write(footer(nonce: nonce))
            try file.synchronize()
            try Task.checkCancellation()
            await progress(1)
            return url
        }
    }

    private static func writeMedia(_ asset: Asset, in directory: URL, assets: URL,
                                   compress: Bool, to out: inout Writer) async throws {
        let source = asset.url
        guard validFile(source, in: assets) else { throw Failure.asset(asset.title) }
        var generated: URL?
        defer { if let generated { try? FileManager.default.removeItem(at: generated) } }
        let file: URL, type: String
        if asset.video {
            let mp4 = directory.appending(path: "\(UUID().uuidString).mp4")
            generated = mp4
            try await webVideo(source, to: mp4, title: asset.title, compress: compress)
            file = mp4
            type = "video/mp4"
        } else {
            type = "audio/mp4"
            switch source.pathExtension.lowercased() {
            case "m4a": file = source
            case RecordingFile.recordingExtension:
                let m4a = directory.appending(path: "\(UUID().uuidString).m4a")
                generated = m4a
                do { try RecordingFile.remux(source, to: m4a) } catch { throw Failure.asset(asset.title) }
                file = m4a
            default: throw Failure.asset(asset.title)
            }
        }

        guard let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, bytes > 0 else { throw Failure.asset(asset.title) }
        try out.checkRoom(for: bytes)
        let read = try FileHandle(forReadingFrom: file)
        defer { try? read.close() }
        try out.write("<template id=\"\(asset.id)\" data-mime=\"\(type)\">")
        var readBytes = 0
        while let chunk = try read.read(upToCount: Writer.chunkSize), !chunk.isEmpty {
            try Task.checkCancellation()
            readBytes += chunk.count
            try out.write("<b>")
            try out.write(chunk.base64EncodedString())
            try out.write("</b>")
        }
        guard readBytes == bytes else { throw Failure.asset(asset.title) }
        try out.write("</template>")
    }

    /// The widely supported H.264 / AAC MP4 preset, rather than sending a
    /// QuickTime/HEVC camera file most recipients' browsers cannot decode.
    private static func webVideo(_ source: URL, to mp4: URL, title: String, compress: Bool) async throws {
        let asset = AVURLAsset(url: source)
        let preset = compress ? AVAssetExportPreset640x480 : AVAssetExportPreset1280x720
        guard let session = AVAssetExportSession(asset: asset, presetName: preset),
              session.supportedFileTypes.contains(.mp4) else { throw Failure.asset(title) }
        session.outputURL = mp4
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        let export = VideoExport(session: session)
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in export.start { done.resume() } }
        } onCancel: {
            export.cancel()
        }
        try Task.checkCancellation()
        guard session.status == .completed else { throw Failure.asset(title) }
    }

    /// Only AVFoundation's asynchronous start and documented cancel are
    /// called across threads. Configuration/status are confined to the writer.
    private final class VideoExport: @unchecked Sendable {
        private let session: AVAssetExportSession
        private let lock = NSLock()
        private var cancelled = false
        init(session: AVAssetExportSession) { self.session = session }
        func start(_ done: @escaping @Sendable () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            if cancelled { done() }
            else { session.exportAsynchronously(completionHandler: done) }
        }
        func cancel() {
            lock.lock()
            defer { lock.unlock() }
            cancelled = true
            session.cancelExport()
        }
    }

    private struct Writer {
        static let chunkSize = 3 * 65_536
        // Bound the recipient's HTML parse and decode, not just the exporter.
        static let limit = 240 * 1_000_000
        let file: FileHandle
        var bytes = 0

        func checkRoom(for binary: Int) throws {
            guard binary <= Self.limit, binary + (binary + 2) / 3 <= Self.limit - bytes else { throw Failure.tooLarge }
        }

        mutating func write(_ string: String) throws {
            let data = Data(string.utf8)
            guard data.count <= Self.limit - bytes else { throw Failure.tooLarge }
            try file.write(contentsOf: data)
            bytes += data.count
        }

        mutating func writeBase64(_ data: Data) throws {
            try checkRoom(for: data.count)
            var cursor = 0
            while cursor < data.count {
                try Task.checkCancellation()
                let end = min(cursor + Self.chunkSize, data.count)
                try write(data.subdata(in: cursor..<end).base64EncodedString())
                cursor = end
            }
        }
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func position(_ box: CGRect, on size: CGSize) -> String {
        func pct(_ x: CGFloat, _ full: CGFloat) -> Double { Double(x / full * 100) }
        return "left:\(pct(box.minX, size.width))%;top:\(pct(box.minY, size.height))%;width:\(pct(box.width, size.width))%;height:\(pct(box.height, size.height))%"
    }

    private static func timeChoices(_ times: [ExportLinks.TimeTarget], id: String,
                                    pageID: UUID, excludeMedia: Bool) -> String {
        let rows = times.map { time in
            "<li>" + action(time.target, title: time.title, style: "", excludeMedia: excludeMedia) + "</li>"
        }.joined()
        return """
        <section class="times" id="\(id)" tabindex="-1">
        <h3>选择播放时间</h3><ol>\(rows)</ol><a href="#page-\(pageID.uuidString)">返回本页</a>
        </section>
        """
    }

    private static func action(_ target: ExportLinks.Destination, title: String, style: String,
                               excludeMedia: Bool = false) -> String {
        let label = escape(title), overlay = !style.isEmpty
        let attrs = overlay ? " class=\"spot\" style=\"\(style)\" aria-label=\"\(label)\" title=\"\(label)\"" : ""
        let text = overlay ? "" : label
        let external = " target=\"_blank\" rel=\"noopener noreferrer\""
        func missing(_ message: String) -> String {
            let reason = escape(message)
            return overlay
                ? "<button type=\"button\" class=\"spot unavailable\" style=\"\(style)\" aria-label=\"\(label)：\(reason)\" title=\"\(reason)\" data-note=\"\(reason)\"></button>"
                : "<span>\(label)（\(reason)）</span>"
        }
        switch target {
        case .page(let id): return "<a\(attrs) href=\"#page-\(id.uuidString)\">\(text)</a>"
        case .web(let url): return "<a\(attrs) href=\"\(escape(url.absoluteString))\"\(external)>\(text)</a>"
        case .recording(let entry):
            if excludeMedia { return missing("此文件未包含录音，请打开原笔记播放。") }
            return "<button type=\"button\"\(attrs) data-local=\"audio-\(entry.id.uuidString)\" data-seconds=\"0\" data-title=\"\(escape(entry.name))\">\(text)</button>"
        case .video(let source, let mark):
            let playerTitle = escape(source.displayTitle + " · " + mark.chipLabel)
            if case .local = source.location {
                if excludeMedia { return missing("此文件未包含本地视频，请在原笔记打开 " + mark.chipLabel) }
                guard source.url(in: URL(fileURLWithPath: "/")) != nil else { return missing("找不到可播放的本地视频。") }
                return "<button type=\"button\"\(attrs) data-local=\"video-\(source.id.uuidString)\" data-seconds=\"\(mark.seconds)\" data-title=\"\(playerTitle)\">\(text)</button>"
            }
            guard let url = ExportLinks.webVideo(source, mark: mark) else {
                return missing("联网后打开：旧时间点没有记录播放列表中这一集的实际视频，请在 OwlLuna 中重新打点后导出。")
            }
            let link = escape(url.absoluteString)
            // The embed URL rides in data-frame only: no iframe exists (and
            // nothing is fetched from the provider) until the reader taps.
            if let embed = ExportLinks.bilibiliEmbed(source, mark: mark) {
                return "<a\(attrs) href=\"\(link)\"\(external) data-frame=\"\(escape(embed.absoluteString))\" data-provider=\"bilibili\" data-title=\"\(playerTitle)\">\(text)</a>"
            }
            if let embed = ExportLinks.youtubeEmbed(source, mark: mark) {
                return "<a\(attrs) href=\"\(link)\"\(external) data-frame=\"\(escape(embed.absoluteString))\" data-provider=\"youtube\" data-title=\"\(playerTitle)\">\(text)</a>"
            }
            if source.isWebCard == true { return "<a\(attrs) href=\"\(link)\"\(external)>\(text)</a>" }
            if case .direct(let url) = source.location {
                return "<a\(attrs) href=\"\(link)\"\(external) data-direct=\"\(escape(url.absoluteString))\" data-seconds=\"\(mark.seconds)\" data-title=\"\(playerTitle)\">\(text)</a>"
            }
            // A generic local file cannot supply YouTube's mandatory embedding
            // HTTP Referer. Link to the precise official watch URL instead.
            return "<a\(attrs) href=\"\(link)\"\(external)>\(text)</a>"
        case .unavailable(let message): return missing(message)
        }
    }

    private static func head(title: String, nonce: String, outsideLinks: Int = 0) -> String {
        let title = escape(title)
        let outsideNote = outsideLinks > 0
            ? "<p class=\"hint\">有 \(outsideLinks) 条链接指向未包含在本文件里的页面：保留了外观，点按会说明原因，不会跳到别的页面。</p>"
            : ""
        return """
        <!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; media-src blob: https:; frame-src https://player.bilibili.com https://www.bilibili.com https://www.youtube-nocookie.com https://www.youtube.com; style-src 'unsafe-inline'; script-src 'nonce-\(nonce)'; base-uri 'none'; form-action 'none'">
        <title>\(title)</title>
        <style>
        :root{font-family:system-ui,sans-serif;color:#292524;background:#faf8f4}
        body{max-width:1240px;margin:auto;padding:clamp(12px,3vw,32px)}
        h1,h2{overflow-wrap:anywhere} h2{font-size:1rem}
        .hint{color:#59534c} a{color:#135b8f} button{font:inherit;cursor:pointer}
        nav ul,.media ul{padding-left:1.5rem}
        .page{margin:1.5rem 0 2rem;scroll-margin-top:1rem}
        .page:target h2{color:#135b8f}
        .times{display:none;scroll-margin-top:1rem;background:#fffdf9;border:1px solid #cdc6ba;padding:1rem;overflow-wrap:anywhere}
        .times:target{display:block}.times h3{margin:0}.times li{margin:.65rem 0}
        .times a,.times button,[data-back]{display:inline-block;padding:.55rem .3rem}
        [data-back]{background:none;border:0;text-decoration:underline;color:#135b8f}
        .sheet{position:relative;max-width:100%;background:white;border-radius:2px;overflow:hidden;box-shadow:0 1px 9px #0002}
        .sheet img{width:100%;height:100%;position:absolute;inset:0}
        .spot{position:absolute;border:0;padding:0;background:none}
        .spot:hover,.spot:focus-visible{outline:2px solid #135b8f;outline-offset:-2px;background:#135b8f24}
        .unavailable:hover,.unavailable:focus-visible{outline-color:#8a6415}
        #player[hidden],#original[hidden]{display:none}
        #player{position:fixed;z-index:3;bottom:1rem;right:1rem;width:min(520px,calc(100vw - 2rem));max-height:80vh;overflow:auto;box-sizing:border-box;padding:.8rem;background:#fffdf9;border:1px solid #cdc6ba;border-radius:12px;box-shadow:0 12px 48px #0004}
        #player-head{display:flex;align-items:center;justify-content:space-between;gap:1rem}
        #original{display:block;margin:.6rem 0;padding:.8rem 1rem;border-radius:10px;background:#135b8f;color:#fff;font-weight:700;text-align:center;text-decoration:none}
        #original:active{background:#0d4670}
        #media-holder:not(:empty){margin-top:.4rem}
        #media-holder video,#media-holder iframe{display:block;width:100%;aspect-ratio:16/9;max-height:55vh;border:0;background:#111}
        #media-holder audio{width:100%}
        .frame-loading{margin:0;padding:1rem;background:#111;color:#f5f0e8;text-align:center}
        #player-status:empty{display:none}
        </style></head><body id="top"><h1>\(title)</h1>
        <p class="hint">点击页上的标签来跳转或播放。本地录音和视频可离线播放；在线视频需要联网，受平台和视频权限限制。本文件可能包含私密录音和视频，请确认后再分享。</p>
        \(outsideNote)
        <noscript>当前预览不允许播放交互式媒体。请把此文件保存后用浏览器打开。</noscript>
        """
    }

    private static func footer(nonce: String) -> String {
        """
        <aside id="player" aria-label="媒体播放器" hidden>
        <div id="player-head"><strong id="player-title"></strong><button id="close-player" type="button">关闭</button></div>
        <a id="original" href="#" target="_blank" rel="noopener noreferrer" hidden>▶ 在原站打开（从记录时间播放）</a>
        <div id="media-holder"></div>
        <p id="player-status" role="status"></p>
        </aside>
        <script nonce="\(nonce)">
        \(playerScript)
        </script></body></html>
        """
    }

    private static let playerScript = #"""
    (() => {
      "use strict";
      const byId = (id) => document.getElementById(id);
      const panel = byId("player"), holder = byId("media-holder"), heading = byId("player-title");
      const original = byId("original"), status = byId("player-status"), close = byId("close-player");
      let media = null, objectURL = null, opener = null, activeKey = null, revision = 0;

      function clear() {
        revision += 1;
        if (media) {
          media.pause();
          media.removeAttribute("src");
          media.load();
        }
        media = null;
        activeKey = null;
        holder.replaceChildren();
        if (objectURL) { URL.revokeObjectURL(objectURL); objectURL = null; }
      }
      function hide() {
        clear();
        panel.hidden = true;
        if (opener && opener.isConnected) opener.focus({ preventScroll: true });
      }
      function show(trigger, message = "") {
        opener = trigger;
        heading.textContent = trigger.dataset.title || trigger.getAttribute("aria-label") || "媒体播放器";
        status.textContent = message;
        original.hidden = !trigger.hasAttribute("href");
        original.href = original.hidden ? "#" : trigger.href;
        panel.hidden = false;
        close.focus({ preventScroll: true });
      }
      function blobFrom(asset) {
        const parts = Array.from(asset.content.children, (node) => {
          const chunk = atob(node.textContent);
          const bytes = new Uint8Array(chunk.length);
          for (let i = 0; i < bytes.length; i++) bytes[i] = chunk.charCodeAt(i);
          return bytes;
        });
        return new Blob(parts, { type: asset.dataset.mime });
      }
      function playAt(player, sec) {
        const request = ++revision;
        function seek() {
          if (media !== player || request !== revision) return;
          try {
            player.currentTime = Number.isFinite(player.duration) ? Math.min(sec, player.duration) : sec;
          } catch (_) {
            status.textContent = "这段媒体暂时无法定位时间，请用播放条手动跳转。";
          }
        }
        if (player.readyState >= 1) seek();
        else player.addEventListener("loadedmetadata", seek, { once: true });
        // Start the promise during the actual click, while Safari still has
        // user activation. Metadata can arrive later and seek before playback.
        player.play().catch(() => {
          if (media === player && request === revision) {
            status.textContent = player.error ? "这个浏览器无法解码此媒体，或网络视频当前不可用。" : "请点击播放按钮继续。";
          }
        });
      }

      // Return only to positions inside this notebook, even when opened
      // directly at a bookmark from another website.
      const places = [];
      document.addEventListener("click", (event) => {
        if (event.defaultPrevented || event.button || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
        const href = event.target.closest("a")?.getAttribute("href");
        if (href && href.startsWith("#") && href.length > 1 && href !== location.hash) {
          places.push(location.hash || "#top");
          if (places.length > 100) places.shift();
          return;
        }
        if (event.target.hasAttribute("data-back")) {
          location.hash = places.pop() || "#top";
          return;
        }
        const target = event.target.closest("[data-local],[data-frame],[data-direct],[data-note]");
        if (!target) return;
        event.preventDefault();
        if (target.dataset.note) { clear(); show(target, target.dataset.note); return; }
        if (target.dataset.frame) {
          clear();
          // A file:// page has no HTTP Referer to identify the embedder, so
          // YouTube in particular may refuse the inline player (error 153)
          // however the iframe is configured; say so up front and keep the
          // original-site button above the frame as the reliable path.
          const localFile = typeof location !== "undefined" && location.protocol === "file:";
          show(target, localFile && target.dataset.provider === "youtube"
            ? "本地文件打开时 YouTube 可能拒绝内嵌播放；如果下面空白，请点上方「在原站打开」。"
            : "若内嵌播放器空白、没有你要的字幕或清晰度，请点上方「在原站打开」。");
          const loading = document.createElement("p");
          loading.className = "frame-loading";
          loading.textContent = "正在加载内嵌播放器…如果一直空白，请点上方「在原站打开」。";
          holder.append(loading);
          const frame = document.createElement("iframe");
          frame.title = "内嵌播放器";
          // No sandbox: the providers' own embed code has none, and a
          // sandboxed frame can leave their player blank in Safari. The CSP
          // frame-src list still pins frames to Bilibili/YouTube hosts, and
          // the URL is built by the exporter, never taken from page content.
          frame.referrerPolicy = "strict-origin-when-cross-origin";
          frame.setAttribute("referrerpolicy", "strict-origin-when-cross-origin");
          frame.allow = "autoplay; encrypted-media; picture-in-picture; fullscreen";
          frame.allowFullscreen = true;
          frame.setAttribute("allowfullscreen", "");
          frame.addEventListener("load", () => loading.remove(), { once: true });
          // Lazy: the iframe is created and only now given its src, inside
          // the reader's tap, so autoplay keeps its user activation.
          frame.dataset.src = target.dataset.frame;
          holder.append(frame);
          frame.src = frame.dataset.src;
          return;
        }

        const requested = target.dataset.local;
        const local = (requested && byId(requested)?.dataset.ref) || requested;
        const key = local || target.dataset.direct;
        const sec = Math.max(0, Number(target.dataset.seconds) || 0);
        if (key && activeKey === key && media && !media.error) { show(target); playAt(media, sec); return; }
        clear();
        show(target);
        try {
          const asset = local ? byId(local) : null;
          if (local && !asset) throw new Error("Missing asset");
          const player = document.createElement(asset && asset.dataset.mime.startsWith("audio/") ? "audio" : "video");
          player.controls = true;
          player.setAttribute("controls", "");
          player.playsInline = true;
          player.setAttribute("playsinline", "");
          player.setAttribute("webkit-playsinline", "");
          player.preload = "auto";
          player.addEventListener("error", () => {
            if (media === player) status.textContent = "此浏览器无法播放。联网视频可以点上方「在原站打开」。";
          });
          if (asset) objectURL = URL.createObjectURL(blobFrom(asset));
          player.src = objectURL || target.dataset.direct;
          media = player;
          activeKey = key;
          holder.append(player);
          playAt(player, sec);
        } catch (_) {
          clear();
          status.textContent = "无法打开这个媒体。请在完整浏览器中打开 HTML 文件后重试。";
        }
      });
      close.addEventListener("click", hide);
      document.addEventListener("keydown", (event) => {
        if (event.key === "Escape" && !panel.hidden) hide();
      });
    })();
    """#
}


extension NotebookHTML {
    /// Reader choices when over budget: compressed copy or exclude media.
    enum OverBudget: String, CaseIterable, Sendable {
        case ask, compress, excludeMedia
        var title: String {
            switch self {
            case .ask: "暂不导出"
            case .compress: "压缩副本"
            case .excludeMedia: "排除媒体"
            }
        }
    }
    /// Embedded JSON data block: title, pages (viewport/bookmark/day),
    /// links with targets, and video/recording time points. Escaped so a
    /// title with angle brackets/quotes stays plain text.
    private static func metadata(_ destination: ExportLinks.Destination, page: UUID, item: UUID,
                                 label: String) -> [String: Any] {
        var row: [String: Any] = ["from": page.uuidString, "item": item.uuidString, "label": label]
        switch destination {
        case .page(let id): row["to"] = id.uuidString
        case .web(let url): row["url"] = url.absoluteString
        case .recording(let entry): row["recording"] = entry.id.uuidString
        case .video(let source, let mark):
            row["video"] = source.id.uuidString
            row["seconds"] = mark.seconds
            row["milliseconds"] = mark.milliseconds
            if let part = mark.episode { row["episode"] = part }
            if let id = mark.videoID { row["videoID"] = id }
        case .unavailable(let message): row["unavailable"] = message
        }
        return row
    }

    private static func dataBlock(title: String, pages: [[String: Any]],
                                  links: [[String: Any]], bytes: Int) -> String {
        let object: [String: Any] = ["title": title, "pages": pages, "links": links,
                                     "estimateMB": bytes / 1_000_000]
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let json = String(data: data, encoding: .utf8) else { return "" }
        let safe = json.replacingOccurrences(of: "</", with: "<\\/")
        return "<script type=\"application/json\" id=\"owl-data\">\(safe)</script>"
    }
}
