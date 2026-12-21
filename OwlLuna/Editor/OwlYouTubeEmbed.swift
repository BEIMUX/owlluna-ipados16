import Foundation

/// Official IFrame player inside a local document. YouTube uses the signed
/// app's HTTPS bundle-ID origin for its required client identification.
enum OwlYouTubeEmbed {
    static func origin(bundleID: String?) -> URL? {
        guard let host = bundleID?.lowercased(), host.contains("."),
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ part in
                  !part.isEmpty && part.first != "-" && part.last != "-" && part.utf8.allSatisfy {
                      (97...122).contains($0) || (48...57).contains($0) || $0 == 45
                  }
              }) else { return nil }
        return URL(string: "https://" + host)
    }

    static func isWatchHandoff(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", let host = parts.host?.lowercased(),
              parts.user == nil, parts.password == nil, parts.port == nil else { return false }
        if host == "youtu.be" {
            return url.path.split(separator: "/").count == 1 && OwlVideoSource.validYouTubeID(url.lastPathComponent)
        }
        return ["www.youtube.com", "youtube.com", "m.youtube.com"].contains(host)
            && url.path == "/watch"
            && parts.queryItems?.contains(where: { $0.name == "v" && $0.value.map(OwlVideoSource.validYouTubeID) == true }) == true
    }

    static func allowsIdentityRetry(_ code: Int) -> Bool { code == 153 || code == -1 }

    static func errorText(_ code: Int) -> String {
        switch code {
        case 101, 150: return "视频作者禁止在其他网站或 App 内嵌播放（\(code)）。请在 YouTube 打开。"
        case 100: return "YouTube 视频已删除、设为私密或无法访问（100）。"
        case 153: return "YouTube 未接受内嵌页面身份（153）。"
        case -1: return "无法连接 YouTube 播放器。请检查网络，或在 YouTube 打开。"
        case 5: return "YouTube 无法用当前系统播放此视频（5）。可在 YouTube 打开确认。"
        default: return "YouTube 无法播放此视频（\(code)）。可在 YouTube 打开确认。"
        }
    }

    static func page(videoID: String, playlistID: String?, index: Int,
                     start: Int, origin: URL, token: UUID, autoplay: Bool = true) -> String? {
        guard let address = embedURL(videoID: videoID, playlistID: playlistID,
                                     start: start, origin: origin, javascript: true) else { return nil }
        let source = address.absoluteString.replacingOccurrences(of: "&", with: "&amp;")
        let safeIndex = max(1, min(index, 10_000)) - 1
        let params: [String: Any] = [
            "videoID": videoID, "playlistID": playlistID ?? "", "index": safeIndex,
            "start": max(0, start), "origin": origin.absoluteString, "token": token.uuidString,
            "autoplay": autoplay
        ]
        guard let bytes = try? JSONSerialization.data(withJSONObject: params) else { return nil }
        let config = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
        return """
        <!doctype html><html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body,#owl-player,iframe{margin:0;width:100%;height:100%;background:#000;border:0;overflow:hidden;display:block}</style>
        </head><body><iframe id="owl-player" title="YouTube"
          referrerpolicy="strict-origin-when-cross-origin"
          allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen
          src="\(source)"></iframe>
        <script>
        const config = \(config);
        window.owlYT = {token: config.token, player:null, ready:false, error:0,
          userGestureRequired:false, captionsWanted:true, captionTried:false};
        window.onYouTubeIframeAPIReady = function () {
          const state = window.owlYT;
          state.player = new YT.Player('owl-player', {
            events:{
              onReady:function(e){
                try {
                  if(config.playlistID) {
                    e.target.cuePlaylist({listType:'playlist', list:config.playlistID,
                                        index:config.index, startSeconds:config.start});
                  }
                  state.ready = true;
                  if (config.autoplay && e.target.playVideo) e.target.playVideo();
                } catch (_) { state.error = 5; }
              },
              onError:function(e){state.error = Number(e.data) || 5;},
              onAutoplayBlocked:function(){state.userGestureRequired = true;},
              onStateChange:function(e){if(e.data === 1) state.userGestureRequired = false;},
              onApiChange:function(){
                // cc_load_policy alone often leaves ASR-only videos
                // without captions; selecting a track turns them on.
                // Undocumented, so fail silently and only try once —
                // never fight a later user choice to turn them off.
                if (!state.captionsWanted || state.captionTried) return;
                state.captionTried = true;
                try {
                  state.player.loadModule('captions');
                  state.player.setOption('captions', 'track', {languageCode: 'zh-Hans'});
                } catch (_) {}
              }
            }
          });
        };
        </script><script src="https://www.youtube.com/iframe_api" onerror="window.owlYT.error=-1"></script>
        </body></html>
        """
    }

    /// The official embedded URL is also the alternative rendering path
    /// when WKWebView fails to attach the enclosing document's referrer.
    static func embedURL(videoID: String, playlistID: String?, start: Int,
                         origin: URL, javascript: Bool) -> URL? {
        guard OwlVideoSource.validYouTubeID(videoID),
              playlistID.map(OwlVideoSource.validPlaylistID) ?? true else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "www.youtube.com"
        url.path = "/embed/\(videoID)"
        var query: [URLQueryItem] = [
            .init(name: "origin", value: origin.absoluteString),
            .init(name: "widget_referrer", value: origin.absoluteString),
            .init(name: "playsinline", value: "1"),
            .init(name: "controls", value: "1"),
            .init(name: "autoplay", value: "0"),
            .init(name: "cc_load_policy", value: "1"),
            .init(name: "cc_lang_pref", value: "zh-Hans"),
            .init(name: "hl", value: "zh-Hans"),
            .init(name: "rel", value: "0")
        ]
        if javascript { query.append(.init(name: "enablejsapi", value: "1")) }
        if start > 0 { query.append(.init(name: "start", value: String(min(start, 315_360_000)))) }
        if let playlistID { query.append(.init(name: "list", value: playlistID)) }
        url.queryItems = query
        return url.url
    }
}
