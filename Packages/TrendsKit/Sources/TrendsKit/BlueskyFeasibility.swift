import Foundation

/// What one page of Bluesky posts looks like, measured against Trend Cloud's post design:
/// how many would be listed, and how often the replies/quotes, image, alt-text and opt-out
/// rules would apply.
public struct BlueskySample: Codable, Sendable, Equatable {
    public var posts = 0
    public var replies = 0
    public var quotes = 0
    public var withImages = 0
    public var images = 0
    public var imagesWithAlt = 0
    /// Authors who asked not to be shown to logged-out viewers (not listed, like `indexable: false`).
    public var optedOut = 0
    /// Posts carrying any moderation or self label (content-warning candidates).
    public var labeled = 0
    public var hashtags = 0
    /// Hashtags whose written spelling has a capital letter (good for HashtagCasing).
    public var capitalizedHashtags = 0
    public var languages: [String: Int] = [:]
    /// Hours between the oldest and newest post on the page.
    public var spanHours: Double?

    public init() {}

    public init(posts list: [BlueskyPost]) {
        posts = list.count
        for p in list {
            if p.isReply { replies += 1 }
            if p.isQuote { quotes += 1 }
            if !p.images.isEmpty { withImages += 1 }
            images += p.images.count
            imagesWithAlt += p.images.filter(\.hasAlt).count
            if p.author.optedOut { optedOut += 1 }
            if !(p.labels ?? []).isEmpty { labeled += 1 }
            let tags = p.writtenTags
            hashtags += tags.count
            capitalizedHashtags += tags.filter { $0.contains(where: \.isUppercase) }.count
            for l in p.record.langs ?? ["?"] { languages[l, default: 0] += 1 }
        }
        let dates = list.map(\.record.createdAt)
        if let lo = dates.min(), let hi = dates.max() { spanHours = hi.timeIntervalSince(lo) / 3600 }
    }

    /// Posts Trend Cloud would list with today's defaults: no opted-out authors, no labeled
    /// posts, replies and quote posts off (decision AL).
    public static func listedByDefault(_ list: [BlueskyPost]) -> Int {
        list.filter { !$0.author.optedOut && ($0.labels ?? []).isEmpty && !$0.isReply && !$0.isQuote }.count
    }
}

public struct BlueskyReport: Codable, Sendable {
    public var checked: Date
    public var trends: FeedAccess
    public var trendCount: Int
    public var topTrends: [String]
    /// The topic feed sampled, and what its posts look like.
    public var sampledTopic: String?
    public var topicFeed: FeedAccess
    public var sample: BlueskySample?
    public var listedByDefault: Int?
    public var hashtagSearch: FeedAccess
    public var linkSearch: FeedAccess
    public var badge: Badge
    public var bytes: Int
    public var problems: [String]
}

/// Feasibility test for Bluesky as a source (about 100–150 KB): trending topics, one page of
/// the top topic's feed, and one probe each for hashtag search and link search.
public struct BlueskyTester: Sendable {
    public init() {}

    public func check(now: Date = .now) async -> BlueskyReport {
        let client = BlueskyClient()
        var problems: [String] = []

        var trends: [BlueskyTrend] = []
        var trendAccess = FeedAccess.unknown
        do { trends = try await client.trends(limit: 10); trendAccess = .everyone }
        catch { trendAccess = Self.access(error); problems.append("trends: \(error)") }

        var topicAccess = FeedAccess.unknown, sample: BlueskySample? = nil, listed: Int? = nil, topic: String? = nil
        if let first = trends.first(where: { $0.feedURI != nil }), let uri = first.feedURI {
            topic = first.displayName
            do {
                let posts = try await client.feed(uri)
                topicAccess = .everyone
                sample = BlueskySample(posts: posts)
                listed = BlueskySample.listedByDefault(posts)
            } catch { topicAccess = Self.access(error); problems.append("topic feed: \(error)") }
        }

        // One small probe each; a refusal is recorded, never worked around.
        func probe(_ query: [String: String], _ name: String) async -> FeedAccess {
            do { _ = try await client.searchPosts(query.merging(["limit": "1"]) { a, _ in a }); return .everyone }
            catch { problems.append("\(name): \(error)"); return Self.access(error) }
        }
        let tagSearch = await probe(["q": "#bluesky", "sort": "latest"], "hashtag search")
        let linkSearch = await probe(["q": "*", "url": "https://bsky.app"], "link search")

        let badge: Badge = switch (trendAccess, topicAccess, tagSearch) {
        case (.everyone, _, .everyone): .full
        case (.everyone, .everyone, _): .sampled
        case (.everyone, _, _): .trendsOnly
        default: .login
        }
        return BlueskyReport(
            checked: now, trends: trendAccess, trendCount: trends.count,
            topTrends: trends.prefix(5).map { t in t.displayName + (t.postCount.map { " (\($0) posts)" } ?? "") },
            sampledTopic: topic, topicFeed: topicAccess, sample: sample, listedByDefault: listed,
            hashtagSearch: tagSearch, linkSearch: linkSearch, badge: badge,
            bytes: await client.bytesReceived, problems: problems)
    }

    static func access(_ error: Error) -> FeedAccess {
        if case ClientError.http(let code) = error, [401, 403].contains(code) { return .authenticated }
        return .unknown
    }
}
