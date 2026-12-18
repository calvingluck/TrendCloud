import Foundation

/// What one page of Misskey-family notes looks like, measured against Trend Cloud's rules.
public struct MisskeySample: Codable, Sendable, Equatable {
    public var notes = 0
    public var boosts = 0
    public var quotes = 0
    public var replies = 0
    public var contentWarnings = 0
    public var bots = 0
    public var remote = 0
    public var withFiles = 0
    public var images = 0
    public var imagesWithAlt = 0
    public var sensitiveFiles = 0
    public var hashtags = 0
    public var capitalizedHashtags = 0
    public var spanHours: Double?
    /// Notes per hour, boosts left out.
    public var perHour: Double?

    public init() {}

    public init(notes list: [MisskeyNote]) {
        notes = list.count
        for n in list {
            if n.isBoost { boosts += 1 }
            if n.isQuote { quotes += 1 }
            if n.isReply { replies += 1 }
            if !(n.cw ?? "").isEmpty { contentWarnings += 1 }
            if n.user.isBot == true { bots += 1 }
            if n.user.host != nil { remote += 1 }
            let files = n.files ?? []
            if !files.isEmpty { withFiles += 1 }
            let pictures = files.filter { ($0.type ?? "").hasPrefix("image/") }
            images += pictures.count
            imagesWithAlt += pictures.filter(\.hasAlt).count
            sensitiveFiles += files.filter { $0.isSensitive == true }.count
            let tags = n.writtenTags
            hashtags += tags.count
            capitalizedHashtags += tags.filter { $0.contains(where: \.isUppercase) }.count
        }
        let dates = list.map(\.createdAt)
        if let lo = dates.min(), let hi = dates.max() {
            let hours = hi.timeIntervalSince(lo) / 3600
            spanHours = hours
            if hours > 0 { perHour = Double(notes - boosts) / hours }
        }
    }
}

public struct MisskeyReport: Codable, Sendable {
    public var host: String
    public var checked: Date
    public var software: String
    public var version: String?
    public var registrations: String
    /// Trending hashtags (no login): the tags, their peak accounts in a 10-minute bucket, and
    /// accounts summed over the chart (an upper bound on distinct accounts in about 3 hours).
    public var trends: FeedAccess
    public var topTags: [String]
    public var local: FeedAccess
    public var localSample: MisskeySample?
    public var global: FeedAccess
    public var globalSample: MisskeySample?
    public var badge: Badge
    public var bytes: Int
    public var problems: [String]
}

/// The Misskey-family feasibility test (decision AT): trending hashtags and the public timelines,
/// without a login. Run with `trendcloud-cli --check <host>`; the CLI picks it from NodeInfo.
public struct MisskeyTester: Sendable {
    public init() {}

    /// `timelines: false` checks only the trends (~1–2 KB): enough for "Add a server", which
    /// doesn't use the timeline samples (~350 KB). The CLI keeps them for measuring.
    public func check(_ host: String, software: String, version: String?, registrations: String,
                      timelines: Bool = true, now: Date = .now) async -> MisskeyReport {
        let client = MisskeyClient(host: host)
        var problems: [String] = []

        var trends = FeedAccess.unknown
        var top: [String] = []
        do {
            let tags = try await client.trendingTags()
            trends = .everyone
            top = tags.map { "#\($0.tag) peak \($0.usersCount), sum \($0.chart.reduce(0, +))" }
        } catch {
            trends = Self.access(error)
            problems.append("trends: \(error)")
        }

        func sample(_ load: () async throws -> [MisskeyNote], _ name: String) async -> (FeedAccess, MisskeySample?) {
            do { return (.everyone, MisskeySample(notes: try await load())) }
            catch { problems.append("\(name): \(error)"); return (Self.access(error), nil) }
        }
        var (local, localSample): (FeedAccess, MisskeySample?) = (.unknown, nil)
        var (global, globalSample): (FeedAccess, MisskeySample?) = (.unknown, nil)
        if timelines {
            (local, localSample) = await sample({ try await client.localTimeline() }, "local timeline")
            (global, globalSample) = await sample({ try await client.globalTimeline() }, "global timeline")
        }

        // Trends public = usable; a public local timeline adds words from posts (✅).
        let badge: Badge = trends != .everyone ? .login : (local == .everyone ? .full : .trendsOnly)
        return MisskeyReport(host: host, checked: now, software: software, version: version, registrations: registrations,
                             trends: trends, topTags: top, local: local, localSample: localSample,
                             global: global, globalSample: globalSample, badge: badge,
                             bytes: await client.bytesReceived, problems: problems)
    }

    /// 400 (feed turned off), 401 and 403 mean "not without a login".
    static func access(_ error: Error) -> FeedAccess {
        if case ClientError.http(let code) = error, [400, 401, 403].contains(code) { return .authenticated }
        return .unknown
    }
}
