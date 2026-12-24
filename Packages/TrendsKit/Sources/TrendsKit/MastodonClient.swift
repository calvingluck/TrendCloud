import Foundation

public enum ClientError: Error, CustomStringConvertible {
    case http(Int)
    case rateLimited(retryAfter: TimeInterval?)
    case badURL

    public var description: String {
        switch self {
        case .http(let code): "HTTP \(code)"
        case .rateLimited(let after): "rate limited" + (after.map { ", retry after \(Int($0)) s" } ?? "")
        case .badURL: "bad URL"
        }
    }
}

/// Client for one Mastodon server, with or without a login. Read-only so far.
///
/// Politeness (design decision O): an identifying User-Agent, at most one request per second,
/// a 5 s timeout, stop on HTTP 429, and slow down when the remaining allowance runs low.
public actor MastodonClient {
    public static let userAgent = "TrendCloud/0.1 (prototype)"

    public let host: String
    private let session: URLSession
    private let token: String?
    private var lastRequest: ContinuousClock.Instant?
    private var minimumSpacing: Duration = .seconds(1)
    /// Bytes of response bodies received, for the feasibility test's cost.
    public private(set) var bytesReceived = 0

    /// `timeout`: 5 s for refreshes; longer for a request the person is waiting on (BF: who shared a link).
    /// `token`: a logged-in account's; sent only to `host`.
    public init(host: String, token: String? = nil, timeout: TimeInterval = 5) {
        self.host = host
        self.token = token
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept": "application/json"]
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    public func trendTags(limit: Int = 20) async throws -> [TrendTag] {
        try await get("/api/v1/trends/tags", ["limit": "\(limit)"])
    }

    public func trendLinks(limit: Int = 20) async throws -> [TrendLink] {
        try await get("/api/v1/trends/links", ["limit": "\(limit)"])
    }

    /// One page (up to 40 posts) of the public timeline, newest first.
    public func publicTimeline(local: Bool, limit: Int = 40, minID: String? = nil, maxID: String? = nil) async throws -> [Status] {
        var query = ["limit": "\(limit)"]
        if local { query["local"] = "true" }
        if let minID { query["min_id"] = minID }
        if let maxID { query["max_id"] = maxID }
        return try await get("/api/v1/timelines/public", query)
    }

    /// One page of the logged-in account's home feed, newest first.
    public func homeTimeline(limit: Int = 40, minID: String? = nil, maxID: String? = nil) async throws -> [Status] {
        var query = ["limit": "\(limit)"]
        if let minID { query["min_id"] = minID }
        if let maxID { query["max_id"] = maxID }
        return try await get("/api/v1/timelines/home", query)
    }

    /// The account the token belongs to.
    public func verifyCredentials() async throws -> Account {
        try await get("/api/v1/accounts/verify_credentials", [:])
    }

    /// One page of a hashtag's feed (needs the server's hashtag feeds to be public).
    public func tagTimeline(_ tag: String, limit: Int = 40) async throws -> [Status] {
        let name = tag.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? tag
        return try await get("/api/v1/timelines/tag/\(name)", ["limit": "\(limit)"])
    }

    /// Public posts linking to a currently trending article (Mastodon 4.3+), newest first.
    public func linkTimeline(_ url: String, limit: Int = 40) async throws -> [Status] {
        try await get("/api/v1/timelines/link", ["url": url, "limit": "\(limit)"])
    }

    public func status(_ id: String) async throws -> Status {
        try await get("/api/v1/statuses/\(id)", [:])
    }

    /// The posts before and after one in its thread. Without a login, at most 40 before and 60 after.
    public func context(_ id: String) async throws -> ThreadContext {
        try await get("/api/v1/statuses/\(id)/context", [:])
    }

    public func instance() async throws -> InstanceInfo {
        try await get("/api/v2/instance", [:])
    }

    /// NodeInfo via `/.well-known/nodeinfo`; only links on this same host are followed.
    public func nodeInfo() async throws -> NodeInfo {
        let index: NodeInfoLinks = try await get("/.well-known/nodeinfo", [:])
        guard let href = index.links.last(where: { $0.rel.contains("nodeinfo.diaspora.software/ns/schema/2") })?.href,
              let url = URL(string: href), url.host == host, url.scheme == "https" else { throw ClientError.badURL }
        return try await fetch(url)
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String]) async throws -> T {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = path
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = parts.url else { throw ClientError.badURL }
        return try await fetch(url)
    }

    private func fetch<T: Decodable>(_ url: URL) async throws -> T {

        // Requests asked for together go out one by one: each checks again after waiting, and a
        // cancelled one (scrolled away) doesn't hold up the others.
        while let next = lastRequest.map({ $0 + minimumSpacing }), next > .now {
            try await Task.sleep(until: next, clock: .continuous)
        }
        lastRequest = .now

        var request = URLRequest(url: url)
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request, delegate: token == nil ? nil : SameHostOnly())
        bytesReceived += data.count
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if status == 429 {
            let after = (http?.value(forHTTPHeaderField: "Retry-After")).flatMap(TimeInterval.init)
            throw ClientError.rateLimited(retryAfter: after)
        }
        guard (200..<300).contains(status) else { throw ClientError.http(status) }
        if let remaining = http?.value(forHTTPHeaderField: "X-RateLimit-Remaining").flatMap(Int.init), remaining < 30 {
            minimumSpacing = .seconds(5)
        }
        return try MastodonJSON.decoder().decode(T.self, from: data)
    }
}

/// Refuses redirects to another server, so a login token never leaves its own.
final class SameHostOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard request.url?.scheme == "https", request.url?.host() == task.originalRequest?.url?.host() else { return nil }
        return request
    }
}
