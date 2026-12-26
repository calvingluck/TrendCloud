import Foundation

/// Who may read a feed, from `/api/v2/instance` `configuration.timelines_access`.
public enum FeedAccess: String, Codable, Sendable {
    case everyone = "public"
    case authenticated
    case disabled
    case unknown
}

/// `/api/v2/instance`, only the fields the tester uses.
public struct InstanceInfo: Decodable, Sendable {
    public struct Usage: Decodable, Sendable {
        public struct Users: Decodable, Sendable {
            public let activeMonth: Int?
            enum CodingKeys: String, CodingKey { case activeMonth = "active_month" }
        }
        public let users: Users?
    }
    public struct Registrations: Decodable, Sendable {
        public let enabled: Bool
        public let approvalRequired: Bool?
        enum CodingKeys: String, CodingKey { case enabled, approvalRequired = "approval_required" }
    }
    public struct Access: Decodable, Sendable {
        public let local: FeedAccess
        public let remote: FeedAccess
    }
    public struct TimelinesAccess: Decodable, Sendable {
        public let liveFeeds: Access?
        public let hashtagFeeds: Access?
        public let trendingLinkFeeds: Access?
        enum CodingKeys: String, CodingKey {
            case liveFeeds = "live_feeds", hashtagFeeds = "hashtag_feeds", trendingLinkFeeds = "trending_link_feeds"
        }
    }
    public struct Configuration: Decodable, Sendable {
        public struct Statuses: Decodable, Sendable {
            public let maxCharacters: Int?
            public let maxMediaAttachments: Int?
            public let charactersReservedPerURL: Int?
            enum CodingKeys: String, CodingKey {
                case maxCharacters = "max_characters", maxMediaAttachments = "max_media_attachments", charactersReservedPerURL = "characters_reserved_per_url"
            }
        }
        public struct Media: Decodable, Sendable {
            public let descriptionLimit: Int?
            public let videoSizeLimit: Int?
            public let supportedTypes: [String]?
            enum CodingKeys: String, CodingKey {
                case descriptionLimit = "description_limit", videoSizeLimit = "video_size_limit", supportedTypes = "supported_mime_types"
            }
        }
        public struct Polls: Decodable, Sendable {
            public let maxOptions: Int?
            public let maxCharacters: Int?
            public let shortest: Int?
            public let longest: Int?
            enum CodingKeys: String, CodingKey {
                case maxOptions = "max_options", maxCharacters = "max_characters_per_option", shortest = "min_expiration", longest = "max_expiration"
            }
        }
        public let polls: Polls?
        public let timelinesAccess: TimelinesAccess?
        public let statuses: Statuses?
        public let mediaAttachments: Media?
        enum CodingKeys: String, CodingKey { case timelinesAccess = "timelines_access", statuses, polls, mediaAttachments = "media_attachments" }
    }

    public let domain: String?
    public let title: String?
    public let version: String?
    public let description: String?
    public let usage: Usage?
    public let registrations: Registrations?
    public let configuration: Configuration?
}

/// NodeInfo 2.x, the fallback for servers without `/api/v2/instance` (older Mastodon, other software).
public struct NodeInfo: Decodable, Sendable {
    public struct Software: Decodable, Sendable { public let name: String; public let version: String? }
    public struct Usage: Decodable, Sendable {
        public struct Users: Decodable, Sendable { public let activeMonth: Int? }
        public let users: Users?
    }
    public let software: Software
    public let usage: Usage?
    public let openRegistrations: Bool?
}

public struct NodeInfoLinks: Decodable, Sendable {
    public struct Link: Decodable, Sendable { public let rel: String; public let href: String }
    public let links: [Link]
}

/// Feasibility badges (design: ✅ full, 🟡 sampled, 🔒 needs login, ❌ trends only).
public enum Badge: String, Codable, Sendable, Comparable {
    case full = "✅"
    case sampled = "🟡"
    case login = "🔒"
    case trendsOnly = "❌"

    var rank: Int { switch self { case .full: 0; case .sampled: 1; case .login: 2; case .trendsOnly: 3 } }
    public static func < (a: Badge, b: Badge) -> Bool { a.rank < b.rank }

    public var label: String {
        switch self {
        case .full: "full"
        case .sampled: "sampled"
        case .login: "needs login"
        case .trendsOnly: "trends only"
        }
    }
}

public struct FeedReport: Codable, Sendable {
    public var access: FeedAccess
    public var rate: FeedRate?
    public var badge: Badge
}

public struct FeasibilityReport: Codable, Sendable {
    public var host: String
    public var checked: Date
    public var software: String
    public var version: String?
    public var monthlyActive: Int?
    public var registrations: String      // open, approval, closed, unknown
    public var tagTrends: Bool?           // nil: couldn't tell
    public var linkTrends: Bool?
    public var hashtagFeeds: FeedAccess
    public var linkFeeds: FeedAccess
    public var local: FeedReport
    public var federated: FeedReport
    public var badge: Badge
    public var bytes: Int
    public var problems: [String]

    /// A feed is cheap to count fully below about 40–80 posts an hour (1–2 pages per hourly refresh).
    public static let cheapPostsPerHour = 60.0

    /// The badge for one feed. Access from the instance info wins; a probe that the server
    /// refused (401, 403, 422) also means login.
    public static func feedBadge(access: FeedAccess, rate: FeedRate?) -> Badge {
        switch access {
        case .authenticated: return .login
        case .disabled: return .trendsOnly
        case .everyone, .unknown: break
        }
        if let error = rate?.error {
            return ["HTTP 401", "HTTP 403", "HTTP 422"].contains(error) ? .login : .trendsOnly
        }
        guard let perHour = rate?.postsPerHour else { return rate?.posts ?? 0 > 0 ? .full : .trendsOnly }
        return perHour <= cheapPostsPerHour ? .full : .sampled
    }

    /// The server's badge: the best of its feeds. If no feed can be read, "trends only".
    public static func serverBadge(local: Badge, federated: Badge) -> Badge {
        min(local, federated)
    }
}

/// Runs the weekly feasibility test for one server (about 0.5 MB: instance info,
/// one trend of each kind, one page of each readable feed).
public struct FeasibilityTester: Sendable {
    public let counter: WordCounter

    public init(counter: WordCounter = WordCounter()) { self.counter = counter }

    public func check(_ host: String, now: Date = .now) async -> FeasibilityReport {
        let client = MastodonClient(host: host)
        var problems: [String] = []

        // 1. Instance info, else NodeInfo.
        var software = "unknown", version: String? = nil, monthly: Int? = nil, registrations = "unknown"
        var access: InstanceInfo.TimelinesAccess? = nil
        do {
            let info = try await client.instance()
            software = "mastodon"
            version = info.version
            monthly = info.usage?.users?.activeMonth
            registrations = Self.registrations(info.registrations)
            access = info.configuration?.timelinesAccess
        } catch {
            problems.append("instance: \(error)")
            do {
                let node = try await client.nodeInfo()
                software = node.software.name
                version = node.software.version
                monthly = node.usage?.users?.activeMonth
                registrations = node.openRegistrations.map { $0 ? "open" : "closed" } ?? "unknown"
            } catch { problems.append("nodeinfo: \(error)") }
        }

        // 2. One trend of each kind: an empty list means the feature is off.
        var tagTrends: Bool? = nil, linkTrends: Bool? = nil
        do { tagTrends = !(try await client.trendTags(limit: 1)).isEmpty } catch { problems.append("tag trends: \(error)") }
        do { linkTrends = !(try await client.trendLinks(limit: 1)).isEmpty } catch { problems.append("link trends: \(error)") }

        // 3. One page of each feed anyone may read (never work around a login requirement).
        func probe(local: Bool, access: FeedAccess) async -> FeedReport {
            var rate: FeedRate? = nil
            if access == .everyone || access == .unknown {
                do { rate = FeedRate(posts: try await client.publicTimeline(local: local), now: now, counter: counter) }
                catch { rate = FeedRate(error: "\(error)") }
            }
            return FeedReport(access: access, rate: rate, badge: FeasibilityReport.feedBadge(access: access, rate: rate))
        }
        let local = await probe(local: true, access: access?.liveFeeds?.local ?? .unknown)
        // Federated = local + remote posts; readable only when both are.
        let remoteAccess = access?.liveFeeds.map { Self.combined($0.local, $0.remote) } ?? .unknown
        let federated = await probe(local: false, access: remoteAccess)

        return FeasibilityReport(
            host: host, checked: now, software: software, version: version, monthlyActive: monthly,
            registrations: registrations, tagTrends: tagTrends, linkTrends: linkTrends,
            hashtagFeeds: access?.hashtagFeeds.map { Self.combined($0.local, $0.remote) } ?? .unknown,
            linkFeeds: access?.trendingLinkFeeds.map { Self.combined($0.local, $0.remote) } ?? .unknown,
            local: local, federated: federated,
            badge: FeasibilityReport.serverBadge(local: local.badge, federated: federated.badge),
            bytes: await client.bytesReceived, problems: problems)
    }

    static func registrations(_ r: InstanceInfo.Registrations?) -> String {
        guard let r else { return "unknown" }
        if !r.enabled { return "closed" }
        return r.approvalRequired == true ? "approval" : "open"
    }

    /// The stricter of two access levels.
    static func combined(_ a: FeedAccess, _ b: FeedAccess) -> FeedAccess {
        let order: [FeedAccess] = [.everyone, .unknown, .authenticated, .disabled]
        return order[max(order.firstIndex(of: a)!, order.firstIndex(of: b)!)]
    }
}

