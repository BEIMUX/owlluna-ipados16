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
        precondition(html.contains("autoplay=0"))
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
        print("PASS: app origin, embed configuration, playlist index, start time, and validation")
    }
}
