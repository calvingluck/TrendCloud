import Foundation

/// Read-only client for Bluesky's public AppView (`public.api.bsky.app`), no login.
///
/// Same politeness as `MastodonClient` (decision O): the app's User-Agent, at most one request
/// per second, a 5 s timeout, stop on HTTP 429. Endpoints that answer 401/403 here need a login;
/// they are reported, never worked around.
public actor BlueskyClient {
    public static let host = "public.api.bsky.app"

    private let session: URLSession
    private var lastRequest: ContinuousClock.Instant?
    /// Bytes of response bodies received, for the feasibility test's cost.
    public private(set) var bytesReceived = 0

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.httpAdditionalHeaders = ["User-Agent": MastodonClient.userAgent, "Accept": "application/json"]
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    /// Trending topics with post counts and status (`app.bsky.unspecced.getTrends`; "unspecced"
    /// means Bluesky may change it).
    public func trends(limit: Int = 10) async throws -> [BlueskyTrend] {
        let page: BlueskyTrends = try await get("app.bsky.unspecced.getTrends", ["limit": "\(limit)"])
        return page.trends
    }

    /// One page of a feed, such as a trending topic's feed (`at://…/app.bsky.feed.generator/…`).
    public func feed(_ uri: String, limit: Int = 40) async throws -> [BlueskyPost] {
        let page: BlueskyFeedPage = try await get("app.bsky.feed.getFeed", ["feed": uri, "limit": "\(limit)"])
        return page.feed.map(\.post)
    }

    /// Post search: by text/hashtag (`q`) or by linked address (`url`). Expected to need a login.
    public func searchPosts(_ query: [String: String]) async throws -> [BlueskyPost] {
        let page: BlueskySearchPage = try await get("app.bsky.feed.searchPosts", query)
        return page.posts
    }

    private func get<T: Decodable>(_ method: String, _ query: [String: String]) async throws -> T {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = Self.host
        parts.path = "/xrpc/" + method
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = parts.url else { throw ClientError.badURL }

        if let lastRequest {
            let wait = Duration.seconds(1) - (ContinuousClock.now - lastRequest)
            if wait > .zero { try await Task.sleep(for: wait) }
        }
        lastRequest = .now

        let (data, response) = try await session.data(from: url)
        bytesReceived += data.count
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if status == 429 {
            let after = (http?.value(forHTTPHeaderField: "Retry-After")).flatMap(TimeInterval.init)
            throw ClientError.rateLimited(retryAfter: after)
        }
        guard (200..<300).contains(status) else { throw ClientError.http(status) }
        return try BlueskyJSON.decoder().decode(T.self, from: data)
    }
}

// MARK: - Models (only the fields Trend Cloud uses)

public struct BlueskyTrends: Decodable, Sendable { public let trends: [BlueskyTrend] }

/// A trending topic: a headline-like name ("Dune: Part Three hits theaters"), not a hashtag.
public struct BlueskyTrend: Decodable, Sendable {
    public let topic: String
    public let displayName: String
    /// "/profile/<did>/feed/<rkey>": the topic's feed of posts.
    public let link: String
    public let postCount: Int?
    /// "hot", "trending", "cooling", "stale" …
    public let status: String?
    public let category: String?

    public init(topic: String, displayName: String, link: String, postCount: Int? = nil, status: String? = nil, category: String? = nil) {
        self.topic = topic; self.displayName = displayName; self.link = link
        self.postCount = postCount; self.status = status; self.category = category
    }

    /// The feed's `at://` address, from `link`.
    public var feedURI: String? {
        let parts = link.split(separator: "/")
        guard parts.count == 4, parts[0] == "profile", parts[2] == "feed" else { return nil }
        return "at://\(parts[1])/app.bsky.feed.generator/\(parts[3])"
    }
}

struct BlueskyFeedPage: Decodable, Sendable {
    struct Item: Decodable, Sendable { let post: BlueskyPost }
    let feed: [Item]
}

struct BlueskySearchPage: Decodable, Sendable { let posts: [BlueskyPost] }

public struct BlueskyLabel: Decodable, Sendable { public let val: String }

public struct BlueskyAuthor: Decodable, Sendable {
    public let did: String
    public let handle: String
    public let displayName: String?
    public let labels: [BlueskyLabel]?

    /// The author asked that logged-out viewers not see their posts: like Mastodon's
    /// `indexable: false`, their words may count but their posts are not listed.
    public var optedOut: Bool { labels?.contains { $0.val == "!no-unauthenticated" } ?? false }
}

/// What a post carries besides its text. Decoded loosely: unknown kinds become `.other`.
public struct BlueskyEmbed: Decodable, Sendable {
    public struct Image: Decodable, Sendable {
        public let alt: String?
        public var hasAlt: Bool { !(alt ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    public enum Kind: String, Sendable { case images, video, external, record, recordWithMedia, other }

    public let kind: Kind
    public let images: [Image]

    enum Keys: String, CodingKey { case type = "$type", images, media }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let type = (try? c.decode(String.self, forKey: .type)) ?? ""
        kind = Kind(rawValue: type.replacingOccurrences(of: "app.bsky.embed.", with: "")) ?? .other
        let own = (try? c.decodeIfPresent([Image].self, forKey: .images)) ?? nil
        let media = try? c.decodeIfPresent(BlueskyEmbed.self, forKey: .media)
        images = own ?? media?.images ?? []
    }

    /// A quote post: it embeds another post (with or without its own media).
    public var isQuote: Bool { kind == .record || kind == .recordWithMedia }
}

/// A rich-text marker over part of the text, in UTF-8 byte offsets.
public struct BlueskyFacet: Decodable, Sendable {
    public struct Index: Decodable, Sendable { public let byteStart: Int; public let byteEnd: Int }
    public struct Feature: Decodable, Sendable {
        public let type: String
        public let tag: String?
        enum CodingKeys: String, CodingKey { case type = "$type", tag }
    }
    public let index: Index
    public let features: [Feature]
}

public struct BlueskyRecord: Decodable, Sendable {
    public struct Reply: Decodable, Sendable {}
    public let text: String
    public let createdAt: Date
    public let langs: [String]?
    public let facets: [BlueskyFacet]?
    public let reply: Reply?
    public let embed: BlueskyEmbed?
}

public struct BlueskyPost: Decodable, Sendable {
    /// `at://did/app.bsky.feed.post/rkey`
    public let uri: String
    public let author: BlueskyAuthor
    public let record: BlueskyRecord
    public let labels: [BlueskyLabel]?

    public var isReply: Bool { record.reply != nil }
    public var isQuote: Bool { record.embed?.isQuote ?? false }
    public var images: [BlueskyEmbed.Image] { record.embed?.images ?? [] }

    /// Hashtags as the author wrote them ("#FilmSky"), from the text the tag facets cover.
    public var writtenTags: [String] {
        let bytes = Array(record.text.utf8)
        return (record.facets ?? []).compactMap { facet in
            guard facet.features.contains(where: { $0.type.hasSuffix("#tag") }),
                  facet.index.byteStart >= 0, facet.index.byteEnd <= bytes.count,
                  facet.index.byteStart < facet.index.byteEnd else { return nil }
            return String(decoding: bytes[facet.index.byteStart..<facet.index.byteEnd], as: UTF8.self)
        }
    }

    /// The post's web address: `https://bsky.app/profile/<handle>/post/<rkey>`.
    public var webURL: String? {
        guard let rkey = uri.split(separator: "/").last else { return nil }
        return "https://bsky.app/profile/\(author.handle)/post/\(rkey)"
    }
}

public enum BlueskyJSON {
    /// Bluesky dates vary in precision and time-zone form; accept the common ISO 8601 shapes.
    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(s, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) { return date }
            if let date = try? Date(s, strategy: .iso8601) { return date }
            // Microseconds and "+00:00" ("2026-12-17T23:44:23.349434+00:00").
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = f.date(from: s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(s)"))
        }
        return d
    }
}
