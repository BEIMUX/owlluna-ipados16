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

    /// A confirmed video ID survives reordering. If the player has not
    /// resolved a playlist slot, offer the list without a guessed video/time.
    static func publicURL(videoID: String?, playlistID: String?, start: Int) -> URL? {
        var info = URLComponents()
        info.scheme = "https"
        info.host = "m.youtube.com"
        var items = [URLQueryItem(name: "hl", value: "zh-Hans")]
        if let videoID {
            guard OwlVideoSource.validYouTubeID(videoID) else { return nil }
            info.path = "/watch"
            items.insert(URLQueryItem(name: "v", value: videoID), at: 0)
            if start > 0 { items.append(URLQueryItem(name: "t", value: String(min(start, 315_360_000)) + "s")) }
        } else {
            guard playlistID != nil else { return nil }
            info.path = "/playlist"
        }
        if let playlistID {
            guard OwlVideoSource.validPlaylistID(playlistID) else { return nil }
            items.append(URLQueryItem(name: "list", value: playlistID))
        }
        info.queryItems = items
        return info.url
    }

    static func allowsIdentityRetry(_ code: Int) -> Bool { code == 153 || code == -1 }

    /// Main-frame hosts the YouTube routes may navigate to: YouTube
    /// itself plus the consent / sign-in round-trip. Sign-in inside
    /// the embed iframe cannot complete (Google refuses login in a
    /// framed page), so the watch route needs these at top level;
    /// `accounts.youtube.com` is part of that redirect chain.
    static let mainFrameHosts: Set<String> = [
        "youtube.com", "www.youtube.com", "m.youtube.com",
        "music.youtube.com", "consent.youtube.com", "accounts.youtube.com",
        "youtube-nocookie.com", "www.youtube-nocookie.com", "youtu.be",
        "consent.google.com", "accounts.google.com"
    ]

    static func allowsMainFrame(host: String, appOriginHost: String?, path: String) -> Bool {
        let host = host.lowercased()
        if mainFrameHosts.contains(host) { return true }
        // The local IFrame page itself, loaded with the bundle-ID
        // baseURL; nothing else on that origin may load.
        return appOriginHost != nil && host == appOriginHost!.lowercased()
            && (path.isEmpty || path == "/")
    }

    /// The embed player can sit on a sign-in / bot wall without ever
    /// reporting an error code: onReady fires (or not), playback
    /// never starts, and the wall's own sign-in button dead-ends
    /// inside the iframe. Decide when to degrade to the watch page
    /// (same cookie jar, top-level sign-in, time points kept).
    /// A loaded-but-paused video (state 2, real duration) is the
    /// autoplay-blocked case the user can tap through, so it is
    /// given longer; a player that never became ready, or became
    /// ready with no duration and never left unstarted/cued, is
    /// treated as walled sooner.
    static func shouldDegradeToWatch(elapsed: TimeInterval, ready: Bool,
                                     everPlayed: Bool, playing: Bool,
                                     playIntent: Bool, playerState: Int,
                                     duration: Double, alreadyDegraded: Bool) -> Bool {
        guard playIntent, !playing, !everPlayed, !alreadyDegraded else { return false }
        if !ready { return elapsed >= 14 }
        // Ready but no metadata at all: the wall case. A cued/paused
        // video with a real duration (states -1/5/2) may just be
        // waiting for the user's tap, so it gets much longer.
        if duration <= 0 { return elapsed >= 16 }
        _ = playerState
        return elapsed >= 30
    }

    static func errorText(_ code: Int) -> String {
        switch code {
        case 101, 150: return "视频作者禁止在其他网站或 App 内嵌播放（\(code)）。请在 YouTube 打开。"
        case 2: return "YouTube 未识别视频参数（2）。请检查单集链接，或在原站播放。"
        case 100: return "YouTube 视频已删除、设为私密或无法访问（100）。"
        case 153: return "YouTube 未接受内嵌页面身份（153）。"
        case -1: return "无法连接 YouTube 播放器。请检查网络，或在 YouTube 打开。"
        case 5: return "YouTube 无法用当前系统播放此视频（5）。可在 YouTube 打开确认。"
        default: return "YouTube 无法播放此视频（\(code)）。可在 YouTube 打开确认。"
        }
    }

    static func page(videoID: String, playlistID: String?, index: Int,
                     start: Int, origin: URL, token: UUID, autoplay: Bool = true, byIndex: Bool = false) -> String? {
        guard let address = embedURL(videoID: videoID, playlistID: playlistID,
                                     start: start, origin: origin, javascript: true,
                                     autoplay: autoplay && !(byIndex && playlistID != nil),
                                     playlistIndex: byIndex ? index : nil) else { return nil }
        let source = address.absoluteString.replacingOccurrences(of: "&", with: "&amp;")
        let safeIndex = max(1, min(index, 10_000)) - 1
        let params: [String: Any] = [
            "videoID": videoID, "playlistID": playlistID ?? "", "index": safeIndex,
            "start": max(0, start), "origin": origin.absoluteString, "token": token.uuidString,
            "autoplay": autoplay, "byIndex": byIndex && playlistID != nil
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
          userGestureRequired:false, captionsWanted:true, captionAttempts:0};
        window.onYouTubeIframeAPIReady = function () {
          const state = window.owlYT;
          // cc_load_policy alone often leaves ASR-only videos without
          // captions; selecting a real track turns them on. Pick from
          // the player's own tracklist (a zh track first, then the
          // ASR track under its real language code, then any track)
          // instead of guessing 'zh-Hans', which matches nothing on
          // an English ASR-only video. Undocumented API: fail
          // silently, retry a few times while the tracklist loads,
          // and never fight a later user choice to turn them off.
          state.pickCaptions = function () {
            if (!state.captionsWanted || !state.player) return false;
            try {
              const current = state.player.getOption('captions', 'track');
              if (current && current.languageCode) return true;
              if (state.captionAttempts >= 6) return false;
              state.captionAttempts += 1;
              state.player.loadModule('captions');
              const list = state.player.getOption('captions', 'tracklist') || [];
              const pick = list.find(t => /^zh/i.test(t.languageCode || ''))
                || list.find(t => t.kind === 'asr') || list[0];
              const code = pick && pick.languageCode ? pick.languageCode : 'zh-Hans';
              state.player.setOption('captions', 'track', {languageCode: code});
              return true;
            } catch (_) { return false; }
          };
          // Read identity, status and clock in one JS turn. Optional getters
          // can throw during a playlist change without breaking the player.
          state.snapshot = function () {
            const p = state.player;
            function read(name, fallback, ...args) {
              try {
                const v = p && typeof p[name] === 'function' ? p[name](...args) : null;
                return v == null ? fallback : v;
              } catch (_) { return fallback; }
            }
            const status = read('getPlayerState', -1);
            const list = read('getPlaylist', null);
            const total = Array.isArray(list) && list.length <= 10000 ? list.length : 0;
            const index = read('getPlaylistIndex', -1);
            const slot = Number.isInteger(index) && index >= 0 && index < 10000 ? index : -1;
            const data = read('getVideoData', {});
            const validID = id => typeof id === 'string' && id !== 'videoseries' && /^[a-zA-Z0-9_-]{11}$/.test(id);
            let id = validID(data.video_id) ? data.video_id : null;
            // getVideoData may be unavailable. The official getVideoUrl
            // accessor identifies the currently loaded video independently
            // of list order. Never use an ordinal alone for a clock sample.
            if (!id) {
              try {
                const url = new URL(read('getVideoUrl', ''));
                const v = url.searchParams.get('v');
                if (url.protocol === 'https:' && !url.username && !url.password && !url.port &&
                    ['youtube.com','www.youtube.com','m.youtube.com'].includes(url.hostname) &&
                    url.pathname === '/watch' && validID(v)) id = v;
              } catch (_) {}
            }
            const listed = config.byIndex && !state.indexConfirmed && config.index >= 0 &&
              config.index < total ? list[config.index] : null;
            const fromList = slot >= 0 && slot < total ? list[slot] : null;
            const duration = read('getDuration', 0), time = read('getCurrentTime', null);
            // A newly cued list may briefly report the previous episode's
            // clock and the new index. Keep the pending seek until they agree.
            const agrees = !fromList || !id || id === fromList;
            // The playlist order cannot identify the video that currently
            // owns the clock. Wait for the player to confirm the requested ID
            // or episode once, then allow real in-player episode changes.
            const requested = config.playlistID
              ? !!id && (state.indexConfirmed || (config.byIndex ? slot === config.index : id === config.videoID))
              : !id || id === config.videoID;
            const loaded = state.ready && !state.error && agrees && requested &&
                           Number.isFinite(time) && time >= 0 &&
                           (duration > 0 || status === 1 || status === 2 || status === 5);
            if (loaded && config.playlistID) state.indexConfirmed = true;
            const track = read('getOption', null, 'captions', 'track');
            return {ready:!!loaded, error:state.error || 0, state:status,
                    tapRequired:!!state.userGestureRequired && status !== 1,
                    time:loaded ? time : 0, duration:Number.isFinite(duration) ? duration : 0,
                    playing:!!loaded && status === 1, ended:!!loaded && status === 0,
                    rate:read('getPlaybackRate', 1), total:total,
                    index:loaded ? slot : -1, caption:track && track.languageCode ? 1 : 0,
                    listedID:validID(listed) ? listed : null,
                    videoID:loaded ? id : null};
          };
          // A playlist can advance between the Swift poll and the next
          // WKWebView call. Re-read the clock owner in the same turn as seekTo.
          state.seekVideo = function (expected, seconds) {
            const now = state.snapshot();
            if (!now.ready || !Number.isFinite(seconds) || seconds < 0) return false;
            if (config.playlistID && (!expected || now.videoID !== expected)) return false;
            if (expected && now.videoID && now.videoID !== expected) return false;
            state.player.seekTo(seconds, true);
            return true;
          };
          state.player = new YT.Player('owl-player', {
            events:{
              onReady:function(e){
                try {
                  if(config.playlistID && config.byIndex) {
                    // Only explicit episode changes use an ordinal. A watch link or
                    // saved video ID remains authoritative if a list is reordered.
                    // loadPlaylist (not cue + playVideo, which races)
                    // when playback is wanted; cue otherwise.
                    const list = {listType:'playlist', list:config.playlistID,
                                  index:config.index, startSeconds:config.start};
                    if (config.autoplay) {
                      try { e.target.loadPlaylist(list); }
                      catch (_) {
                        // Keep the selected slot ready for a physical tap.
                        e.target.cuePlaylist(list);
                        state.userGestureRequired = true;
                      }
                    } else e.target.cuePlaylist(list);
                  } else if (config.autoplay && e.target.playVideo) {
                    // A blocked scripted play is not a broken media decoder.
                    try { e.target.playVideo(); }
                    catch (_) { state.userGestureRequired = true; }
                  }
                  state.ready = true;
                } catch (_) { state.error = 5; }
              },
              onError:function(e){state.error = Number(e.data) || 5;},
              onAutoplayBlocked:function(){state.userGestureRequired = true;},
              onStateChange:function(e){
                if(e.data === 1) {
                  state.error = 0;
                  state.userGestureRequired = false;
                  state.pickCaptions();
                }
              },
              onApiChange:function(){ state.pickCaptions(); }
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
                         origin: URL, javascript: Bool, autoplay: Bool = true, playlistIndex: Int? = nil) -> URL? {
        let listOnly = videoID.isEmpty && playlistID != nil && playlistIndex != nil
        guard listOnly || OwlVideoSource.validYouTubeID(videoID),
              playlistID.map(OwlVideoSource.validPlaylistID) ?? true,
              playlistIndex.map(OwlVideoSource.validEpisode) ?? true else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "www.youtube.com"
        url.path = "/embed/\(videoID)"
        var query: [URLQueryItem] = [
            .init(name: "origin", value: origin.absoluteString),
            .init(name: "widget_referrer", value: origin.absoluteString),
            .init(name: "playsinline", value: "1"),
            .init(name: "controls", value: "1"),
            // autoplay=1 is the documented request; the player fires
            // onAutoplayBlocked when it still needs a tap. autoplay=0
            // plus a scripted playVideo() is blocked more often.
            .init(name: "autoplay", value: autoplay ? "1" : "0"),
            .init(name: "cc_load_policy", value: "1"),
            .init(name: "cc_lang_pref", value: "zh-Hans"),
            .init(name: "hl", value: "zh-Hans"),
            .init(name: "rel", value: "0")
        ]
        if javascript { query.append(.init(name: "enablejsapi", value: "1")) }
        if start > 0 { query.append(.init(name: "start", value: String(min(start, 315_360_000)))) }
        if let playlistID {
            query.append(.init(name: "list", value: playlistID))
            query.append(.init(name: "listType", value: "playlist"))
            if let playlistIndex {
                // Never start the original lesson while waiting for a new index.
                url.path = "/embed/videoseries"
                query.append(.init(name: "index", value: String(max(1, min(10_000, playlistIndex)) - 1)))
            }
        }
        url.queryItems = query
        return url.url
    }
}
