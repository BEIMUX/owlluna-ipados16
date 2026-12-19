import Foundation

@main
struct OwlVideoModelsTests {
    static func main() throws {
        let base = URL(fileURLWithPath: "/tmp/media", isDirectory: true)

        // Bilibili canonical link, remembered part, start offset.
        let clip = try OwlVideoSource.fromLink("https://m.bilibili.com/video/BV1qW4y1a7fU/?p=7&t=96&share_source=copy_web#share")
        precondition(clip.initialEpisode == 7 && clip.isBilibili)
        precondition(clip.initialSeconds == 96)
        precondition(clip.url(in: base)?.absoluteString == "https://www.bilibili.com/video/BV1qW4y1a7fU/?p=7")
        precondition(clip.url(in: base, episode: 8)?.absoluteString == "https://www.bilibili.com/video/BV1qW4y1a7fU/?p=8")
        precondition(clip.url(in: base, episode: 0) == nil)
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
        guard case .shortLink = shared else { preconditionFailure("share text extraction") }
        let sharedFull = try OwlVideoSource.fromLink("快看这个 https://www.bilibili.com/video/BV1qW4y1a7fU/?p=3 好看")
        precondition(sharedFull.initialEpisode == 3)

        // av… links parse into an aid resolution request.
        let av = try OwlVideoSource.parseLink("https://www.bilibili.com/video/av170001?p=2")
        guard case .bilibiliAID(let aid, let avEpisode, _, _) = av else {
            preconditionFailure("av shape")
        }
        precondition(aid == 170001 && avEpisode == 2)

        // YouTube: watch, youtu.be, shorts, playlist + index + t.
        let yt = try OwlVideoSource.fromLink("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf&index=3&t=45")
        precondition(yt.isYouTube && yt.initialEpisode == 3 && yt.initialSeconds == 45)
        precondition(yt.youtubeIDs?.videoID == "dQw4w9WgXcQ")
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

        // Direct media + local files still work.
        let remote = try OwlVideoSource.fromLink("https://example.com/course.mp4")
        precondition(!remote.isBilibili && remote.url(in: base) != nil)
        let local = try OwlVideoSource.local(filename: "课件.mov", title: " ")
        precondition(local.title == "课件" && local.url(in: base)?.lastPathComponent == "课件.mov")
        precondition(local.shareURL() == nil)

        for invalid in [
            "http://www.bilibili.com/video/BV1qW4y1a7fU/",
            "https://foo:bar@example.com/course.mp4",
            "https://www.bilibili.com/video/BV1qW4y1a7fU/?p=0",
            "https://www.bilibili.com/video/BV1qW4y1a7fU/?p=2&p=3",
            "https://www.bilibili.com/video/BV-invalid/",
            "https://www.bilibili.com/video/av0",
            "https://www.bilibili.com.evil.example/video/BV1qW4y1a7fU/",
            "https://example.com/course.mp4?token=secret",
            "https://example.com/course.mp4#secret",
            "https://www.youtube.com/watch",
            "https://www.youtube.com/watch?v=!!bad!!",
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
        precondition(mark.seconds == 754.25 && mark.timeLabel == "12:34" && mark.label == "重点")
        precondition(mark.chipLabel == "P07 12:34")
        precondition(OwlVideoBookmark(sourceID: clip.id, milliseconds: 754_000, pageID: page).chipLabel == "12:34")
        precondition(OwlVideoBookmark(sourceID: clip.id, milliseconds: 3_661_000, pageID: page).timeLabel == "1:01:01")
        precondition(OwlVideoBookmark(sourceID: clip.id, milliseconds: -1, pageID: page).timeLabel == "00:00")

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
        precondition(legacy.bookmarks.first?.chipLabel == "P07 12:34")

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

        print("PASS: Bilibili/YouTube/b23.tv/av parsing, share-text extraction, API + oEmbed decoding, chip labels, persistence + back-compat, screenshot frame sources")
    }
}
