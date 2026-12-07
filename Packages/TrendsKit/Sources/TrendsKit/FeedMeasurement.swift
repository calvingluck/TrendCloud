import Foundation

/// One feed's pace, estimated from one page of posts (newest first).
public struct FeedRate: Codable, Sendable, Equatable {
    public var posts: Int
    public var spanHours: Double?        // newest − oldest
    public var postsPerHour: Double?     // (posts − 1) ÷ span
    public var newestAgeHours: Double?   // how long since the newest post (a quiet feed)
    public var skipped: [String: Int]    // why posts would be left out of word counts
    public var notIndexable: Int
    public var languages: [String: Int]
    public var error: String?

    public init(posts: [Status], now: Date = .now, counter: WordCounter) {
        self.posts = posts.count
        // Feeds are in arrival order, and posts from other servers can arrive days late, so
        // measure by arrival: a Mastodon post ID is a "snowflake" whose top bits are milliseconds.
        let dates = posts.map(Self.arrival)
        if let newest = dates.max(), let oldest = dates.min() {
            newestAgeHours = now.timeIntervalSince(newest) / 3600
            let span = newest.timeIntervalSince(oldest) / 3600
            if posts.count > 1, span > 0 {
                spanHours = span
                postsPerHour = Double(posts.count - 1) / span
            }
        }
        var skipped: [String: Int] = [:]
        var languages: [String: Int] = [:]
        for post in posts {
            if let reason = counter.skipReason(post) { skipped[reason, default: 0] += 1 }
            languages[post.language ?? "unknown", default: 0] += 1
        }
        self.skipped = skipped
        self.languages = languages
        notIndexable = posts.filter { $0.account.indexable == false }.count
    }

    /// When the server stored the post (from its ID), falling back to when it was written.
    public static func arrival(_ status: Status) -> Date {
        if let id = UInt64(status.id), id > 1 << 40 {
            let date = Date(timeIntervalSince1970: Double(id >> 16) / 1000)
            if abs(date.timeIntervalSince(status.createdAt)) < 86_400 * 365 * 5 { return date }
        }
        return status.createdAt
    }

    public init(error: String) {
        posts = 0; skipped = [:]; notIndexable = 0; languages = [:]; self.error = error
    }
}

/// One server at one moment, written as one JSON line by `trendcloud-cli --measure`.
public struct FeedMeasurement: Codable, Sendable {
    public var time: Date
    public var host: String
    public var local: FeedRate
    public var federated: FeedRate
    public var trendTags: Int?
    public var topTags: [String]
    public var trendError: String?
    public var seconds: Double

    public init(time: Date, host: String, local: FeedRate, federated: FeedRate, trendTags: Int?,
                topTags: [String], trendError: String?, seconds: Double) {
        self.time = time; self.host = host; self.local = local; self.federated = federated
        self.trendTags = trendTags; self.topTags = topTags; self.trendError = trendError; self.seconds = seconds
    }
}
