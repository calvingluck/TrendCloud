import Foundation

/// One refresh's result, saved by the app in the App Group for the widgets and the Watch
/// (widgets never fetch posts). Words are in rank order, most mentioned first.
public struct TrendSnapshot: Codable, Sendable, Equatable {
    public var date: Date
    /// The window the counts cover (24 by default; 6 or 168).
    public var windowHours: Int
    /// Servers that answered, and those that didn't (their last good result isn't merged yet).
    public var servers: [String]
    public var failed: [String]
    public var items: [Item]
    /// The same refresh counted over the last 7 days (the 7-day picker); nil in older saves.
    public var week: [Item]?
    /// The same refresh counted over the last 6 hours (AX); nil until the app has counts from 6 hours ago.
    public var recent: [Item]?
    /// Without `recent`: when the 6-hour view will be ready (6 hours after the oldest saved counts).
    public var recentFrom: Date?
    /// Trending tags the "Leave out adult and opt-out tags" setting is about, whether it's on or not; most accounts first.
    public var adultOrOptOut: [LeftOutTag]?

    /// A tag on an unreviewed list (Misskey, Friendica) and the servers it trends on.
    public struct LeftOutTag: Codable, Sendable, Hashable, Identifiable {
        public var name: String
        public var accounts: Int
        public var servers: [String]
        public var id: String { name.lowercased() }
        public init(name: String, accounts: Int, servers: [String]) { self.name = name; self.accounts = accounts; self.servers = servers }

        /// The block list's tags among each server's (name, accounts).
        static func find(_ tags: [String: [(String, Int)]]) -> [LeftOutTag] {
            var found: [String: LeftOutTag] = [:]
            for (host, list) in tags.sorted(by: { $0.key < $1.key }) {
                for (name, accounts) in list where MisskeyClient.blockList.contains(name.lowercased()) {
                    var tag = found[name.lowercased()] ?? LeftOutTag(name: name, accounts: 0, servers: [])
                    tag.accounts += accounts
                    if !tag.servers.contains(host) { tag.servers.append(host) }
                    found[name.lowercased()] = tag
                }
            }
            return found.values.sorted { ($1.accounts, $0.id) < ($0.accounts, $1.id) }
        }
    }

    /// Which words to show (the Both/Hashtags/Words picker, AH).
    public enum Kinds: String, Codable, Sendable, CaseIterable, Identifiable {
        case both, hashtags, words
        public var id: String { rawValue }
        public var title: String { self == .both ? "Both" : self == .hashtags ? "Hashtags" : "Words" }
    }

    /// The snapshot for a window (6, 24 or 168 hours) and kinds, as the cloud and list show it.
    /// 6 hours without counts from 6 hours ago has no items (the screen says when it's ready).
    public func showing(windowHours hours: Int, kinds: Kinds = .both) -> TrendSnapshot {
        var copy = self
        if hours >= 168, let week {
            copy.items = week
            copy.windowHours = 168
        } else if hours == 6 {
            copy.items = recent ?? []
            copy.windowHours = 6
        }
        copy.week = nil
        copy.recent = nil
        switch kinds {
        case .both: break
        case .hashtags: copy.items = copy.items.filter { $0.kind == .hashtag }
        case .words: copy.items = copy.items.filter { $0.kind == .word }
        }
        return copy
    }

    public struct Item: Codable, Sendable, Hashable, Identifiable {
        public var key: String          // lowercased identity
        public var kind: CloudItem.Kind
        /// The spelling to show, without "#" ("SilentSunday", "Chuck Schumer").
        public var name: String
        /// The capitals are a dictionary guess (decision AC), not what people wrote.
        public var guessed: Bool
        public var score: Double
        public var accounts: Int
        public var servers: Int
        public var direction: TrendDirection
        /// The last 24 h against the earlier days; nil without history.
        public var growth: Double?
        public var headlines: [Headline]
        /// How many of `servers` are Misskey-family servers (counts over the last ~3 hours, AU); nil = none.
        public var recentServers: Int?
        /// Lemmy posts whose titles contain it (AV); nil = none.
        public var lemmyPosts: Int?
        /// Headlines from Friendica servers that contain it (CJ); nil = none.
        public var friendicaPosts: Int?
        /// Accounts using it in recently sampled posts (AZ, BA); nil = none or not sampled.
        public var postAccounts: Int?

        public var id: String { kind.rawValue + ":" + key }
        /// Order and size (AR): accounts, with each Lemmy post and Friendica headline counted as one account,
        /// so words that trend only on Lemmy don't always sort last.
        /// Recent-post accounts may be the same people as `accounts`, so the larger of the two counts.
        public var weight: Int { max(accounts, postAccounts ?? 0) + (lemmyPosts ?? 0) + (friendicaPosts ?? 0) }
        /// As drawn: "#SilentSunday" or "Chuck Schumer".
        public var shown: String { kind == .hashtag ? "#" + name : name }

        /// The widget's link to this word: trendcloud://word?id=hashtag:meta&name=Meta.
        public var link: URL {
            var parts = URLComponents()
            parts.scheme = "trendcloud"
            parts.host = "word"
            parts.queryItems = [.init(name: "id", value: id), .init(name: "name", value: name)]
            return parts.url!
        }

        /// The word of a widget link, without its counts; nil for other links.
        public init?(link: URL) {
            guard link.scheme == "trendcloud", link.host() == "word",
                  let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems,
                  let id = items.first(where: { $0.name == "id" })?.value, let colon = id.firstIndex(of: ":"),
                  let kind = CloudItem.Kind(rawValue: String(id[..<colon])) else { return nil }
            let key = String(id[id.index(after: colon)...])
            guard !key.isEmpty else { return nil }
            self.init(key: key, kind: kind, name: items.first { $0.name == "name" }?.value ?? key, score: 0, accounts: 0, servers: 0)
        }

        public init(key: String, kind: CloudItem.Kind, name: String, guessed: Bool = false, score: Double,
                    accounts: Int, servers: Int, direction: TrendDirection = .steady, growth: Double? = nil,
                    headlines: [Headline] = [], recentServers: Int? = nil, lemmyPosts: Int? = nil, postAccounts: Int? = nil) {
            self.key = key; self.kind = kind; self.name = name; self.guessed = guessed; self.score = score
            self.accounts = accounts; self.servers = servers; self.direction = direction; self.growth = growth
            self.headlines = headlines; self.recentServers = recentServers
            self.lemmyPosts = lemmyPosts
            self.postAccounts = postAccounts
        }
    }

    /// A trending link whose title contains the word.
    public struct Headline: Codable, Sendable, Equatable, Hashable {
        public var title: String
        public var url: String
        /// The publisher ("The Guardian"), else the site ("theguardian.com").
        public var source: String
        public var published: Date?
        /// Accounts that shared it over the window (the server's count).
        public var accounts: Int
        /// A Lemmy post (AV): its community ("politics@lemmy.world"), votes and comments; `url` is the post.
        public var community: String?
        public var votes: Int?
        public var comments: Int?
        /// The servers the link trends on, most accounts first (BF): only they list who shared it.
        public var servers: [String]?
        public var isLemmy: Bool { community != nil }
        /// Only on Friendica servers' lists, which don't say how many people shared it (CJ).
        public var onFriendica: Bool?

        public init(title: String, url: String, source: String, published: Date? = nil, accounts: Int = 0,
                    community: String? = nil, votes: Int? = nil, comments: Int? = nil, servers: [String]? = nil) {
            self.title = title; self.url = url; self.source = source; self.published = published; self.accounts = accounts
            self.community = community; self.votes = votes; self.comments = comments; self.servers = servers
        }
    }

    /// Without hidden words (decision F): matched case-insensitively, hashtag and word together.
    public func visible(hiding hidden: Set<String>) -> TrendSnapshot {
        guard !hidden.isEmpty else { return self }
        var copy = self
        copy.items = items.filter { !hidden.contains(TrendMerger.matchKey($0.key)) }
        copy.week = week?.filter { !hidden.contains(TrendMerger.matchKey($0.key)) }
        copy.recent = recent?.filter { !hidden.contains(TrendMerger.matchKey($0.key)) }
        return copy
    }

    public init(date: Date, windowHours: Int = 24, servers: [String], failed: [String] = [], items: [Item],
                week: [Item]? = nil) {
        self.date = date; self.windowHours = windowHours; self.servers = servers; self.failed = failed; self.items = items
        self.week = week
    }

    /// The top `count` words with arrows compared within those words (decision AB), so a
    /// widget's few words still show which of them are rising.
    /// The words to show: picked by score (servers it trends on + its share there, so one big
    /// server can't fill the cloud), then ordered most mentioned first, by accounts (decision AR).
    public func top(_ count: Int) -> [Item] {
        var top = items.prefix(count).sorted {
            $0.weight != $1.weight ? $0.weight > $1.weight : $0.score > $1.score
        }
        let directions = TrendMerger.directions(top.map(\.growth))
        for i in top.indices { top[i].direction = directions[i] }
        return top
    }
}
