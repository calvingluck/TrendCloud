import Foundation

/// Read-only client for Misskey and its relatives (Sharkey, Iceshrimp, Firefish, CherryPick …), no login.
///
/// Same politeness as `MastodonClient` (decision O): the app's User-Agent, at most one request per
/// second, a 5 s timeout, stop on HTTP 429. Endpoints that refuse without a login are reported,
/// never worked around. Misskey's API takes POST with a JSON body (reading, not posting).
public actor MisskeyClient {
    /// NodeInfo software names of the Misskey family (decision AT).
    public static let family: Set<String> = ["misskey", "sharkey", "iceshrimp", "firefish", "calckey", "foundkey",
                                             "cherrypick", "catodon", "meisskey"]

    /// Tags left out of unreviewed Misskey trends when the block list is on (decision AU, off by
    /// default): adult tags, and tags people use to opt out of bots, AI and search.
    public static let blockList: Set<String> = ["nsfw", "nsfl", "lewd", "porn", "hentai", "r18", "loli", "lolicon", "shota",
                                                "cub", "gore", "noai", "nobot", "nobots", "noindex", "nosearch", "noarchive"]

    public let host: String
    private let session: URLSession
    private var lastRequest: ContinuousClock.Instant?
    public private(set) var bytesReceived = 0

    public init(host: String) {
        self.host = host
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.httpAdditionalHeaders = ["User-Agent": MastodonClient.userAgent, "Accept": "application/json"]
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    /// Trending hashtags (`hashtags/trend`): about 10 tags ranked over the last hour, each with a
    /// chart of distinct accounts per 10-minute bucket, newest first; `usersCount` is the chart's peak.
    /// Counts remote accounts too. Cached by the server for 60 s.
    public func trendingTags() async throws -> [MisskeyTrendTag] {
        try await post("hashtags/trend", [:])
    }

    /// The local timeline (`notes/local-timeline`); many servers turn it off for logged-out readers.
    public func localTimeline(limit: Int = 40) async throws -> [MisskeyNote] {
        try await post("notes/local-timeline", ["limit": limit])
    }

    /// The global (federated) timeline (`notes/global-timeline`).
    public func globalTimeline(limit: Int = 40) async throws -> [MisskeyNote] {
        try await post("notes/global-timeline", ["limit": limit])
    }

    private func post<T: Decodable>(_ endpoint: String, _ body: [String: Int]) async throws -> T {
        guard let url = URL(string: "https://\(host)/api/\(endpoint)") else { throw ClientError.badURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        if let lastRequest {
            let wait = Duration.seconds(1) - (ContinuousClock.now - lastRequest)
            if wait > .zero { try await Task.sleep(for: wait) }
        }
        lastRequest = .now

        let (data, response) = try await session.data(for: request)
        bytesReceived += data.count
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if status == 429 {
            let after = (http?.value(forHTTPHeaderField: "Retry-After")).flatMap(TimeInterval.init)
            throw ClientError.rateLimited(retryAfter: after)
        }
        guard (200..<300).contains(status) else { throw ClientError.http(status) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { d in
            let s = try d.singleValueContainer().decode(String.self)
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = f.date(from: s) { return date }
            f.formatOptions = [.withInternetDateTime]
            if let date = f.date(from: s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "date \(s)"))
        }
        return try decoder.decode(T.self, from: data)
    }
}

// MARK: - Models (only the fields Trend Cloud uses)

public struct MisskeyTrendTag: Decodable, Sendable, Equatable {
    public let tag: String
    /// Distinct accounts per 10-minute bucket, newest first (20 buckets, about 3 hours).
    public let chart: [Int]
    /// The chart's peak.
    public let usersCount: Int

    public init(tag: String, chart: [Int], usersCount: Int) { self.tag = tag; self.chart = chart; self.usersCount = usersCount }
}

public struct MisskeyNote: Decodable, Sendable {
    public struct User: Decodable, Sendable {
        public let username: String
        public let host: String?
        public let isBot: Bool?
    }
    public struct File: Decodable, Sendable {
        public let type: String?
        public let isSensitive: Bool?
        /// Misskey's alt text.
        public let comment: String?
        public var hasAlt: Bool { !(comment ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public let id: String
    public let createdAt: Date
    public let text: String?
    /// Content warning.
    public let cw: String?
    public let user: User
    public let replyId: String?
    public let renoteId: String?
    /// Lowercased tags.
    public let tags: [String]?
    public let files: [File]?
    public let visibility: String?

    /// A renote without text of its own: a boost, not a quote.
    public var isBoost: Bool { renoteId != nil && (text ?? "").isEmpty }
    public var isQuote: Bool { renoteId != nil && !(text ?? "").isEmpty }
    public var isReply: Bool { replyId != nil }

    /// Hashtags as written in the text, with the author's capitals.
    public var writtenTags: [String] {
        guard let text else { return [] }
        let regex = /#([\p{L}\p{N}_]+)/
        return text.matches(of: regex).map { String($0.output.1) }
    }
}
