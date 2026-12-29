import Foundation

/// Video metadata is independent of OwlLuna's existing ink, PDF and audio records.
/// This file stays Foundation-only so Verification/OwlVideoModelsTests.swift can
/// compile it standalone with swiftc. Networking lives in OwlBilibiliAPI.swift.
struct OwlVideoLibrary: Codable, Equatable, Sendable {
    var sources: [OwlVideoSource] = []
    var bookmarks: [OwlVideoBookmark] = []

    func source(_ id: UUID) -> OwlVideoSource? { sources.first { $0.id == id } }

    func bookmarks(for pageID: UUID) -> [OwlVideoBookmark] {
        bookmarks.filter { $0.pageID == pageID }
    }
}

/// One part of a multi-part video, as reported by the Bilibili view API.
struct OwlEpisodeInfo: Codable, Equatable, Sendable, Identifiable {
    var page: Int
    var title: String
    var duration: Int?
    var id: Int { page }
}

struct OwlVideoSource: Codable, Equatable, Identifiable, Sendable {
    enum Location: Codable, Equatable, Sendable {
        case local(filename: String)
        case direct(url: URL)
        case bilibili(videoID: String, initialEpisode: Int)
        /// index is the 1-based playlist position the link pointed at (1 when absent).
        case youtube(videoID: String, playlistID: String?, initialIndex: Int)
    }

    let id: UUID
    var title: String
    var location: Location
    // Fields added after the first shipped format. All optional so libraries
    // written by older builds keep decoding.
    /// Real title fetched from the site; shown unless the user renamed the source.
    var remoteTitle: String?
    /// True once the user renames, so a later metadata fetch never overwrites it.
    var customTitle: Bool?
    var favorite: Bool?
    /// Cached part list from the Bilibili API (nil = not fetched yet).
    var episodes: [OwlEpisodeInfo]?
    /// The link exactly as pasted (after share-text extraction), for display/copy.
    var originalURL: String?
    /// Start offset carried by the pasted link (t= / start=), in seconds.
    var initialSeconds: Double?
    /// F09 普通网页课程卡: an ordinary web page kept as a course card
    /// (title + canonical address + hand-typed time + note). It is
    /// stored as .direct so older builds keep it as a plain link, but
    /// no automatic clock is ever claimed for it.
    var isWebCard: Bool?
    var webNote: String?
    /// Hand-typed position for a web card, integer ms (F09 手工时间).
    var manualMilliseconds: Int64?
    /// F07 imported SRT/VTT kept as a notebook asset beside the video.
    var captionFilename: String?
    var captionName: String?

    init(id: UUID, title: String, location: Location,
         remoteTitle: String? = nil, customTitle: Bool? = nil, favorite: Bool? = nil,
         episodes: [OwlEpisodeInfo]? = nil, originalURL: String? = nil,
         initialSeconds: Double? = nil, isWebCard: Bool? = nil,
         webNote: String? = nil, manualMilliseconds: Int64? = nil,
         captionFilename: String? = nil, captionName: String? = nil) {
        self.id = id
        self.title = title
        self.location = location
        self.remoteTitle = remoteTitle
        self.customTitle = customTitle
        self.favorite = favorite
        self.episodes = episodes
        self.originalURL = originalURL
        self.initialSeconds = initialSeconds
        self.isWebCard = isWebCard
        self.webNote = webNote
        self.manualMilliseconds = manualMilliseconds
        self.captionFilename = captionFilename
        self.captionName = captionName
    }

    private static let localExtensions: Set<String> = ["mp4", "mov", "m4v"]
    private static let remoteExtensions: Set<String> = ["mp4", "mov", "m4v", "m3u8"]
    static let biliHosts: Set<String> = ["www.bilibili.com", "m.bilibili.com", "bilibili.com"]
    static let youtubeHosts: Set<String> = ["www.youtube.com", "youtube.com", "m.youtube.com",
                                            "music.youtube.com", "www.youtube-nocookie.com",
                                            "youtube-nocookie.com"]

    var displayTitle: String {
        if customTitle == true { return title }
        if let remoteTitle, !remoteTitle.isEmpty { return remoteTitle }
        return title
    }

    var isFavorite: Bool { favorite == true }

    /// The part/index the link originally pointed at, for episodic sources.
    var initialEpisode: Int? {
        switch location {
        case .bilibili(_, let episode): return episode
        case .youtube(_, let playlist, let index): return playlist == nil ? nil : index
        case .local, .direct: return nil
        }
    }

    var isBilibili: Bool {
        if case .bilibili = location { return true }
        return false
    }

    var isYouTube: Bool {
        if case .youtube = location { return true }
        return false
    }

    var bilibiliID: String? {
        if case .bilibili(let videoID, _) = location { return videoID }
        return nil
    }

    var youtubeIDs: (videoID: String, playlistID: String?)? {
        if case .youtube(let videoID, let playlistID, _) = location { return (videoID, playlistID) }
        return nil
    }

    /// True when switching parts makes sense (multi-part Bilibili or a YouTube playlist).
    var hasEpisodes: Bool {
        switch location {
        case .bilibili: return (episodes?.count ?? 0) > 1
        case .youtube(_, let playlist, _): return playlist != nil
        case .local, .direct: return false
        }
    }

    /// Known total part count; nil until the API/playlist has reported it.
    var episodeTotal: Int? {
        guard isBilibili, let episodes, !episodes.isEmpty else { return nil }
        return episodes.count
    }

    func episodeTitle(_ episode: Int) -> String? {
        episodes?.first { $0.page == episode }?.title
    }

    static func local(filename: String, title: String) throws -> Self {
        guard validLocalFilename(filename) else { throw OwlVideoInputError.invalidLocalFilename }
        return Self(id: UUID(), title: shortTitle(title, otherwise: (filename as NSString).deletingPathExtension),
                    location: .local(filename: filename), customTitle: true)
    }

    /// Parse a pasted link. Short links and av… links need one network round
    /// trip before they become a source; see OwlVideoLinkParse.
    static func parseLink(_ text: String, title: String? = nil) throws -> OwlVideoLinkParse {
        let clean = extractLink(from: text)
        guard clean.utf8.count <= 4_096, clean.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              clean.rangeOfCharacter(from: .controlCharacters) == nil, !clean.contains("\\"),
              let info = URLComponents(string: clean), validHTTPS(info),
              let host = info.host?.lowercased() else { throw OwlVideoInputError.invalidLink }

        if host == "b23.tv" || host == "www.b23.tv" {
            guard let url = info.url else { throw OwlVideoInputError.invalidLink }
            return .shortLink(url)
        }

        if biliHosts.contains(host) {
            let parts = info.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard parts.count == 2, parts[0] == "video" else {
                throw OwlVideoInputError.invalidBilibiliLink
            }
            let episode = try episodeParam(info)
            let seconds = secondsParam(info)
            if validVideoID(parts[1]) {
                return .source(Self(id: UUID(),
                                    title: shortTitle(title, otherwise: "B站视频 " + parts[1]),
                                    location: .bilibili(videoID: parts[1], initialEpisode: episode),
                                    customTitle: title != nil ? true : nil,
                                    originalURL: clean, initialSeconds: seconds))
            }
            if let aid = avNumber(parts[1]) {
                return .bilibiliAID(aid: aid, episode: episode, seconds: seconds, originalURL: clean)
            }
            throw OwlVideoInputError.invalidBilibiliLink
        }

        if youtubeHosts.contains(host) || host == "youtu.be" {
            return .source(try youtubeSource(info: info, host: host, clean: clean, title: title))
        }

        // Direct media URLs are limited to public, queryless HTTPS links.
        if info.query == nil, info.fragment == nil, let url = info.url,
           remoteExtensions.contains(url.pathExtension.lowercased()) {
            return .source(Self(id: UUID(), title: shortTitle(title, otherwise: url.deletingPathExtension().lastPathComponent),
                                location: .direct(url: url), customTitle: title != nil ? true : nil,
                                originalURL: clean))
        }
        // F09: any other public HTTPS page becomes a 网页课程卡 instead
        // of an error — title + canonical address are kept, the time is
        // hand-typed, and no generic time parameter is assumed. The
        // credential checks in validHTTPS above still apply.
        guard let url = info.url else { throw OwlVideoInputError.unsupportedLink }
        return .source(Self(id: UUID(),
                            title: shortTitle(title, otherwise: host),
                            location: .direct(url: url), customTitle: title != nil ? true : nil,
                            originalURL: clean, initialSeconds: secondsParam(info),
                            isWebCard: true))
    }

    /// Convenience for links that need no resolution (used by tests and any
    /// caller that cannot do async work). Throws for b23.tv / av… links.
    static func fromLink(_ text: String, title: String? = nil) throws -> Self {
        switch try parseLink(text, title: title) {
        case .source(let source): return source
        case .shortLink: throw OwlVideoInputError.shortLinkNeedsResolution
        case .bilibiliAID: throw OwlVideoInputError.avLinkNeedsResolution
        }
    }

    /// Build a source once an av… link has been resolved to a BV id.
    static func bilibili(videoID: String, episode: Int, seconds: Double?,
                         originalURL: String?, title: String? = nil) -> Self {
        Self(id: UUID(), title: shortTitle(title, otherwise: "B站视频 " + videoID),
             location: .bilibili(videoID: videoID, initialEpisode: episode),
             customTitle: title != nil ? true : nil,
             originalURL: originalURL, initialSeconds: seconds)
    }

    private static func youtubeSource(info: URLComponents, host: String, clean: String,
                                      title: String?) throws -> Self {
        let parts = info.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let query = info.queryItems ?? []
        func param(_ name: String) -> String? { query.first { $0.name == name }?.value }
        // The official videoseries endpoint is a list, not a video called
        // "videoseries". A list is stored without guessing a first video ID.
        for name in ["v", "list", "index"] where query.filter({ $0.name == name }).count > 1 {
            throw OwlVideoInputError.invalidYouTubeLink
        }
        let series = parts == ["embed", "videoseries"]
        let listOnly = host != "youtu.be" && (parts == ["playlist"] || series)
        let playlistID = param("list").flatMap { validPlaylistID($0) ? $0 : nil }
        guard !query.contains(where: { $0.name == "list" }) || playlistID != nil,
              parts == ["watch"] || !query.contains(where: { $0.name == "v" }) else {
            throw OwlVideoInputError.invalidYouTubeLink
        }
        let videoID: String
        if listOnly {
            guard playlistID != nil, param("v") == nil else { throw OwlVideoInputError.invalidYouTubeLink }
            videoID = ""
        } else {
            let candidate: String?
            if host == "youtu.be" { candidate = parts.count == 1 ? parts.first : nil }
            else if parts == ["watch"] { candidate = param("v") }
            else if parts.count == 2, ["shorts", "live", "embed", "v"].contains(parts[0]) { candidate = parts[1] }
            else { candidate = nil }
            guard let candidate, validYouTubeID(candidate) else { throw OwlVideoInputError.invalidYouTubeLink }
            videoID = candidate
        }
        var index = 1
        if playlistID != nil, let field = query.first(where: { $0.name == "index" }) {
            guard let raw = field.value, raw.utf8.allSatisfy({ (48...57).contains($0) }),
                  let value = Int(raw), (0...10_000).contains(value) else {
                throw OwlVideoInputError.invalidEpisode
            }
            // Embedded playlists use a zero-based slot. Watch links use one-based numbering.
            index = series ? value + 1 : value
            guard validEpisode(index) else { throw OwlVideoInputError.invalidEpisode }
        }
        let fallback = listOnly ? "YouTube 播放列表" : "YouTube 视频 " + videoID
        return Self(id: UUID(), title: shortTitle(title, otherwise: fallback),
                    location: .youtube(videoID: videoID, playlistID: playlistID, initialIndex: index),
                    customTitle: title != nil ? true : nil,
                    originalURL: clean, initialSeconds: secondsParam(info))
    }

    /// A saved identity takes precedence over a playlist slot, even when
    /// reordering has moved the lesson. Only a list can open without an ID.
    struct YouTubeSelection: Equatable {
        let videoID: String
        let index: Int
        let byIndex: Bool
    }

    func youtubeSelection(requested: Int?, savedID: String?, timed: Bool) -> YouTubeSelection? {
        guard case .youtube(let id, let list, let initial) = location,
              list.map(Self.validPlaylistID) ?? true else { return nil }
        let index = requested ?? initial
        guard Self.validEpisode(index) else { return nil }
        if let savedID, !(id == "videoseries" && savedID == id) {
            guard Self.validYouTubeID(savedID) else { return nil }
            return YouTubeSelection(videoID: savedID, index: index, byIndex: false)
        }
        // Also recognise records written before videoseries was parsed.
        let onlyList = id.isEmpty || id == "videoseries"
        guard onlyList ? list != nil : Self.validYouTubeID(id) else { return nil }
        let byIndex = list != nil && (onlyList || (requested != nil && (requested != initial || !timed)))
        return YouTubeSelection(videoID: onlyList ? "" : id, index: index, byIndex: byIndex)
    }

    /// A manual timestamp may be made while watching externally. The
    /// pasted lesson may omit its list but must never name a different one.
    func manualYouTubeLesson(_ text: String) -> String? {
        guard let playlist = youtubeIDs?.playlistID,
              let pasted = try? Self.fromLink(text),
              let ids = pasted.youtubeIDs, Self.validYouTubeID(ids.videoID),
              ids.playlistID == nil || ids.playlistID == playlist else { return nil }
        return ids.videoID
    }

    /// Share sheets paste text like “【标题】 https://b23.tv/xxxx 复制打开…”.
    /// Pull the first HTTPS URL out of surrounding text; the extracted URL
    /// still goes through every validation below.
    static func extractLink(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil,
              let start = trimmed.range(of: "https://") else { return trimmed }
        var link = ""
        for character in trimmed[start.lowerBound...] {
            if character.isWhitespace || character == "\"" || character == "'" ||
               character == "”" || character == "’" || character == "」" || character == "】" {
                break
            }
            link.append(character)
        }
        // Trailing CJK punctuation from share text is never part of the URL.
        while let last = link.last, "。，、；：！？…·".contains(last) { link.removeLast() }
        return link.isEmpty ? trimmed : link
    }

    private static func episodeParam(_ info: URLComponents) throws -> Int {
        let requested = (info.queryItems ?? []).filter { $0.name == "p" }
        if requested.isEmpty { return 1 }
        guard requested.count == 1, let value = requested[0].value,
              let index = Int(value), validEpisode(index),
              value.utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw OwlVideoInputError.invalidEpisode
        }
        return index
    }

    /// t=96, t=1m30s, t=1h2m3s (Bilibili/YouTube) or start=96 (YouTube).
    static func secondsParam(_ info: URLComponents) -> Double? {
        let query = info.queryItems ?? []
        for name in ["t", "start", "time_continue"] {
            if let raw = query.first(where: { $0.name == name })?.value,
               let seconds = parseTimeOffset(raw) {
                return seconds
            }
        }
        if let fragment = info.fragment, fragment.hasPrefix("t=") {
            return parseTimeOffset(String(fragment.dropFirst(2)))
        }
        return nil
    }

    static func parseTimeOffset(_ raw: String) -> Double? {
        let text = raw.lowercased()
        if let plain = Double(text), plain >= 0, plain <= 315_360_000 { return plain }
        var total = 0.0
        var number = ""
        var sawUnit = false
        for character in text {
            if character.isNumber || character == "." {
                number.append(character)
            } else if character == "h" || character == "m" || character == "s" {
                guard let value = Double(number) else { return nil }
                total += value * (character == "h" ? 3600 : character == "m" ? 60 : 1)
                number = ""
                sawUnit = true
            } else {
                return nil
            }
        }
        if !number.isEmpty {
            guard sawUnit, let value = Double(number) else { return nil }
            total += value
        }
        guard sawUnit, total >= 0, total <= 315_360_000 else { return nil }
        return total
    }

    /// Canonical watch-page URL (panel display / copy link), or the file URL
    /// for local sources. Episode defaults to the one the link pointed at.
    func url(in mediaDirectory: URL, episode: Int? = nil) -> URL? {
        switch location {
        case .local(let filename):
            guard episode == nil, mediaDirectory.isFileURL, Self.validLocalFilename(filename) else { return nil }
            return mediaDirectory.appendingPathComponent(filename, isDirectory: false)
        case .direct(let url):
            guard episode == nil, let info = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  Self.validHTTPS(info) else { return nil }
            if isWebCard == true { return url }
            guard info.query == nil, info.fragment == nil,
                  Self.remoteExtensions.contains(url.pathExtension.lowercased()) else { return nil }
            return url
        case .bilibili(let videoID, let initial):
            let page = episode ?? initial
            guard Self.validVideoID(videoID), Self.validEpisode(page) else { return nil }
            var info = URLComponents()
            info.scheme = "https"
            info.host = "www.bilibili.com"
            info.path = "/video/\(videoID)/"
            info.queryItems = [URLQueryItem(name: "p", value: String(page))]
            return info.url
        case .youtube(let videoID, let playlistID, let initial):
            let listOnly = videoID.isEmpty || videoID == "videoseries"
            guard listOnly ? playlistID != nil : Self.validYouTubeID(videoID),
                  playlistID.map(Self.validPlaylistID) ?? true else { return nil }
            var info = URLComponents()
            info.scheme = "https"
            info.host = "www.youtube.com"
            info.path = listOnly ? "/playlist" : "/watch"
            var items = listOnly ? [] : [URLQueryItem(name: "v", value: videoID)]
            if let playlistID {
                items.append(URLQueryItem(name: "list", value: playlistID))
                let index = episode ?? initial
                if Self.validEpisode(index), index > 1 {
                    items.append(URLQueryItem(name: "index", value: String(index)))
                }
            }
            info.queryItems = items
            return info.url
        }
    }

    /// Link worth copying/sharing; nil for local files.
    func shareURL(episode: Int? = nil) -> URL? {
        if case .local = location { return nil }
        return url(in: URL(fileURLWithPath: "/"), episode: episode)
    }

    /// Subtitle line for the video panel: where it came from + which part.
    var panelSubtitle: String {
        switch location {
        case .local(let filename):
            return "本地文件 · \(filename)"
        case .direct(let url):
            if isWebCard == true {
                var text = "网页课程 · \(url.host ?? url.absoluteString) · 手动时间"
                if let manualMilliseconds {
                    text += " · " + OwlVideoTime.preciseLabel(milliseconds: manualMilliseconds)
                }
                return text
            }
            return url.absoluteString
        case .bilibili(let videoID, let initial):
            var text = "bilibili.com/video/\(videoID)"
            if let total = episodeTotal, total > 1 {
                text += " · 第\(initial)集 / 共\(total)集"
            } else if initial > 1 {
                text += " · 第\(initial)集"
            }
            return text
        case .youtube(let videoID, let playlistID, let initial):
            var text = videoID.isEmpty || videoID == "videoseries"
                ? "youtube.com/playlist" : "youtube.com/watch?v=\(videoID)"
            if playlistID != nil { text += initial > 1 ? " · 播放列表第\(initial)个" : " · 播放列表" }
            return text
        }
    }

    private static func validHTTPS(_ info: URLComponents) -> Bool {
        guard info.scheme?.lowercased() == "https", let host = info.host, !host.isEmpty,
              host.contains("."), info.user == nil, info.password == nil, info.port == nil else { return false }
        return !host.hasSuffix(".local") && !host.hasSuffix(".localhost") && !host.hasSuffix(".internal")
    }

    private static func validLocalFilename(_ name: String) -> Bool {
        let invalid = CharacterSet(charactersIn: "/\\:%").union(.controlCharacters)
        return !name.hasPrefix(".") && name.utf8.count <= 255
            && name.rangeOfCharacter(from: invalid) == nil
            && localExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    static func validVideoID(_ id: String) -> Bool {
        id.hasPrefix("BV") && id.utf8.count == 12 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }
    }

    static func avNumber(_ text: String) -> Int64? {
        guard text.hasPrefix("av") || text.hasPrefix("AV") else { return nil }
        let digits = text.dropFirst(2)
        guard !digits.isEmpty, digits.count <= 15,
              digits.allSatisfy({ $0.isNumber }), let value = Int64(digits), value > 0 else { return nil }
        return value
    }

    static func validYouTubeID(_ id: String) -> Bool {
        id != "videoseries" && id.utf8.count == 11 && readableStoredYouTubeID(id)
    }

    // Older notebooks allowed a wider range. Keep their anchors readable,
    // but validate again before navigation or export.
    static func readableStoredYouTubeID(_ id: String) -> Bool {
        (6...20).contains(id.utf8.count) && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || $0 == 45 || $0 == 95 // - _
        }
    }

    static func validPlaylistID(_ id: String) -> Bool {
        (10...64).contains(id.count) && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || $0 == 45 || $0 == 95
        }
    }

    static func validEpisode(_ index: Int) -> Bool { (1...10_000).contains(index) }

    private static func shortTitle(_ proposed: String?, otherwise fallback: String) -> String {
        let title = proposed?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return String((title.isEmpty ? fallback : title).prefix(256))
    }
}

/// Result of parsing a pasted link; two shapes need a network round trip first.
enum OwlVideoLinkParse: Equatable, Sendable {
    case source(OwlVideoSource)
    case shortLink(URL)
    case bilibiliAID(aid: Int64, episode: Int, seconds: Double?, originalURL: String)
}

/// Millisecond time arithmetic shared by 记时间点, 手工输入 and 起播.
/// Foundation-only so Verification/OwlVideoModelsTests.swift covers it.
enum OwlVideoTime {
    /// Stored unit is integer milliseconds (F06: 01:13.420 → 73420).
    static func milliseconds(seconds: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int64(min(seconds, 315_360_000) * 1_000 + 0.5)
    }

    /// Integer-second start parameters (Bilibili t=, YouTube start=) floor,
    /// never round: 201.8 s must request t=201 so the explanation at
    /// 201.0-201.8 is not skipped (F08). The stored ms keep full precision.
    static func startSecond(seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int(min(seconds, 315_360_000).rounded(.down))
    }

    static func startSecond(milliseconds: Int64) -> Int {
        Int(min(max(milliseconds, 0), 315_360_000_000) / 1_000)
    }

    /// "01:13.420" / "1:01:01.000" — the chip shows the stored ms (F06).
    static func preciseLabel(milliseconds: Int64) -> String {
        let ms = max(0, milliseconds)
        let s = ms / 1_000
        if s >= 3_600 {
            return String(format: "%lld:%02lld:%02lld.%03lld",
                          s / 3_600, s / 60 % 60, s % 60, ms % 1_000)
        }
        return String(format: "%02lld:%02lld.%03lld", s / 60, s % 60, ms % 1_000)
    }

    /// Manual entry when no player clock can be read (F08/F09):
    /// "03:21.800", "3:21", "1:02:03.5" or plain seconds "201.8".
    /// Returns integer ms (03:21.800 → 201800), nil for anything else.
    static func parseManualTime(_ text: String) -> Int64? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "：", with: ":")
        guard !clean.isEmpty, clean.count <= 16,
              clean.allSatisfy({ $0.isNumber || $0 == ":" || $0 == "." }) else { return nil }
        let parts = clean.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        // Only the last field may carry a fractional part.
        guard parts.dropLast().allSatisfy({ !$0.contains(".") && $0.count <= 3 }) else { return nil }
        let last = parts[parts.count - 1]
        let fields = last.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count <= 2, !fields[0].isEmpty, fields[0].count <= 6 else { return nil }
        var fractionMs: Int64 = 0
        if fields.count == 2 {
            let digits = fields[1]
            guard !digits.isEmpty, digits.count <= 3, let value = Int64(digits) else { return nil }
            fractionMs = value * [1_000, 100, 10, 1][digits.count]
        }
        var values: [Int64] = []
        for part in parts.dropLast() {
            guard let value = Int64(part) else { return nil }
            values.append(value)
        }
        guard let lastSeconds = Int64(fields[0]) else { return nil }
        values.append(lastSeconds)
        // Colon form: minutes/seconds fields stay under 60, so a typo
        // like 03:99 is rejected instead of silently becoming 04:39.
        if values.count >= 2, values[values.count - 1] >= 60 { return nil }
        if values.count == 3, values[1] >= 60 { return nil }
        var total: Int64 = 0
        for value in values { total = total * 60 + value }
        let result = total * 1_000 + fractionMs
        guard result >= 0, result <= 315_360_000_000 else { return nil }
        return result
    }
}

struct OwlVideoBookmark: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let sourceID: UUID
    let episode: Int?
    /// Click/manual moment, integer ms. Jump target; never overwritten by
    /// the (later) screenshot completion time (F06/F07).
    let milliseconds: Int64
    let pageID: UUID
    var label: String?
    /// Actual YouTube playlist item, if known from the official player.
    let videoID: String?
    /// A local movie placed directly from Photos, not a captured timestamp.
    let isVideoPlacement: Bool?
    /// Actual frame the screenshot landed on, when a frame was captured.
    /// Kept beside `milliseconds` so the one-frame claim is checkable;
    /// jumping still uses `milliseconds` (F07). Optional: old records
    /// written before this field decode as nil.
    var frameMilliseconds: Int64?
    /// "auto" (player clock) or "manual" (typed in, F08). Optional for
    /// the same old-record reason; nil means auto.
    var origin: String?
    /// F07: the raw CMTime numerator/timescale behind `milliseconds`
    /// for local media, kept beside the derived ms. Optional: web and
    /// older records have none.
    var cmValue: Int64?
    var cmTimescale: Int32?

    init(id: UUID = UUID(), sourceID: UUID, episode: Int? = nil,
         milliseconds: Int64, pageID: UUID, label: String? = nil,
         videoID: String? = nil, isVideoPlacement: Bool? = nil,
         frameMilliseconds: Int64? = nil, origin: String? = nil,
         cmValue: Int64? = nil, cmTimescale: Int32? = nil) {
        self.id = id
        self.sourceID = sourceID
        self.episode = episode
        self.milliseconds = max(0, milliseconds)
        self.pageID = pageID
        self.videoID = videoID.flatMap { OwlVideoSource.validYouTubeID($0) ? $0 : nil }
        self.isVideoPlacement = isVideoPlacement
        self.frameMilliseconds = frameMilliseconds.map { max(0, $0) }
        self.origin = origin == "manual" ? "manual" : (origin == nil ? nil : "auto")
        if let cmValue, let cmTimescale, cmTimescale > 0 {
            self.cmValue = cmValue
            self.cmTimescale = cmTimescale
        } else {
            self.cmValue = nil
            self.cmTimescale = nil
        }
        let text = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.label = text.isEmpty ? nil : String(text.prefix(256))
    }

    var seconds: TimeInterval { Double(max(0, milliseconds)) / 1_000 }
    var isManual: Bool { origin == "manual" }
    /// Chip/panel text carries the stored milliseconds: "01:13.420".
    var timeLabel: String { OwlVideoTime.preciseLabel(milliseconds: milliseconds) }

    /// Chip text on the page: just the part and the time, e.g. "P07 12:34.250".
    var chipLabel: String {
        if isVideoPlacement == true { return "▶ " + (label ?? "相册视频") }
        if let episode { return String(format: "P%02d %@", episode, timeLabel) }
        return timeLabel
    }
}

// MARK: - Remote metadata shapes (decoded here so tests can cover them)

/// GET https://api.bilibili.com/x/web-interface/view?bvid=… (or ?aid=…)
struct OwlBilibiliViewResponse: Decodable, Equatable, Sendable {
    var code: Int
    var message: String?
    var data: Payload?

    struct Payload: Decodable, Equatable, Sendable {
        var bvid: String?
        var aid: Int64?
        var title: String
        var pages: [Page]?

        struct Page: Decodable, Equatable, Sendable {
            var page: Int
            var part: String
            var duration: Int?
        }
    }

    /// Normalized metadata, or nil when the API reported an error.
    var info: OwlBilibiliInfo? {
        guard code == 0, let data else { return nil }
        let episodes = (data.pages ?? [])
            .filter { OwlVideoSource.validEpisode($0.page) }
            .map { OwlEpisodeInfo(page: $0.page,
                                  title: String($0.part.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256)),
                                  duration: $0.duration) }
            .sorted { $0.page < $1.page }
        return OwlBilibiliInfo(bvid: data.bvid,
                               title: String(data.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(256)),
                               episodes: episodes)
    }
}

struct OwlBilibiliInfo: Equatable, Sendable {
    var bvid: String?
    var title: String
    var episodes: [OwlEpisodeInfo]
}

/// GET https://api.bilibili.com/x/player/pagelist?bvid=…
/// Maps a part number to the cid the playurl / videoshot endpoints need.
struct OwlBilibiliPagelistResponse: Decodable, Equatable, Sendable {
    var code: Int
    var message: String?
    var data: [Page]?

    struct Page: Decodable, Equatable, Sendable {
        var cid: Int64
        var page: Int
    }

    func cid(forEpisode episode: Int) -> Int64? {
        guard code == 0 else { return nil }
        return data?.first { $0.page == episode }?.cid
    }
}

/// GET https://api.bilibili.com/x/player/playurl?bvid=…&cid=…&fnval=1&platform=html5
/// The html5 MP4 form: one or more plain MP4 segments (durl), used only to
/// pull a still frame for 截图 when the web player snapshot comes back black.
/// Playback itself stays in the official web player.
struct OwlBilibiliPlayURLResponse: Decodable, Equatable, Sendable {
    var code: Int
    var message: String?
    var data: Payload?

    struct Payload: Decodable, Equatable, Sendable {
        var durl: [Segment]?
    }

    struct Segment: Decodable, Equatable, Sendable {
        var order: Int?
        /// Segment length in milliseconds.
        var length: Int64?
        var url: String
        var backupURL: [String]?

        enum CodingKeys: String, CodingKey {
            case order, length, url
            case backupURL = "backup_url"
        }
    }

    /// Validated HTTPS segments in play order, with durations in seconds.
    var segments: [(url: URL, seconds: Double)] {
        guard code == 0, let durl = data?.durl else { return [] }
        let hosts = ["bilibili.com", "hdslb.com", "bilivideo.com", "bilivideo.cn", "bilivideo.net"]
        guard durl.count <= 512 else { return [] }
        let valid = durl.sorted { ($0.order ?? 0) < ($1.order ?? 0) }.compactMap { segment -> (url: URL, seconds: Double)? in
            guard let url = URL(string: segment.url), url.scheme?.lowercased() == "https",
                  let host = url.host?.lowercased(),
                  hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }),
                  url.port == nil || url.port == 443, url.user == nil, url.password == nil else { return nil }
            let seconds = Double(max(0, segment.length ?? 0)) / 1_000
            return (url, seconds)
        }
        // Do not silently drop a segment and shift subsequent time points.
        return valid.count == durl.count ? valid : []
    }

    /// The segment containing `seconds`, and the offset inside it.
    func segment(at seconds: Double) -> (url: URL, offset: Double)? {
        let all = segments
        guard !all.isEmpty else { return nil }
        var start = 0.0
        for segment in all {
            if segment.seconds <= 0 || seconds < start + segment.seconds {
                return (segment.url, max(0, seconds - start))
            }
            start += segment.seconds
        }
        let last = all[all.count - 1]
        return (last.url, max(0, min(seconds - (start - last.seconds), last.seconds)))
    }
}

/// GET https://api.bilibili.com/x/player/videoshot?bvid=…&cid=…&index=1
/// Progress-bar preview tiles (usually 160×90) packed into sprite sheets.
/// Last-resort screenshot source: blurry, but a real frame near the moment.
struct OwlBilibiliVideoshotResponse: Decodable, Equatable, Sendable {
    var code: Int
    var message: String?
    var data: Payload?

    struct Payload: Decodable, Equatable, Sendable {
        var imgXLen: Int
        var imgYLen: Int
        var imgXSize: Int
        var imgYSize: Int
        var image: [String]
        /// Capture times in seconds; index[0] is a placeholder 0, frame i
        /// (0-based) was captured at index[i + 1].
        var index: [Int]?

        enum CodingKeys: String, CodingKey {
            case image, index
            case imgXLen = "img_x_len"
            case imgYLen = "img_y_len"
            case imgXSize = "img_x_size"
            case imgYSize = "img_y_size"
        }
    }

    struct Tile: Equatable, Sendable {
        var sheet: URL
        var x: Int
        var y: Int
        var width: Int
        var height: Int
    }

    func tile(at seconds: Double) -> Tile? {
        guard code == 0, let data, data.imgXLen > 0, data.imgYLen > 0,
              data.imgXSize > 0, data.imgYSize > 0,
              let index = data.index, index.count > 1 else { return nil }
        let times = Array(index.dropFirst())
        // Latest frame at or before the moment; the first frame if earlier.
        var frame = 0
        for (i, time) in times.enumerated() where Double(time) <= seconds {
            frame = i
        }
        let perSheet = data.imgXLen * data.imgYLen
        let sheetIndex = frame / perSheet
        guard data.image.indices.contains(sheetIndex) else { return nil }
        var raw = data.image[sheetIndex]
        if raw.hasPrefix("//") { raw = "https:" + raw }
        guard let sheet = URL(string: raw), sheet.scheme == "https" else { return nil }
        let within = frame % perSheet
        return Tile(sheet: sheet,
                    x: (within % data.imgXLen) * data.imgXSize,
                    y: (within / data.imgXLen) * data.imgYSize,
                    width: data.imgXSize, height: data.imgYSize)
    }
}

/// GET https://www.youtube.com/oembed?url=…&format=json
struct OwlYouTubeOEmbedResponse: Decodable, Equatable, Sendable {
    var title: String
    var authorName: String?

    enum CodingKeys: String, CodingKey {
        case title
        case authorName = "author_name"
    }
}

enum OwlVideoInputError: LocalizedError, Equatable {
    case invalidLink
    case invalidBilibiliLink
    case invalidYouTubeLink
    case invalidEpisode
    case unsupportedLink
    case invalidLocalFilename
    case shortLinkNeedsResolution
    case avLinkNeedsResolution
    case shortLinkFailed(String)
    case metadataFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidLink: return "请输入不含用户名或密码的 HTTPS 视频链接。"
        case .invalidBilibiliLink: return "这不是 B 站视频链接。请粘贴视频页地址（带 BV 号或 av 号）或 b23.tv 短链接。"
        case .invalidYouTubeLink: return "请粘贴有效的 YouTube 视频或播放列表链接。"
        case .invalidEpisode: return "链接里的分集编号不正确。"
        case .unsupportedLink: return "这个链接读不了。请使用 B 站、YouTube、公开的 MP4/MOV/M4V/M3U8 地址，或普通网页课程链接。"
        case .invalidLocalFilename: return "只能导入 MP4、MOV 或 M4V 视频文件。"
        case .shortLinkNeedsResolution: return "b23.tv 短链接需要联网解析。"
        case .avLinkNeedsResolution: return "av 号链接需要联网换算成 BV 号。"
        case .shortLinkFailed(let detail): return "短链接解析失败：\(detail)"
        case .metadataFailed(let detail): return "没能获取视频信息：\(detail)"
        }
    }
}

/// Only tracks Bilibili exposes in the current anonymous playback context.
struct OwlBilibiliCaptionTrack: Decodable, Equatable, Identifiable, Sendable {
    var language: String
    var languageName: String?
    var address: String

    private enum CodingKeys: String, CodingKey {
        case language = "lan", languageName = "lan_doc", address = "subtitle_url"
    }

    var id: String { language }

    var displayName: String {
        let name = languageName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? String(language.prefix(32)) : String(name.prefix(48))
    }

    /// Distinguish AI tracks only when the service labels them as such;
    /// uploaded captions must not silently become "AI subtitles".
    var isAI: Bool {
        let code = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name = (languageName ?? "").lowercased().replacingOccurrences(of: " ", with: "")
        return code.hasPrefix("ai-") || name.contains("自动生成") || name.contains("ai字幕")
            || name.contains("autogenerated") || name.contains("auto-generated")
    }

    var publicURL: URL? {
        let absolute = address.hasPrefix("//") ? "https:" + address : address
        guard let parts = URLComponents(string: absolute),
              parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.port == nil,
              let host = parts.host?.lowercased(),
              ["hdslb.com", "bilibili.com", "bilivideo.com", "bilivideo.cn"]
                .contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        return parts.url
    }
}

struct OwlBilibiliCaptionListing: Decodable, Sendable {
    struct Metadata: Decodable, Sendable {
        struct Subtitle: Decodable, Sendable {
            let subtitles: [OwlBilibiliCaptionTrack]?
            let list: [OwlBilibiliCaptionTrack]?
        }
        let subtitle: Subtitle?
    }

    let code: Int
    let data: Metadata?

    var tracks: [OwlBilibiliCaptionTrack] {
        guard code == 0, let subtitle = data?.subtitle else { return [] }
        var seen = Set<String>()
        return (subtitle.subtitles ?? subtitle.list ?? []).prefix(64).filter {
            !$0.language.isEmpty && $0.publicURL != nil && seen.insert($0.id).inserted
        }
    }
}

struct OwlBilibiliCaptionCue: Decodable, Equatable, Sendable {
    let from: Double
    let to: Double
    let content: String
}

struct OwlBilibiliCaptionDocument: Decodable, Sendable {
    let body: [OwlBilibiliCaptionCue]

    var timeline: OwlBilibiliCaptionTimeline { OwlBilibiliCaptionTimeline(cues: body) }
}

struct OwlBilibiliCaptionTimeline: Sendable {
    private let cues: [OwlBilibiliCaptionCue]
    private let maxEnd: [Double]

    init(cues: [OwlBilibiliCaptionCue]) {
        self.cues = cues.prefix(40_000).compactMap { cue in
            let cleaned = Self.clean(cue.content)
            guard cue.from >= 0, cue.from.isFinite, cue.to.isFinite, cue.to > cue.from,
                  !cleaned.isEmpty else { return nil }
            return OwlBilibiliCaptionCue(from: cue.from, to: cue.to, content: cleaned)
        }.enumerated().sorted {
            $0.element.from == $1.element.from ? $0.offset < $1.offset : $0.element.from < $1.element.from
        }.map(\.element)
        var latest: Double = 0
        self.maxEnd = self.cues.map { cue in
            latest = max(latest, cue.to)
            return latest
        }
    }

    /// Time is half-open [from, to); some authored tracks overlap.
    func text(at time: Double) -> String? {
        guard time.isFinite, time >= 0 else { return nil }
        var lo = 0
        var hi = cues.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cues[mid].from <= time { lo = mid + 1 } else { hi = mid }
        }
        var texts: [String] = []
        while lo > 0, maxEnd[lo - 1] > time, texts.count < 8 {
            lo -= 1
            let cue = cues[lo]
            if cue.to > time && !texts.contains(cue.content) { texts.append(cue.content) }
        }
        let text = Self.clean(texts.reversed().joined(separator: "\n"))
        return text.isEmpty ? nil : text
    }

    static func clean(_ text: String) -> String {
        String(text.prefix(1200))
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum OwlBilibiliEmbed {
    /// The official embed's Clarity/Watch action can use a web link or the
    /// Bilibili app's video deep link. The caller hands off the canonical
    /// watch URL for the video already playing, not untrusted popup input.
    static func isWatchHandoff(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.port == nil else { return false }
        let scheme = parts.scheme?.lowercased(), host = parts.host?.lowercased()
        if scheme == "bilibili" { return host == "video" }
        if scheme == "https", host == "b23.tv" { return !url.path.isEmpty && url.path != "/" }
        return scheme == "https" && ["www.bilibili.com", "m.bilibili.com", "bilibili.com"].contains(host ?? "")
            && watchVideoID(url) != nil
    }

    /// The official watch page is the product that exposes its own player,
    /// settings, and user-dependent subtitle menu. It is deliberately not
    /// the limited player.bilibili.com share preview.
    static func watchURL(bvid: String, episode: Int, start: Int) -> URL? {
        guard OwlVideoSource.validVideoID(bvid), OwlVideoSource.validEpisode(episode),
              (0...315_360_000).contains(start) else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "www.bilibili.com"
        url.path = "/video/\(bvid)/"
        var items = [URLQueryItem(name: "p", value: String(episode))]
        if start > 0 { items.append(.init(name: "t", value: String(start))) }
        url.queryItems = items
        return url.url
    }

    static func isOfficialWatch(_ url: URL, expectedVideoID: String? = nil, expectedEpisode: Int? = nil) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.host?.lowercased() == "www.bilibili.com",
              parts.user == nil, parts.password == nil, parts.port == nil else { return false }
        guard let videoID = watchVideoID(url) else { return false }
        if let expectedVideoID, videoID != expectedVideoID { return false }
        if let expectedEpisode {
            let selected = parts.queryItems?.filter { $0.name == "p" } ?? []
            if selected.isEmpty { return expectedEpisode == 1 }
            guard selected.count == 1, let value = selected.first?.value, let episode = Int(value) else { return false }
            return episode == expectedEpisode
        }
        return true
    }

    private static func watchVideoID(_ url: URL) -> String? {
        // The first-party watch page may redirect to one localized path (e.g. /en/video/).
        // Do not extend the whitelist to other hosts, video IDs or episodes.
        var path = url.path.split(separator: "/")
        if path.count == 3, (2...12).contains(path[0].count),
           path[0].utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || $0 == 45 }) {
            path.removeFirst()
        }
        guard path.count == 2, path[0] == "video" else { return nil }
        let videoID = String(path[1])
        return OwlVideoSource.validVideoID(videoID) ? videoID : nil
    }

    static func matchesEmbed(_ url: URL, video: String, episode: Int) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.host?.lowercased() == "player.bilibili.com",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.path == "/player.html",
              OwlVideoSource.validVideoID(video), OwlVideoSource.validEpisode(episode) else { return false }
        let query = parts.queryItems ?? []
        let ids = query.filter { $0.name == "bvid" }
        let positions = query.filter { $0.name == "p" }
        guard ids.count == 1, ids.first?.value == video else { return false }
        if positions.isEmpty { return episode == 1 }
        return positions.count == 1 && positions.first?.value == String(episode)
    }

    /// https://player.bilibili.com/ documents p (1-based), t (seconds) and
    /// the standalone public player. Never return a /video/ watch page here.
    static func url(bvid: String, episode: Int, start: Int, autoplay: Bool) -> URL? {
        guard OwlVideoSource.validVideoID(bvid), OwlVideoSource.validEpisode(episode),
              (0...315_360_000).contains(start) else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "player.bilibili.com"
        url.path = "/player.html"
        var items = [
            URLQueryItem(name: "bvid", value: bvid),
            URLQueryItem(name: "p", value: String(episode)),
            URLQueryItem(name: "poster", value: "1"),
            URLQueryItem(name: "autoplay", value: autoplay ? "1" : "0")
        ]
        if start > 0 { items.append(URLQueryItem(name: "t", value: String(start))) }
        url.queryItems = items
        return url.url
    }
}

/// The last closed YouTube lesson, scoped to a single source. A stable video
/// ID keeps a resume point on the right lesson when the playlist is reordered.
struct OwlYouTubeResume: Codable, Equatable {
    let videoID: String
    let episode: Int
    let seconds: Double
    let rate: Double

    static func read(_ data: Data?) -> Self? {
        guard let data, let item = try? JSONDecoder().decode(Self.self, from: data),
              OwlVideoSource.validYouTubeID(item.videoID), (1...10_000).contains(item.episode),
              item.seconds > 1, item.seconds <= 315_360_000, (0.1...8).contains(item.rate) else { return nil }
        return item
    }
}

// Playlist positions change. Only restore after the player confirms the
// actual video. Keep the existing last-lesson record for cover reopens.
enum OwlPlaylistProgress {
    private static func key(_ source: UUID) -> String { "owlVideo.lessons.\(source.uuidString)" }

    static func lesson(_ source: UUID, videoID: String, in defaults: UserDefaults = .standard) -> OwlYouTubeResume? {
        guard let data = defaults.dictionary(forKey: key(source))?[videoID] as? Data,
              let value = OwlYouTubeResume.read(data), value.videoID == videoID else { return nil }
        return value
    }

    static func update(_ source: UUID, videoID: String, lesson: OwlYouTubeResume?,
                       in defaults: UserDefaults = .standard) {
        guard OwlVideoSource.validYouTubeID(videoID) else { return }
        var values = defaults.dictionary(forKey: key(source)) ?? [:]
        if let lesson {
            guard videoID == lesson.videoID, let data = try? JSONEncoder().encode(lesson),
                  OwlYouTubeResume.read(data) != nil else { return }
            values[videoID] = data
        } else {
            values.removeValue(forKey: videoID)
        }
        defaults.set(values, forKey: key(source))
    }

    static func clear(_ source: UUID, in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(source))
    }
}

/// A playlist may switch inside the official player before the host receives
/// the new index. Keep the last measured clock paired with its owning video
/// until we know which lesson replaced it. Never persist a requested seek.
struct OwlPlaylistCheckpoint {
    private var owner: String?
    private var point: OwlYouTubeResume?

    mutating func measure(videoID: String, episode: Int, seconds: Double, rate: Double,
                          duration: Double?, ended: Bool) {
        guard OwlVideoSource.validYouTubeID(videoID), OwlVideoSource.validEpisode(episode),
              seconds.isFinite, (0...315_360_000).contains(seconds), (0.1...8).contains(rate)
        else { return }
        owner = videoID
        let finished = ended || (duration.map { $0 > 0 && seconds >= $0 - 0.5 } ?? false)
        point = finished || seconds <= 1 ? nil :
            OwlYouTubeResume(videoID: videoID, episode: episode, seconds: seconds, rate: rate)
    }

    mutating func leave(source: UUID, videoID: String, in defaults: UserDefaults = .standard) {
        defer { self = Self() }
        guard owner == videoID else { return }
        OwlPlaylistProgress.update(source, videoID: videoID, lesson: point, in: defaults)
    }
}

/// The identity of one playback clock. Two seeks on the same episode
/// can finish in a different order even if they target the same second.
struct OwlVideoClockID: Equatable, Sendable {
    let load: UUID
    let navigation: UUID
    let seek: Int
    let episode: Int?
    let videoID: String?

    // The recorded lesson may be different from the visible one. Its
    // ordinal is then unknown and the original clock must stay unchanged.
    func markLesson(manualVideoID: String?) -> (episode: Int?, videoID: String?) {
        guard let manualVideoID, manualVideoID != videoID else { return (episode, videoID) }
        return (nil, manualVideoID)
    }
}

struct OwlVideoNoteRequest: Equatable, Sendable {
    enum Destination: Equatable, Sendable {
        case insert(capture: Bool)
        case bind(Set<UUID>)
    }
    let documentID: UUID
    let sourceID: UUID
    let pageID: UUID
    let clock: OwlVideoClockID
    let destination: Destination

    func matches(document: UUID, source: UUID?, clock current: OwlVideoClockID,
                 open: Bool, seeking: Bool, scrubbing: Bool) -> Bool {
        open && !seeking && !scrubbing && document == documentID &&
            source == sourceID && current == clock
    }
}

enum OwlWebSeek {
    /// Only a sample from a poll started after seekTo was accepted may
    /// finish a seek. The slider's optimistic position is never evidence.
    static func confirmed(target: Double, measured: Double?, requestedGeneration: Int,
                          sampledGeneration: Int?, seeking: Bool) -> Bool {
        guard requestedGeneration == sampledGeneration, !seeking, target.isFinite, target >= 0,
              let measured, measured.isFinite, measured >= 0 else { return false }
        return abs(measured - target) <= 0.5
    }
}

/// Local history is separate from seek offsets. A completed lesson has no
/// resume offset, but remains visible as watched after closing the notebook.
struct OwlWatchHistory: Codable, Equatable {
    struct Visit: Codable, Equatable {
        let episode: Int?
        let videoID: String?
        let seconds: Double
        let finished: Bool
        let date: Date
    }

    private(set) var visits: [Int: Visit] = [:]
    private(set) var last: Visit?

    static func key(_ source: UUID) -> String { "owlVideo.history.\(source.uuidString)" }

    static func read(_ source: UUID, in store: UserDefaults = .standard) -> Self {
        guard let bytes = store.data(forKey: key(source)),
              let value = try? JSONDecoder().decode(Self.self, from: bytes) else { return Self() }
        return value
    }

    static func clear(_ source: UUID, in store: UserDefaults = .standard) {
        store.removeObject(forKey: key(source))
    }

    @discardableResult
    static func record(_ source: UUID, episode: Int?, videoID: String?, seconds: Double,
                       duration: Double?, in store: UserDefaults = .standard) -> Bool {
        guard seconds.isFinite, seconds > 0, seconds <= 315_360_000,
              episode.map({ (1...10_000).contains($0) }) ?? true,
              videoID.map(OwlVideoSource.validYouTubeID) ?? true else { return false }
        var value = read(source, in: store)
        let finished = duration.map { $0.isFinite && $0 > 0 && seconds >= $0 - 0.5 } ?? false
        let visit = Visit(episode: episode, videoID: videoID, seconds: seconds, finished: finished, date: Date())
        // The same YouTube video may move to another position in the playlist.
        if let videoID, let episode,
           let old = value.visits.first(where: { $0.value.videoID == videoID })?.key, old != episode {
            value.visits.removeValue(forKey: old)
        }
        value.visits[episode ?? 0] = visit
        value.last = visit
        guard let data = try? JSONEncoder().encode(value) else { return false }
        store.set(data, forKey: key(source))
        return true
    }

    static func heading(source: OwlVideoSource, episode: Int?, playerTitle: String?) -> String {
        func clean(_ value: String?) -> String {
            (value ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        let title = clean(source.displayTitle)
        let player = clean(playerTitle)
        if let episode {
            let part = clean(source.episodeTitle(episode))
            if !part.isEmpty { return part }
            if source.isYouTube && !player.isEmpty && player != title { return player }
            if source.episodeTotal != 1 { return title.isEmpty ? "第 \(episode) 集" : "\(title) · 第 \(episode) 集" }
        }
        return title.isEmpty ? (player.isEmpty ? "视频笔记" : player) : title
    }
}
