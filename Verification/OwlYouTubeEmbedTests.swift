import Foundation

@main
enum OwlYouTubeEmbedTests {
    static func main() {
        let origin = OwlYouTubeEmbed.origin(bundleID: "Org.OwlLuna.Test")!
        precondition(origin.absoluteString == "https://org.owlluna.test")
        for invalid in ["http://fake.test", "org.test/a", "org..test", "org.test?foo", ".org", "test"] {
            precondition(OwlYouTubeEmbed.origin(bundleID: invalid) == nil, invalid)
        }
        precondition(OwlYouTubeEmbed.allowsIdentityRetry(153))
        precondition(!OwlYouTubeEmbed.allowsIdentityRetry(101) && !OwlYouTubeEmbed.allowsIdentityRetry(150))
        precondition(OwlYouTubeEmbed.errorText(150).contains("作者禁止"))
        precondition(OwlYouTubeEmbed.isWatchHandoff(URL(string: "https://www.youtube.com/watch?v=M7lc1UVf-VE")!))
        precondition(!OwlYouTubeEmbed.isWatchHandoff(URL(string: "https://x@www.youtube.com/watch?v=M7lc1UVf-VE")!))
        precondition(!OwlYouTubeEmbed.isWatchHandoff(URL(string: "https://www.youtube.com.evil.test/watch?v=M7lc1UVf-VE")!))
        let token = UUID()
        let html = OwlYouTubeEmbed.page(videoID: "M7lc1UVf-VE", playlistID: "PL123456789",
                                       index: 3, start: 42, origin: origin, token: token)!
        precondition(html.contains("https://www.youtube.com/iframe_api"))
        precondition(html.contains("strict-origin-when-cross-origin"))
        precondition(html.contains("playsinline=1"))
        precondition(html.contains("autoplay=1"))
        precondition(html.contains("enablejsapi=1"))
        precondition(html.contains("<iframe id=\"owl-player\""))
        let direct = OwlYouTubeEmbed.embedURL(videoID: "M7lc1UVf-VE", playlistID: nil,
                                              start: 42, origin: origin, javascript: false)!
        let directParams = URLComponents(url: direct, resolvingAgainstBaseURL: false)?.queryItems ?? []
        precondition(direct.host == "www.youtube.com" && direct.path == "/embed/M7lc1UVf-VE")
        precondition(!directParams.contains { $0.name == "enablejsapi" })
        precondition(directParams.contains(.init(name: "origin", value: origin.absoluteString)))
        precondition(directParams.contains(.init(name: "start", value: "42")))
        let configLine = html.split(separator: "\n").first { $0.contains("const config = ") }!
        let raw = configLine.dropFirst("const config = ".count).dropLast()
        let config = try! JSONSerialization.jsonObject(with: Data(raw.utf8)) as! [String: Any]
        precondition(config["token"] as? String == token.uuidString)
        precondition(config["index"] as? Int == 2)
        precondition(config["start"] as? Int == 42)
        precondition(config["playlistID"] as? String == "PL123456789")
        precondition(config["videoID"] as? String == "M7lc1UVf-VE")
        precondition(OwlYouTubeEmbed.page(videoID: "</script>", playlistID: nil,
                                         index: -1, start: -9, origin: origin, token: token) == nil)
        if let i = CommandLine.arguments.firstIndex(of: "--write-html"), i + 1 < CommandLine.arguments.count {
            try! html.write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
        }
        precondition(config["byIndex"] as? Bool == false)
        let list = "PLBKwx9iS-Lun2CjFOlSDek5ra73qja0n0"
        let bare = OwlYouTubeEmbed.page(videoID: "", playlistID: list, index: 3, start: 73,
                                         origin: origin, token: token, byIndex: true)!
        precondition(bare.contains("/embed/videoseries") && bare.contains("autoplay=0") && bare.contains("index=2"))
        precondition(OwlYouTubeEmbed.page(videoID: "", playlistID: nil, index: 3, start: 73,
                                          origin: origin, token: token, byIndex: true) == nil)
        precondition(OwlYouTubeEmbed.page(videoID: "", playlistID: list, index: 3, start: 73,
                                          origin: origin, token: token, byIndex: false) == nil)
        let watch = OwlYouTubeEmbed.publicURL(videoID: "xHLFdWDxDhA", playlistID: list, start: 201)!
        let watchItems = URLComponents(url: watch, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(watch.host == "m.youtube.com" && watch.path == "/watch")
        precondition(watchItems.contains(.init(name: "v", value: "xHLFdWDxDhA")))
        precondition(watchItems.contains(.init(name: "t", value: "201s")))
        precondition(watchItems.contains(.init(name: "list", value: list)))
        precondition(!watchItems.contains { $0.name == "index" })
        let chooser = OwlYouTubeEmbed.publicURL(videoID: nil, playlistID: list, start: 201)!
        precondition(chooser.path == "/playlist" && !chooser.absoluteString.contains("v="))
        let chooserItems = URLComponents(url: chooser, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(!chooserItems.contains { ["t", "index", "v"].contains($0.name) })
        precondition(OwlYouTubeEmbed.publicURL(videoID: nil, playlistID: nil, start: 201) == nil)
        precondition(OwlYouTubeEmbed.publicURL(videoID: "bad&v=1", playlistID: list, start: 201) == nil)
        let lesson = OwlYouTubeEmbed.embedURL(videoID: "xHLFdWDxDhA", playlistID: list,
                                              start: 201, origin: origin, javascript: true)!
        precondition(lesson.path == "/embed/xHLFdWDxDhA")
        let next = OwlYouTubeEmbed.embedURL(videoID: "xHLFdWDxDhA", playlistID: list,
                                            start: 201, origin: origin, javascript: true, playlistIndex: 4)!
        let indexed = OwlYouTubeEmbed.page(videoID: "xHLFdWDxDhA", playlistID: list, index: 4,
                                             start: 201, origin: origin, token: token, autoplay: true, byIndex: true)!
        precondition(indexed.contains("autoplay=0"))
        precondition(indexed.contains("videoseries"))
        precondition(indexed.contains("state.snapshot"))
        let parts = URLComponents(url: next, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(next.path == "/embed/videoseries")
        precondition(parts.contains(.init(name: "index", value: "3")))
        precondition(parts.contains(.init(name: "start", value: "201")))
        // Caption picker chooses a real track (zh first, then ASR).
        precondition(html.contains("pickCaptions"))
        precondition(html.contains("t.kind === 'asr'"))
        precondition(html.contains("loadPlaylist"))
        // Navigation whitelist: YouTube + sign-in chain + app origin
        // root only; lookalike hosts and app-origin paths refused.
        for host in ["www.youtube.com", "m.youtube.com", "accounts.google.com",
                     "accounts.youtube.com", "consent.youtube.com"] {
            precondition(OwlYouTubeEmbed.allowsMainFrame(
                host: host, appOriginHost: "org.owlluna.test", path: "/watch"), host)
        }
        precondition(OwlYouTubeEmbed.allowsMainFrame(
            host: "org.owlluna.test", appOriginHost: "org.owlluna.test", path: "/"))
        precondition(!OwlYouTubeEmbed.allowsMainFrame(
            host: "org.owlluna.test", appOriginHost: "org.owlluna.test", path: "/x"))
        precondition(!OwlYouTubeEmbed.allowsMainFrame(
            host: "www.youtube.com.evil.test", appOriginHost: "org.owlluna.test", path: "/watch"))
        precondition(!OwlYouTubeEmbed.allowsMainFrame(
            host: "evil.test", appOriginHost: nil, path: "/"))
        // Stall degrader: walled embed degrades, tap-to-play and
        // already-played / paused-by-user cases do not.
        precondition(OwlYouTubeEmbed.shouldDegradeToWatch(
            elapsed: 15, ready: false, everPlayed: false, playing: false,
            playIntent: true, playerState: -1, duration: 0, alreadyDegraded: false))
        precondition(!OwlYouTubeEmbed.shouldDegradeToWatch(
            elapsed: 10, ready: false, everPlayed: false, playing: false,
            playIntent: true, playerState: -1, duration: 0, alreadyDegraded: false))
        precondition(OwlYouTubeEmbed.shouldDegradeToWatch(
            elapsed: 17, ready: true, everPlayed: false, playing: false,
            playIntent: true, playerState: -1, duration: 0, alreadyDegraded: false))
        precondition(!OwlYouTubeEmbed.shouldDegradeToWatch(
            elapsed: 20, ready: true, everPlayed: false, playing: false,
            playIntent: true, playerState: 5, duration: 600, alreadyDegraded: false))
        precondition(OwlYouTubeEmbed.shouldDegradeToWatch(
            elapsed: 31, ready: true, everPlayed: false, playing: false,
            playIntent: true, playerState: 5, duration: 600, alreadyDegraded: false))
        precondition(!OwlYouTubeEmbed.shouldDegradeToWatch(
            elapsed: 60, ready: true, everPlayed: true, playing: false,
            playIntent: true, playerState: 2, duration: 600, alreadyDegraded: false))
        precondition(!OwlYouTubeEmbed.shouldDegradeToWatch(
            elapsed: 60, ready: false, everPlayed: false, playing: false,
            playIntent: false, playerState: -1, duration: 0, alreadyDegraded: false))
        precondition(!OwlYouTubeEmbed.shouldDegradeToWatch(
            elapsed: 60, ready: false, everPlayed: false, playing: false,
            playIntent: true, playerState: -1, duration: 0, alreadyDegraded: true))
        print("PASS: app origin, embed configuration, playlist index, start time, and validation")
    }
}
