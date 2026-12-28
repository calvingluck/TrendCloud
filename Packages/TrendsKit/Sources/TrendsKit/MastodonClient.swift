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

/// Client for one Mastodon server, with or without a login. Changes (`act`, `report` …) need one.
///
/// Politeness (design decision O): an identifying User-Agent, at most one request per second,
/// a 5 s timeout, stop on HTTP 429, and slow down when the remaining allowance runs low.
public actor MastodonClient {
    #if DEBUG
    /// Tests and the app's demo account: answers instead of the network. Not in release builds.
    public nonisolated(unsafe) static var stub: URLProtocol.Type?
    #endif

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
        #if DEBUG
        if let stub = Self.stub { config.protocolClasses = [stub] }
        #endif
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

    // MARK: With a login

    /// Boosts, favorites, or undoes either; returns the post as it is now.
    public func act(_ action: PostAction, on id: String) async throws -> Status {
        // Boosting answers with the boost, whose `shown` is the post.
        let answer: Status = try await post("/api/v1/statuses/\(id)/\(action.rawValue)")
        return answer.shown
    }

    /// Follows, mutes, blocks, or undoes one of them; returns how the reader stands to the account now.
    public func act(_ action: AccountAction, on id: String) async throws -> Relationship {
        try await post("/api/v1/accounts/\(id)/\(action.rawValue)")
    }

    public func relationship(with id: String) async throws -> Relationship {
        let all: [Relationship] = try await get("/api/v1/accounts/relationships", ["id[]": id])
        guard let one = all.first else { throw ClientError.http(404) }
        return one
    }

    /// The same post on this server, fetched from its own server if this one doesn't have it yet.
    public func find(postAt url: String) async throws -> Status? {
        struct Results: Decodable { let statuses: [Status] }
        let found: Results = try await get("/api/v2/search", ["q": url, "resolve": "true", "type": "statuses", "limit": "1"])
        return found.statuses.first
    }

    /// Reports someone, with a post or without, to this server's moderators; `forward` also sends it, without the reporter's name,
    /// to the moderators of the account's own server.
    public func report(account: String, post id: String?, category: ReportCategory, comment: String, forward: Bool) async throws {
        struct Report: Decodable { let id: String }
        var fields = ["account_id": account, "category": category.rawValue,
                      "comment": String(comment.prefix(1000)), "forward": forward ? "true" : "false"]
        if let id { fields["status_ids[]"] = id }
        let _: Report = try await post("/api/v1/reports", fields)
    }

    private func post<T: Decodable>(_ path: String, _ fields: [String: String] = [:]) async throws -> T {
        guard let url = URL(string: "https://\(host)\(path)") else { throw ClientError.badURL }
        return try await fetch(url, body: (MastodonLogin.form(fields), "application/x-www-form-urlencoded"))
    }

    func send<T: Decodable>(_ path: String, method: String = "POST", body: Data, type: String, headers: [String: String] = [:]) async throws -> T {
        guard let url = URL(string: "https://\(host)\(path)") else { throw ClientError.badURL }
        return try await fetch(url, method: method, body: (body, type), headers: headers)
    }

    /// Sends a file made by `UploadForm`.
    func send<T: Decodable>(_ path: String, file: URL, type: String, progress: @escaping @Sendable (Double) -> Void) async throws -> T {
        guard let url = URL(string: "https://\(host)\(path)") else { throw ClientError.badURL }
        return try await fetch(url, file: (file, progress), headers: ["Content-Type": type])
    }

    func delete<T: Decodable>(_ path: String) async throws -> T {
        guard let url = URL(string: "https://\(host)\(path)") else { throw ClientError.badURL }
        return try await fetch(url, method: "DELETE")
    }

    func get<T: Decodable>(_ path: String, _ query: [String: String]) async throws -> T {
        try await get(path, items: query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) })
    }

    func get<T: Decodable>(_ path: String, items: [URLQueryItem]) async throws -> T {
        try await fetch(address(path, items))
    }

    /// With the answer's Link header, which says where the next page starts.
    func getWithLink<T: Decodable>(_ path: String, items: [URLQueryItem]) async throws -> (T, String?) {
        let (data, http) = try await load(address(path, items))
        return (try MastodonJSON.decoder().decode(T.self, from: data), http?.value(forHTTPHeaderField: "Link"))
    }

    private func address(_ path: String, _ items: [URLQueryItem]) throws -> URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = path
        if !items.isEmpty { parts.queryItems = items }
        guard let url = parts.url else { throw ClientError.badURL }
        return url
    }

    /// `body` and its content type: sends it with POST (or `method`) instead of reading.
    /// `file`: sends that instead, telling how much has gone out.
    private func fetch<T: Decodable>(_ url: URL, method: String = "GET", body: (Data, String)? = nil, file: (URL, @Sendable (Double) -> Void)? = nil,
                                     headers: [String: String] = [:]) async throws -> T {
        try MastodonJSON.decoder().decode(T.self, from: try await load(url, method: method, body: body, file: file, headers: headers).0)
    }

    private func load(_ url: URL, method: String = "GET", body: (Data, String)? = nil, file: (URL, @Sendable (Double) -> Void)? = nil,
                      headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse?) {
        // Requests asked for together go out one by one: each checks again after waiting, and a
        // cancelled one (scrolled away) doesn't hold up the others.
        while let next = lastRequest.map({ $0 + minimumSpacing }), next > .now {
            try await Task.sleep(until: next, clock: .continuous)
        }
        lastRequest = .now

        var request = URLRequest(url: url)
        request.httpMethod = method
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            if method == "GET" { request.httpMethod = "POST" }
            request.httpBody = body.0
            request.setValue(body.1, forHTTPHeaderField: "Content-Type")
        }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let data: Data, response: URLResponse
        if let file {
            request.httpMethod = "POST"
            request.timeoutInterval = 300   // without any progress: the server checks the file before answering
            (data, response) = try await session.upload(for: request, fromFile: file.0, delegate: SameHostOnly(progress: file.1))
        } else {
            (data, response) = try await session.data(for: request, delegate: token == nil ? nil : SameHostOnly())
        }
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
        return (data, http)
    }
}

/// Refuses redirects to another server, so a login token never leaves its own.
final class SameHostOnly: NSObject, URLSessionTaskDelegate {
    private let progress: (@Sendable (Double) -> Void)?
    init(progress: (@Sendable (Double) -> Void)? = nil) { self.progress = progress }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        if totalBytesExpectedToSend > 0 { progress?(Double(totalBytesSent) / Double(totalBytesExpectedToSend)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard request.url?.scheme == "https", request.url?.host() == task.originalRequest?.url?.host() else { return nil }
        return request
    }
}
