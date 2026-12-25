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
    public static let blockList = adultTags.union(optOutTags)
    public static let adultTags: Set<String> = ["nsfw", "nsfl", "nude", "nudes", "lewd", "porn", "hentai", "r18", "loli", "lolicon", "shota", "cub", "gore"]
    /// Tags for sexualized drawings of children: always left out, whatever the setting (CM); named on the page
    /// of left-out tags, but never linked to posts.
    public static let alwaysLeftOut: Set<String> = ["loli", "lolicon", "shota", "cub"]
    public static let optOutTags: Set<String> = ["noai", "nobot", "nobots", "noindex", "nosearch", "noarchive"]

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

    /// Notes with a hashtag, newest first (`notes/search-by-tag`; public on Misskey and Sharkey, ~3 KB a note).
    /// Includes notes from other servers that this one received.
    public func notes(tag: String, limit: Int = 20) async throws -> [MisskeyNote] {
        try await post("notes/search-by-tag", ["tag": tag, "limit": limit])
    }

    private func post<T: Decodable>(_ endpoint: String, _ body: [String: any Sendable]) async throws -> T {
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
        public let id: String?
        public let username: String
        public let host: String?
        public let isBot: Bool?
        /// Sharkey: the account opted out of search (like Mastodon's `indexable: false`).
        public let noindex: Bool?
        /// The profile text (Sharkey sends it; it may hold "#nobot").
        public let description: String?
    }
    public struct File: Decodable, Sendable {
        public struct Properties: Decodable, Sendable { public let width: Double?; public let height: Double? }
        public let type: String?
        public let isSensitive: Bool?
        /// Misskey's alt text.
        public let comment: String?
        public let url: String?
        public let thumbnailUrl: String?
        public let properties: Properties?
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
    /// For notes from other servers: the original's ActivityPub id and web page.
    public let uri: String?
    public let url: String?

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

extension MisskeyNote {
    /// The note as a post for the word page, read from `server`; nil for boosts and notes that
    /// aren't public (Mastodon's tag feeds list only public posts too). The text becomes simple
    /// HTML; MFM effects ("$[spin …]") keep only their text.
    public func status(server: String) -> Status? {
        guard !isBoost, visibility == nil || visibility == "public" else { return nil }
        let account = Account(id: (user.id ?? user.username) + "@" + (user.host ?? server),
                              acct: user.host.map { user.username + "@" + $0 } ?? user.username,
                              bot: user.isBot, indexable: user.noindex.map { !$0 }, note: user.description)
        let media = (files ?? []).map { file -> MediaAttachment in
            let mime = file.type ?? ""
            let kind = mime.hasPrefix("image/") ? "image"   // GIFs too: Misskey doesn't turn them into videos
                : mime.hasPrefix("video/") ? "video" : mime.hasPrefix("audio/") ? "audio" : "unknown"
            let aspect = file.properties.flatMap { p in p.width.flatMap { w in p.height.map { h in h > 0 ? w / h : 0 } } }
            return MediaAttachment(type: kind, description: file.comment, url: file.url, previewURL: file.thumbnailUrl,
                                   aspect: aspect.flatMap { $0 > 0 ? $0 : nil })
        }
        return Status(id: id, createdAt: createdAt, language: nil, content: Self.html(text ?? ""),
                      url: url ?? uri.flatMap { $0.hasPrefix("https://") ? $0 : nil } ?? "https://\(server)/notes/\(id)",
                      sensitive: (files ?? []).contains { $0.isSensitive == true }, spoilerText: cw ?? "",
                      account: account, media: media,
                      inReplyToAccountID: isReply ? "misskey:reply" : nil,
                      quote: isQuote ? QuoteInfo(quotedAcct: nil) : nil)
    }

    /// Plain note text (with MFM) → the simple HTML posts are shown from.
    static func html(_ text: String) -> String {
        var t = text
        // MFM functions: "$[x2 big]" → "big", repeated for nesting.
        while let r = t.range(of: #"\$\[[^\s\[\]]+ ([^\[\]]*)\]"#, options: .regularExpression) {
            let inner = t[r].drop(while: { $0 != " " }).dropFirst().dropLast()
            t.replaceSubrange(r, with: inner)
        }
        t = t.replacingOccurrences(of: #"</?(center|small|i|b|s|plain)>"#, with: "", options: .regularExpression)
        let escaped = t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        // Links: "[label](url)" or "[label](<url>)" → a link showing the label; "<url>" → the url.
        let linked = escaped
            .replacingOccurrences(of: #"\[([^\]\n]*)\]\((?:&lt;)?(https?://[^\s)]+?)(?:&gt;)?\)"#,
                                  with: "<a href=\"$2\">$1</a>", options: .regularExpression)
            .replacingOccurrences(of: #"&lt;(https?://[^\s]+?)&gt;"#, with: "$1", options: .regularExpression)
        return "<p>" + linked.replacingOccurrences(of: "\n", with: "<br>") + "</p>"
    }
}
