import Foundation

/// Network lookups for the video feature: Bilibili part lists/titles via the
/// public view API, b23.tv short-link resolution, and YouTube titles via
/// oEmbed. No account, cookie or private endpoint is involved; the website
/// data store used for playback is separate and never read here.
enum OwlVideoNet {
    private static let userAgent =
        "Mozilla/5.0 (iPad; CPU OS 16_6 like Mac OS X) AppleWebKit/605.1.15 " +
        "(KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1"

    private static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        config.httpAdditionalHeaders = ["User-Agent": userAgent]
        return URLSession(configuration: config)
    }

    // MARK: Bilibili metadata

    static func bilibiliInfo(bvid: String) async throws -> OwlBilibiliInfo {
        try await bilibiliInfo(query: URLQueryItem(name: "bvid", value: bvid))
    }

    static func bilibiliInfo(aid: Int64) async throws -> OwlBilibiliInfo {
        try await bilibiliInfo(query: URLQueryItem(name: "aid", value: String(aid)))
    }

    private static func bilibiliInfo(query: URLQueryItem) async throws -> OwlBilibiliInfo {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.bilibili.com"
        components.path = "/x/web-interface/view"
        components.queryItems = [query]
        guard let url = components.url else {
            throw OwlVideoInputError.metadataFailed("链接不正确。")
        }
        var request = URLRequest(url: url)
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        let data = try await fetch(request)
        let response: OwlBilibiliViewResponse
        do {
            response = try JSONDecoder().decode(OwlBilibiliViewResponse.self, from: data)
        } catch {
            throw OwlVideoInputError.metadataFailed("B 站返回的数据看不懂。")
        }
        guard let info = response.info else {
            let detail = response.message.flatMap { $0.isEmpty ? nil : $0 } ?? "错误码 \(response.code)"
            throw OwlVideoInputError.metadataFailed("B 站说：\(detail)（视频可能已删除或仅限登录观看）")
        }
        return info
    }

    // MARK: YouTube title

    static func youtubeTitle(videoID: String) async throws -> String {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.youtube.com"
        components.path = "/oembed"
        components.queryItems = [
            URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(videoID)"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components.url else {
            throw OwlVideoInputError.metadataFailed("链接不正确。")
        }
        let data = try await fetch(URLRequest(url: url))
        do {
            let title = try JSONDecoder().decode(OwlYouTubeOEmbedResponse.self, from: data).title
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw OwlVideoInputError.metadataFailed("YouTube 没返回标题。") }
            return String(title.prefix(256))
        } catch let error as OwlVideoInputError {
            throw error
        } catch {
            throw OwlVideoInputError.metadataFailed("YouTube 返回的数据看不懂。")
        }
    }

    // MARK: Short links

    /// Follow b23.tv redirects manually: stop at the first hop that lands on a
    /// bilibili.com video page so we never download the page itself.
    static func resolveShortLink(_ url: URL) async throws -> URL {
        let delegate = RedirectCapture()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        config.httpAdditionalHeaders = ["User-Agent": userAgent]
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        do {
            let (_, response) = try await session.data(for: request)
            if let target = delegate.firstBilibiliTarget { return target }
            if let final = response.url, final != url { return final }
            throw OwlVideoInputError.shortLinkFailed("短链接没有跳转到视频页，可能已失效。")
        } catch let error as OwlVideoInputError {
            throw error
        } catch {
            if let target = delegate.firstBilibiliTarget { return target }
            throw OwlVideoInputError.shortLinkFailed(error.localizedDescription)
        }
    }

    private final class RedirectCapture: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var captured: URL?
        private var hops = 0

        var firstBilibiliTarget: URL? {
            lock.lock()
            defer { lock.unlock() }
            return captured
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            lock.lock()
            hops += 1
            let hopCount = hops
            if captured == nil, let target = request.url,
               let host = target.host?.lowercased(),
               OwlVideoSource.biliHosts.contains(host) {
                captured = target
            }
            let done = captured != nil
            lock.unlock()
            // Stop once we know the destination, or after a sane hop count.
            completionHandler(done || hopCount >= 5 ? nil : request)
        }
    }

    private static func fetch(_ request: URLRequest) async throws -> Data {
        let session = session()
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw OwlVideoInputError.metadataFailed("服务器返回 \(http.statusCode)。")
            }
            return data
        } catch let error as OwlVideoInputError {
            throw error
        } catch {
            throw OwlVideoInputError.metadataFailed(error.localizedDescription)
        }
    }
}
