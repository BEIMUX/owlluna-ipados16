import Foundation

@main
struct OwlVideoModelsTests {
    static func tryClockChanges() {
        let doc = UUID(), source = UUID(), page = UUID(), object = UUID()
        let load = UUID(), nav = UUID()
        func clock(_ token: UUID? = nil, navigation: UUID? = nil, seek: Int = 2,
                   part: Int = 4, id: String = "xHLFdWDxDhA") -> OwlVideoClockID {
            OwlVideoClockID(load: token ?? load, navigation: navigation ?? nav,
                            seek: seek, episode: part, videoID: id)
        }
        for mode: OwlVideoNoteRequest.Destination in [.insert(capture: false), .insert(capture: true), .bind([object])] {
            let request = OwlVideoNoteRequest(documentID: doc, sourceID: source, pageID: page,
                                               clock: clock(), destination: mode)
            func accepts(_ sample: OwlVideoClockID, document: UUID? = nil, video: UUID? = nil,
                         open: Bool = true, seeking: Bool = false, scrubbing: Bool = false) -> Bool {
                request.matches(document: document ?? doc, source: video ?? source, clock: sample,
                                open: open, seeking: seeking, scrubbing: scrubbing)
            }
            let named = request.clock.markLesson(manualVideoID: "BBBBBBBBBBB")
            precondition(named.episode == nil && named.videoID == "BBBBBBBBBBB")
            precondition(request.clock.markLesson(manualVideoID: nil).episode == 4)
            precondition(request.clock.markLesson(manualVideoID: "xHLFdWDxDhA").episode == 4)
            precondition(accepts(clock()) && request.pageID == page && request.destination == mode)
            precondition(!accepts(clock(UUID())) && !accepts(clock(navigation: UUID())))
            precondition(!accepts(clock(seek: 3)) && !accepts(clock(part: 5)))
            precondition(!accepts(clock(id: "abcdefghijk")) && !accepts(clock(), document: UUID()))
            precondition(!accepts(clock(), video: UUID()) && !accepts(clock(), open: false))
            precondition(!accepts(clock(), seeking: true) && !accepts(clock(), scrubbing: true))
        }
        func lands(_ sample: Double?, generation: Int? = 3, seeking: Bool = false) -> Bool {
            OwlWebSeek.confirmed(target: 100, measured: sample, requestedGeneration: 3,
                                 sampledGeneration: generation, seeking: seeking)
        }
        precondition(lands(100.5) && lands(99.5) && !lands(99.499))
        precondition(!lands(nil) && !lands(.nan) && !lands(.infinity) && !lands(-1))
        precondition(!lands(100, generation: 2) && !lands(100, generation: nil) && !lands(100, seeking: true))
        print("PASS: time requests reject stale sources, pages of web playback, seeks and episodes")
    }

    static func main() throws {
        func checkpoint(_ n: Int) { let s="checkpoint \(n)\n"; if let h=FileHandle(forWritingAtPath:"legacy-build.log") { h.seekToEndOfFile(); h.write(Data(s.utf8)); try? h.close() } else { try? s.write(toFile:"legacy-build.log",atomically:true,encoding:.utf8) } }
        let base = URL(fileURLWithPath: "/tmp/media", isDirectory: true)

        tryClockChanges()
        do {
            let name = "test.owlluna.history.\(UUID().uuidString)"
            let local = UserDefaults(suiteName: name)!
            defer { local.removePersistentDomain(forName: name) }
            let a = UUID(), b = UUID()
            var course = OwlVideoSource(id: a, title: "课程", location: .bilibili(videoID: "BV1", initialEpisode: 1))
            course.episodes = [.init(page: 1, title: "第一讲", duration: 300), .init(page: 2, title: " 第二讲\n中文 ", duration: 60)]
            precondition(OwlWatchHistory.heading(source: course, episode: 2, playerTitle: "课程") == "第二讲 中文")
            precondition(OwlWatchHistory.read(a, in: local).last == nil)
            func record(_ part: Int, _ time: Double, _ video: String? = nil) -> Bool {
                OwlWatchHistory.record(a, episode: part, videoID: video, seconds: time, duration: 60, in: local)
            }
            precondition(!record(1, .nan) && !record(1, 0) && !record(-1, 2))
            precondition(record(2, 60) && record(1, 22))
            let restored = OwlWatchHistory.read(a, in: UserDefaults(suiteName: name)!)
            precondition(restored.last?.episode == 1 && restored.last?.seconds == 22)
            precondition(restored.visits[2]?.finished == true && restored.visits[3] == nil)
            precondition(OwlWatchHistory.read(b, in: local).last == nil)
            precondition(record(3, 23, "AAAAAAAAAAA") && record(4, 27, "AAAAAAAAAAA"))
            precondition(OwlWatchHistory.read(a, in: local).visits[3] == nil)
            OwlWatchHistory.clear(a, in: local)
            precondition(OwlWatchHistory.read(a, in: local).visits.isEmpty)
            print("PASS playback history and heading")
        }
        let lesson = OwlYouTubeResume(videoID: "xHLFdWDxDhA", episode: 7, seconds: 123.45, rate: 1.5)
        let storedLesson = try JSONEncoder().encode(lesson)
        precondition(OwlYouTubeResume.read(storedLesson) == lesson)
        let badLesson = try JSONEncoder().encode(OwlYouTubeResume(videoID: "?", episode: -1, seconds: 10, rate: 1))
        precondition(OwlYouTubeResume.read(badLesson) == nil)
        precondition(OwlYouTubeResume.read(Data()) == nil)
        do {
            let suite = "owl.testing.\(UUID().uuidString)"
            let store = UserDefaults(suiteName: suite)!
            defer { store.removePersistentDomain(forName: suite) }
            let source = UUID()
            let other = OwlYouTubeResume(videoID: "AAAAAAAAAAA", episode: 7, seconds: 36, rate: 1)
            store.set([110.0, 1.5], forKey: "owlVideo.resume.\(source.uuidString).7")
            func readLesson(_ id: String) -> OwlYouTubeResume? {
                OwlPlaylistProgress.lesson(source, videoID: id, in: store)
            }
            precondition(readLesson(lesson.videoID) == nil)
            OwlPlaylistProgress.update(source, videoID: lesson.videoID, lesson: lesson, in: store)
            OwlPlaylistProgress.update(source, videoID: other.videoID, lesson: lesson, in: store)
            precondition(readLesson(other.videoID) == nil)
            precondition(OwlPlaylistProgress.lesson(UUID(), videoID: lesson.videoID, in: store) == nil)
            OwlPlaylistProgress.update(source, videoID: other.videoID, lesson: other, in: store)
            precondition(readLesson(lesson.videoID) == lesson && readLesson(other.videoID) == other)
            OwlPlaylistProgress.update(source, videoID: lesson.videoID, lesson: nil, in: store)
            precondition(readLesson(lesson.videoID) == nil && readLesson(other.videoID) == other)
            var checkpoint36 = OwlPlaylistCheckpoint()
            checkpoint36.measure(videoID: lesson.videoID, episode: 7, seconds: 123.45, rate: 1.5, duration: 200, ended: false)
            checkpoint36.measure(videoID: lesson.videoID, episode: 7, seconds: .nan, rate: 1, duration: 200, ended: false)
            checkpoint36.leave(source: source, videoID: lesson.videoID, in: store)
            precondition(readLesson(lesson.videoID) == lesson)
            checkpoint36.measure(videoID: lesson.videoID, episode: 7, seconds: 199.9, rate: 1, duration: 200, ended: true)
            checkpoint36.leave(source: source, videoID: other.videoID, in: store)
            precondition(readLesson(lesson.videoID) == lesson && readLesson(other.videoID) == other)
            checkpoint36.measure(videoID: lesson.videoID, episode: 7, seconds: 199.9, rate: 1, duration: 200, ended: false)
            checkpoint36.leave(source: source, videoID: lesson.videoID, in: store)
            precondition(readLesson(lesson.videoID) == nil && readLesson(other.videoID) == other)
            OwlPlaylistProgress.clear(source, in: store)
            precondition(readLesson(other.videoID) == nil)
        }

        // Bilibili canonical link, remembered part, start offset.
        let clip = try OwlVideoSource.fromLink("https://m.bilibili.com/video/BV1qW4y1a7fU/?p=7&t=96&share_source=copy_web#share")
        precondition(clip.initialEpisode == 7 && clip.isBilibili)
        precondition(clip.initialSeconds == 96)
        precondition(clip.url(in: base)?.absoluteString == "https://www.bilibili.com/video/BV1qW4y1a7fU/?p=7")
        precondition(clip.url(in: base, episode: 8)?.absoluteString == "https://www.bilibili.com/video/BV1qW4y1a7fU/?p=8")
        precondition(clip.url(in: base, episode: 0) == nil)
        checkpoint(15)
        precondition(clip.shareURL(episode: 7)?.absoluteString == "https://www.bilibili.com/video/BV1qW4y1a7fU/?p=7")
        precondition(clip.panelSubtitle.contains("第7集"))

        // t=1m30s style offsets.
        let offset = try OwlVideoSource.fromLink("https://www.bilibili.com/video/BV1qW4y1a7fU?t=1m30s")
        precondition(offset.initialSeconds == 90 && offset.initialEpisode == 1)

        // b23.tv short links parse into a resolution request, not a rejection.
        let short = try OwlVideoSource.parseLink("https://b23.tv/AbC123x")
        guard case .shortLink(let shortURL) = short else { preconditionFailure("b23.tv shape") }
        precondition(shortURL.host == "b23.tv")
        precondition((try? OwlVideoSource.fromLink("https://b23.tv/AbC123x")) == nil)

        // Share-sheet text around the link is stripped before validation.
        let shared = try OwlVideoSource.parseLink("【课程标题】 https://b23.tv/AbC123x 复制打开哔哩哔哩")
        checkpoint(30)
        guard case .shortLink = shared else { preconditionFailure("share text extraction") }
        let sharedFull = try OwlVideoSource.fromLink("快看这个 https://www.bilibili.com/video/BV1qW4y1a7fU/?p=3 好看")
        precondition(sharedFull.initialEpisode == 3)

        // av… links parse into an aid resolution request.
        let av = try OwlVideoSource.parseLink("https://www.bilibili.com/video/av170001?p=2")
        guard case .bilibiliAID(let aid, let avEpisode, _, _) = av else {
            preconditionFailure("av shape")
        }
        precondition(aid == 170001 && avEpisode == 2)

        let course = try OwlVideoSource.fromLink("https://www.youtube.com/watch?v=xHLFdWDxDhA&list=PLBKwx9iS-Lun2CjFOlSDek5ra73qja0n0#t=3m21s")
        precondition(course.youtubeIDs?.videoID == "xHLFdWDxDhA" && course.initialSeconds == 201)
        // YouTube: watch, youtu.be, shorts, playlist + index + t.
        let yt = try OwlVideoSource.fromLink("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf&index=3&t=45")
        precondition(yt.isYouTube && yt.initialEpisode == 3 && yt.initialSeconds == 45)
        precondition(yt.youtubeIDs?.videoID == "dQw4w9WgXcQ")
        checkpoint(45)
        precondition(yt.youtubeIDs?.playlistID == "PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf")
        precondition(yt.hasEpisodes)
        precondition(yt.shareURL(episode: 5)?.absoluteString ==
                     "https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf&index=5")
        let shortYT = try OwlVideoSource.fromLink("https://youtu.be/dQw4w9WgXcQ?t=1h2m3s")
        precondition(shortYT.isYouTube && shortYT.initialEpisode == nil && !shortYT.hasEpisodes)
        precondition(shortYT.initialSeconds == 3723)
        let shorts = try OwlVideoSource.fromLink("https://www.youtube.com/shorts/dQw4w9WgXcQ")
        precondition(shorts.youtubeIDs?.videoID == "dQw4w9WgXcQ")
        let music = try OwlVideoSource.fromLink("https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=RDdQw4w9WgXcQ12")
        precondition(music.isYouTube)

        let list36 = "PLBKwx9iS-Lun2CjFOlSDek5ra73qja0n0"
        let chooser = try OwlVideoSource.fromLink("https://www.youtube.com/playlist?list=\(list36)&index=3")
        let series = try OwlVideoSource.fromLink("https://www.youtube-nocookie.com/embed/videoseries?list=\(list36)&index=2&start=73.42")
        let first36 = try OwlVideoSource.fromLink("https://www.youtube.com/embed/videoseries?list=\(list36)&index=0")
        precondition(first36.initialEpisode == 1 && chooser.initialEpisode == 3 && series.initialEpisode == 3)
        precondition(series.initialSeconds == 73.42 && series.youtubeIDs?.videoID == "")
        precondition(series.shareURL()?.path == "/playlist" && series.shareURL()?.absoluteString.contains("v=") == false)
        let decoded36 = try JSONDecoder().decode(OwlVideoSource.self, from: JSONEncoder().encode(chooser))
        precondition(decoded36 == chooser && decoded36.hasEpisodes)
        precondition(series.youtubeSelection(requested: nil, savedID: nil, timed: true) == .init(videoID: "", index: 3, byIndex: true))
        precondition(chooser.youtubeSelection(requested: 4, savedID: lesson.videoID, timed: true) ==
                     .init(videoID: lesson.videoID, index: 4, byIndex: false))
        precondition(chooser.youtubeSelection(requested: 0, savedID: nil, timed: false) == nil)
        precondition(chooser.youtubeSelection(requested: 3, savedID: "bad", timed: true) == nil)
        precondition(yt.youtubeSelection(requested: 3, savedID: nil, timed: true)?.byIndex == false)
        precondition(yt.youtubeSelection(requested: 4, savedID: nil, timed: false)?.byIndex == true)
        let legacy36 = OwlVideoSource(id: UUID(), title: "old", location: .youtube(videoID: "videoseries", playlistID: list36, initialIndex: 1))
        precondition(legacy36.youtubeSelection(requested: nil, savedID: "videoseries", timed: false)?.byIndex == true)
        precondition(chooser.manualYouTubeLesson("https://youtu.be/xHLFdWDxDhA?t=30") == lesson.videoID)
        precondition(chooser.manualYouTubeLesson("https://www.youtube.com/watch?v=xHLFdWDxDhA&list=\(list36)") == lesson.videoID)
        for rejected in ["https://www.youtube.com/watch?v=xHLFdWDxDhA&list=PL1234567890",
                         "https://www.youtube.com/watch?v=xHLFdWDxDhA&list=bad",
                         "https://www.youtube.com/playlist?list=\(list36)",
                         "https://www.bilibili.com/video/BV1qW4y1a7fU/", "https://youtu.be/bad"] {
            precondition(chooser.manualYouTubeLesson(rejected) == nil)
        }

        // Direct media + local files still work.
        let remote = try OwlVideoSource.fromLink("https://example.com/course.mp4")
        precondition(!remote.isBilibili && remote.url(in: base) != nil)
        checkpoint(60)
        let local = try OwlVideoSource.local(filename: "课件.mov", title: " ")
        precondition(local.title == "课件" && local.url(in: base)?.lastPathComponent == "课件.mov")
        precondition(local.shareURL() == nil)

        // F09: public HTTPS pages that are not playable media become web
        // course cards instead of errors.
        for card in ["https://www.bilibili.com.evil.example/video/BV1qW4y1a7fU/",
                     "https://example.com/course.mp4?token=secret",
                     "https://example.com/course.mp4#secret"] {
            precondition((try? OwlVideoSource.fromLink(card))?.isWebCard == true, card)
        }
        for invalid in [
            "http://www.bilibili.com/video/BV1qW4y1a7fU/",
            "https://foo:bar@example.com/course.mp4",
            "https://www.bilibili.com/video/BV1qW4y1a7fU/?p=0",
            "https://www.bilibili.com/video/BV1qW4y1a7fU/?p=2&p=3",
            "https://www.bilibili.com/video/BV-invalid/",
            "https://www.bilibili.com/video/av0",
            "https://www.youtube.com/watch",
            "https://www.youtube.com/watch?v=!!bad!!",
            "https://www.youtube.com/watch?v=xHLFdWDxDhA&v=xHLFdWDxDhA",
            "https://www.youtube.com/playlist?list=\(list36)&index=0",
            "https://www.youtube.com/playlist?list=\(list36)&v=xHLFdWDxDhA",
            "https://www.youtube.com/playlist?list=bad",
            "https://www.youtube.com/embed/videoseries?list=\(list36)&index=10000",
            "https://www.youtube.com/embed/videoseries",
            "https://youtu.be/",
            "file:///etc/data.mp4"
        ] {
            precondition((try? OwlVideoSource.parseLink(invalid)) == nil, invalid)
        }
        for invalid in ["../movie.mp4", "/movie.mp4", "a/clip.mov", "a\\clip.mov", "a%2fclip.mov", ".hidden.mp4", "script.js"] {
            precondition((try? OwlVideoSource.local(filename: invalid, title: "x")) == nil, invalid)
        }

        // Bookmarks + chip labels.
        let page = UUID()
        let mark = OwlVideoBookmark(sourceID: clip.id, episode: 7, milliseconds: 754_250, pageID: page, label: "  重点  ")
        // F06: chip shows the stored milliseconds, not just mm:ss.
        precondition(mark.seconds == 754.25 && mark.timeLabel == "12:34.250" && mark.label == "重点")
        checkpoint(90)
        precondition(mark.chipLabel == "P07 12:34.250")
        precondition(OwlVideoBookmark(sourceID: clip.id, milliseconds: 754_000, pageID: page).chipLabel == "12:34.000")
        precondition(OwlVideoBookmark(sourceID: clip.id, milliseconds: 3_661_000, pageID: page).timeLabel == "1:01:01.000")
        precondition(OwlVideoBookmark(sourceID: clip.id, milliseconds: -1, pageID: page).timeLabel == "00:00.000")
        precondition(OwlVideoBookmark(sourceID: clip.id, milliseconds: 73_420, pageID: page).chipLabel == "01:13.420")

        // F06/F07/F08 time arithmetic: click ms, actual frame ms beside
        // it, manual entry, and floored integer-second starts.
        precondition(OwlVideoTime.milliseconds(seconds: 73.420) == 73_420)
        precondition(OwlVideoTime.startSecond(seconds: 201.8) == 201)
        precondition(OwlVideoTime.startSecond(milliseconds: 201_800) == 201)
        precondition(OwlVideoTime.startSecond(seconds: 201.0) == 201)
        precondition(OwlVideoTime.startSecond(seconds: -5) == 0)
        precondition(OwlVideoTime.parseManualTime("03:21.800") == 201_800)
        precondition(OwlVideoTime.parseManualTime("3:21") == 201_000)
        checkpoint(105)
        precondition(OwlVideoTime.parseManualTime("1:02:03.5") == 3_723_500)
        precondition(OwlVideoTime.parseManualTime("201.8") == 201_800)
        precondition(OwlVideoTime.parseManualTime(" 03:21.80 ") == 201_800)
        for invalid in ["", "abc", "03:99", "1:60:00", "-3:21", "3:21.8000", "3::21", "3:21x"] {
            precondition(OwlVideoTime.parseManualTime(invalid) == nil, invalid)
        }
        let manual = OwlVideoBookmark(sourceID: clip.id, episode: 2, milliseconds: 201_800,
                                      pageID: page, origin: "manual")
        precondition(manual.isManual && manual.chipLabel == "P02 03:21.800")
        precondition(OwlVideoTime.startSecond(milliseconds: manual.milliseconds) == 201)
        let framed = OwlVideoBookmark(sourceID: clip.id, milliseconds: 73_420, pageID: page,
                                      frameMilliseconds: 73_433, origin: "auto")
        precondition(framed.milliseconds == 73_420 && framed.frameMilliseconds == 73_433)
        precondition(!framed.isManual)

        // Bilibili view API fixture → title + full part list.
        let apiJSON = """
        {"code":0,"message":"0","ttl":1,"data":{"bvid":"BV1qW4y1a7fU","aid":170001,
        "title":"【全48集】课程标题","videos":48,"pages":[
        {"cid":1,"page":1,"part":"第一讲 导论","duration":754},
        {"cid":2,"page":2,"part":"第二讲 基础","duration":802},
        {"cid":3,"page":7,"part":"第七讲 进阶","duration":961}]}}
        """
        let api = try JSONDecoder().decode(OwlBilibiliViewResponse.self, from: Data(apiJSON.utf8))
        let info = api.info
        precondition(info?.bvid == "BV1qW4y1a7fU")
        precondition(info?.title == "【全48集】课程标题")
        precondition(info?.episodes.count == 3 && info?.episodes.last?.page == 7)
        precondition(info?.episodes.first?.title == "第一讲 导论" && info?.episodes.first?.duration == 754)

        checkpoint(135)
        let apiError = try JSONDecoder().decode(
            OwlBilibiliViewResponse.self,
            from: Data(#"{"code":-404,"message":"啥都木有","data":null}"#.utf8))
        precondition(apiError.info == nil && apiError.code == -404)

        // YouTube oEmbed fixture.
        let oembed = try JSONDecoder().decode(
            OwlYouTubeOEmbedResponse.self,
            from: Data(#"{"title":"Some Lecture","author_name":"Channel","type":"video"}"#.utf8))
        precondition(oembed.title == "Some Lecture" && oembed.authorName == "Channel")

        // Metadata fields: display title, favorite, episode total.
        var enriched = clip
        enriched.remoteTitle = "【全48集】课程标题"
        enriched.episodes = info?.episodes
        enriched.favorite = true
        precondition(enriched.displayTitle == "【全48集】课程标题")
        precondition(enriched.isFavorite && enriched.episodeTotal == 3)
        precondition(enriched.episodeTitle(7) == "第七讲 进阶")
        precondition(enriched.panelSubtitle.contains("共3集"))
        enriched.customTitle = true
        enriched.title = "我改的名字"
        precondition(enriched.displayTitle == "我改的名字")

        // Persistence round trip including the new fields and YouTube sources.
        let library = OwlVideoLibrary(sources: [enriched, yt, remote, local], bookmarks: [mark])
        let data = try JSONEncoder().encode(library)
        let read = try JSONDecoder().decode(OwlVideoLibrary.self, from: data)
        precondition(read == library && read.bookmarks(for: page) == [mark])
        precondition(read.source(enriched.id)?.episodes?.count == 3)

        let albumPlacement = OwlVideoBookmark(sourceID: local.id, milliseconds: 0, pageID: page,
                                              label: "相册影片", isVideoPlacement: true)
        precondition(albumPlacement.chipLabel == "▶ 相册影片")
        let playlistMark = OwlVideoBookmark(sourceID: yt.id, episode: 3, milliseconds: 8710,
                                            pageID: page, videoID: "M7lc1UVf-VE")
        let savedAlbum = OwlVideoLibrary(sources: [local, yt], bookmarks: [albumPlacement, playlistMark])
        let savedAlbumBytes = try JSONEncoder().encode(savedAlbum)
        let restoredAlbum = try JSONDecoder().decode(OwlVideoLibrary.self, from: savedAlbumBytes)
        precondition(restoredAlbum == savedAlbum && restoredAlbum.bookmarks(for: page).count == 2)
        precondition(restoredAlbum.bookmarks.last?.videoID == "M7lc1UVf-VE")
        let invalidVideoMark = OwlVideoBookmark(sourceID: yt.id, milliseconds: 0, pageID: page, videoID: "../bad")
        precondition(invalidVideoMark.videoID == nil)

        // Back-compat: a library written by the first shipped build (no new
        // optional fields, no YouTube case) still decodes.
        let legacyJSON = """
        {"sources":[{"id":"\(clip.id.uuidString)","title":"B站视频 BV1qW4y1a7fU",
        "location":{"bilibili":{"videoID":"BV1qW4y1a7fU","initialEpisode":7}}}],
        "bookmarks":[{"id":"\(mark.id.uuidString)","sourceID":"\(clip.id.uuidString)",
        "episode":7,"milliseconds":754250,"pageID":"\(page.uuidString)"}]}
        """
        let legacy = try JSONDecoder().decode(OwlVideoLibrary.self, from: Data(legacyJSON.utf8))
        precondition(legacy.sources.first?.initialEpisode == 7)
        precondition(legacy.sources.first?.displayTitle == "B站视频 BV1qW4y1a7fU")
        precondition(legacy.sources.first?.favorite == nil && legacy.sources.first?.episodes == nil)
        precondition(legacy.bookmarks.first?.chipLabel == "P07 12:34.250")
        precondition(legacy.bookmarks.first?.frameMilliseconds == nil
                     && legacy.bookmarks.first?.origin == nil)
        precondition(legacy.bookmarks.first?.isVideoPlacement == nil && legacy.bookmarks.first?.videoID == nil)

        // Screenshot frame sources: pagelist cid, playurl segments, videoshot tiles.
        let pagelist = try JSONDecoder().decode(
            OwlBilibiliPagelistResponse.self,
            from: Data(#"{"code":0,"message":"0","data":[{"cid":111,"page":1},{"cid":222,"page":2}]}"#.utf8))
        precondition(pagelist.cid(forEpisode: 2) == 222 && pagelist.cid(forEpisode: 3) == nil)

        let play = try JSONDecoder().decode(
            OwlBilibiliPlayURLResponse.self,
            from: Data(#"""
            {"code":0,"message":"0","data":{"quality":64,"format":"mp4720","durl":[
            {"order":2,"length":60000,"url":"https://upos.example.bilivideo.com/b.mp4?e=x"},
            {"order":1,"length":120000,"url":"https://upos.example.bilivideo.com/a.mp4?e=x"}]}}
            """#.utf8))
        precondition(play.segments.count == 2 && play.segments.first?.seconds == 120)
        checkpoint(210)
        precondition(play.segment(at: 30)?.offset == 30)
        precondition(play.segment(at: 150)?.offset == 30)
        precondition(play.segment(at: 150)?.url.lastPathComponent == "b.mp4")
        let playError = try JSONDecoder().decode(
            OwlBilibiliPlayURLResponse.self,
            from: Data(#"{"code":-404,"message":"啥都木有","data":null}"#.utf8))
        precondition(playError.segments.isEmpty && playError.segment(at: 0) == nil)

        let shot = try JSONDecoder().decode(
            OwlBilibiliVideoshotResponse.self,
            from: Data(#"""
            {"code":0,"message":"OK","data":{"pvdata":"//i0.hdslb.com/bfs/videoshot/1.bin",
            "img_x_len":10,"img_y_len":10,"img_x_size":160,"img_y_size":90,
            "image":["//i0.hdslb.com/bfs/videoshot/1.jpg","//i0.hdslb.com/bfs/videoshot/1-1.jpg"],
            "index":[0,0,8,14,19,25,34,40,46,56,63,70]}}
            """#.utf8))
        // 20s → frame captured at 19s (frame 3): column 3, row 0.
        let tile = shot.tile(at: 20)
        precondition(tile?.x == 480 && tile?.y == 0 && tile?.width == 160 && tile?.height == 90)
        precondition(tile?.sheet.absoluteString == "https://i0.hdslb.com/bfs/videoshot/1.jpg")
        precondition(shot.tile(at: 0)?.x == 0)
        precondition(shot.tile(at: 999)?.x == 0 && shot.tile(at: 999)?.y == 90)

        let watchPage = OwlBilibiliEmbed.watchURL(bvid: "BV1qW4y1a7fU", episode: 7, start: 96)!
        precondition(watchPage.absoluteString == "https://www.bilibili.com/video/BV1qW4y1a7fU/?p=7&t=96")
        precondition(OwlBilibiliEmbed.isOfficialWatch(watchPage, expectedVideoID: "BV1qW4y1a7fU", expectedEpisode: 7))
        precondition(!OwlBilibiliEmbed.isOfficialWatch(watchPage, expectedVideoID: "BV1qW4y1a7fU", expectedEpisode: 1))
        precondition(!OwlBilibiliEmbed.isOfficialWatch(URL(string: watchPage.absoluteString + "&p=3")!,
                                                      expectedVideoID: "BV1qW4y1a7fU", expectedEpisode: 7))
        precondition(!OwlBilibiliEmbed.isOfficialWatch(watchPage, expectedVideoID: "BV1H44y1a7JM"))
        checkpoint(240)
        precondition(!OwlBilibiliEmbed.isOfficialWatch(URL(string: "https://player.bilibili.com/player.html")!))
        precondition(!OwlBilibiliEmbed.isOfficialWatch(URL(string: "https://x@www.bilibili.com/video/BV1qW4y1a7fU")!))
        let redirected = URL(string: "https://www.bilibili.com/en/video/BV1GR4y1e7yB/?p=2")!
        checkpoint(1257)
        precondition(OwlBilibiliEmbed.isOfficialWatch(redirected, expectedVideoID: "BV1GR4y1e7yB", expectedEpisode: 2))
        checkpoint(1258)
        precondition(!OwlBilibiliEmbed.isOfficialWatch(redirected, expectedVideoID: "BV1GR4y1e7yB", expectedEpisode: 1))
        checkpoint(1259)
        precondition(!OwlBilibiliEmbed.isOfficialWatch(redirected, expectedVideoID: "BV1qW4y1a7fU", expectedEpisode: 2))
        checkpoint(1260)
        precondition(!OwlBilibiliEmbed.isOfficialWatch(URL(string: "https://example.com/en/video/BV1GR4y1e7yB/")!))
        checkpoint(1261)
        precondition(OwlBilibiliEmbed.watchURL(bvid: "BV1qW4y1a7fU", episode: 0, start: 1) == nil)
        let embed = OwlBilibiliEmbed.url(bvid: "BV1qW4y1a7fU", episode: 7, start: 96, autoplay: false)!
        precondition(OwlBilibiliEmbed.matchesEmbed(embed, video: "BV1qW4y1a7fU", episode: 7))
        precondition(!OwlBilibiliEmbed.matchesEmbed(embed, video: "BV1qW4y1a7fU", episode: 8))
        precondition(!OwlBilibiliEmbed.matchesEmbed(embed, video: "BV1GR4y1e7yB", episode: 7))
        for bad in [embed.absoluteString + "&p=7", embed.absoluteString + "&bvid=BV1qW4y1a7fU",
                    embed.absoluteString.replacingOccurrences(of: "bilibili.com", with: "bilibili.com.evil.test")] {
            precondition(!OwlBilibiliEmbed.matchesEmbed(URL(string: bad)!, video: "BV1qW4y1a7fU", episode: 7))
        }
        let embedParts = URLComponents(url: embed, resolvingAgainstBaseURL: false)!
        checkpoint(1264)
        precondition(embedParts.host == "player.bilibili.com" && embedParts.path == "/player.html")
        let embedQuery = Dictionary(uniqueKeysWithValues: embedParts.queryItems!.map { ($0.name, $0.value!) })
        checkpoint(1266)
        precondition(embedQuery == ["bvid": "BV1qW4y1a7fU", "p": "7", "t": "96", "poster": "1", "autoplay": "0"])
        checkpoint(1267)
        precondition(OwlBilibiliEmbed.url(bvid: "BVinvalid", episode: 0, start: 0, autoplay: false) == nil)
        for allowed in ["https://www.bilibili.com/video/BV1qW4y1a7fU/", "bilibili://video/12345", "https://b23.tv/example"] {
            checkpoint(255)
            checkpoint(1270)
            precondition(OwlBilibiliEmbed.isWatchHandoff(URL(string: allowed)!))
        }
        for refused in ["https://bilibili.com.evil.test/video/1", "https://www.bilibili.com/login",
                        "javascript:alert(1)", "http://www.bilibili.com/video/1"] {
            checkpoint(1274)
            precondition(!OwlBilibiliEmbed.isWatchHandoff(URL(string: refused)!))
        }
        checkpoint(1276)
        precondition(OwlBilibiliCaptionTrack(language: "ai-en", languageName: "English", address: "").isAI)
        checkpoint(1277)
        precondition(OwlBilibiliCaptionTrack(language: "zh-CN", languageName: "中文（自动生成）", address: "").isAI)
        checkpoint(1278)
        precondition(!OwlBilibiliCaptionTrack(language: "zh-CN", languageName: "中文", address: "").isAI)

        let captionList = try JSONDecoder().decode(OwlBilibiliCaptionListing.self, from: Data(#"""
        {"code":0,"data":{"subtitle":{"subtitles":[
          {"lan":"zh-CN","lan_doc":"简体中文","subtitle_url":"//i0.hdslb.com/bfs/subtitle/zh.json"},
          {"lan":"en","lan_doc":"English","subtitle_url":"https://aisubtitle.hdslb.com/bfs/subtitle/en.json"},
          {"lan":"en","lan_doc":"duplicate","subtitle_url":"https://i0.hdslb.com/bfs/subtitle/en2.json"},
          {"lan":"ar","lan_doc":"العربية","subtitle_url":"https://hdslb.com.example.org/no.json"},
          {"lan":"fr","lan_doc":"Français","subtitle_url":"https://foo:bar@hdslb.com/no.json"}
        ]}}}
        """#.utf8))
        checkpoint(1289)
        precondition(captionList.tracks.map(\.id) == ["zh-CN", "en"])
        checkpoint(1290)
        precondition(captionList.tracks.first?.publicURL?.scheme == "https")
        let captionDenied = try JSONDecoder().decode(OwlBilibiliCaptionListing.self,
                                                       from: Data(#"{"code":-101,"data":null}"#.utf8))
        checkpoint(1293)
        precondition(captionDenied.tracks.isEmpty)

        let cues = try JSONDecoder().decode(OwlBilibiliCaptionDocument.self, from: Data(#"""
        {"body":[
          {"from":6,"to":9,"content":"末尾"},
          {"from":0,"to":1,"content":"Intro"},
          {"from":1,"to":3,"content":"Good morning!\r\n早上好"},
          {"from":2,"to":4,"content":"مرحبًا"},
          {"from":4,"to":3,"content":"invalid"},
          {"from":4,"to":5,"content":"  "}
        ]}
        """#.utf8)).timeline
        checkpoint(1305)
        precondition(cues.text(at: -1) == nil && cues.text(at: .nan) == nil && cues.text(at: 0.5) == "Intro")
        checkpoint(1306)
        precondition(cues.text(at: 1) == "Good morning!\n早上好")
        checkpoint(1307)
        precondition(cues.text(at: 2) == "Good morning!\n早上好\nمرحبًا")
        checkpoint(1308)
        precondition(cues.text(at: 3) == "مرحبًا")
        checkpoint(1309)
        precondition(cues.text(at: 4) == nil && cues.text(at: 7) == "末尾" && cues.text(at: 9) == nil)

        print("PASS: Bilibili/YouTube/b23.tv/av parsing, share-text extraction, API + oEmbed decoding, chip labels, persistence + back-compat, screenshot frame sources")
    }
}
