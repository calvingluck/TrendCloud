import Foundation

/// Read-only client for a Lemmy server's public API (v3), no login (decision AV).
///
/// Lemmy counts as one source: "top posts of the day" across all communities are nearly the same
/// on every server (checked 2026-12-17), so one server is read. Same politeness as
/// `MastodonClient`: the app's User-Agent, at most one request per second, a 5 s timeout, stop on 429.
public actor LemmyClient {
    public static let defaultServer = "lemmy.world"

    public let host: String
    private let session: URLSession
    private var lastRequest: ContinuousClock.Instant?
    public private(set) var bytesReceived = 0

    public init(host: String = LemmyClient.defaultServer) {
        self.host = host
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.httpAdditionalHeaders = ["User-Agent": MastodonClient.userAgent, "Accept": "application/json"]
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    /// The top posts of the last day across all communities (`post/list?type_=All&sort=TopDay`).
    /// About 5 KB a post.
    public func topPosts(limit: Int = 30) async throws -> [LemmyPost] {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = "/api/v3/post/list"
        parts.queryItems = [.init(name: "limit", value: "\(limit)"), .init(name: "sort", value: "TopDay"),
                            .init(name: "type_", value: "All")]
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
        return try Self.decode(data)
    }

    static func decode(_ data: Data) throws -> [LemmyPost] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { d in
            let s = try d.singleValueContainer().decode(String.self)
            let f = ISO8601DateFormatter()
            for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] {
                f.formatOptions = options
                if let date = f.date(from: s) { return date }
                if let date = f.date(from: s + "Z") { return date }   // older Lemmy: no time zone
            }
            throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "date \(s)"))
        }
        return try decoder.decode(LemmyPostList.self, from: data).posts
    }

    /// Posts Trend Cloud uses: no NSFW posts or communities, no bot accounts, one copy of each post.
    public static func usable(_ posts: [LemmyPost]) -> [LemmyPost] {
        var seen: Set<String> = []
        return posts.filter {
            !$0.post.nsfw && !$0.community.nsfw && !$0.creator.botAccount && seen.insert($0.post.apId).inserted
        }
    }
}

// MARK: - Models (only the fields Trend Cloud uses)

struct LemmyPostList: Decodable { let posts: [LemmyPost] }

public struct LemmyPost: Decodable, Sendable {
    public struct Post: Decodable, Sendable {
        public let id: Int
        public let name: String
        /// The linked article, if any.
        public let url: String?
        /// The post's address on its home server (the same on every server: used to drop copies).
        public let apId: String
        public let nsfw: Bool
        public let published: Date
    }
    public struct Creator: Decodable, Sendable {
        public let name: String
        public let botAccount: Bool
    }
    public struct Community: Decodable, Sendable {
        public let name: String
        public let actorId: String
        public let nsfw: Bool
        /// "politics@lemmy.world"
        public var handle: String { name + "@" + (URL(string: actorId)?.host() ?? "") }
    }
    public struct Counts: Decodable, Sendable {
        public let score: Int
        public let comments: Int
    }

    public let post: Post
    public let creator: Creator
    public let community: Community
    public let counts: Counts
}
