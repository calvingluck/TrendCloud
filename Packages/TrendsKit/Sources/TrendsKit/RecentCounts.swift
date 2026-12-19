import Foundation

/// The 6-hour window (decision AX). Servers only count per UTC day, so every refresh (the app's and
/// the widgets') records today's count for each trending tag and link; 6 hours later the difference
/// is what happened in between. Kept 9 hours. Without a refresh 6–9 hours ago there's no 6-hour view.
public struct CountHistory: Codable, Sendable, Equatable {
    public struct Count: Codable, Sendable, Equatable {
        public var day: Date        // the UTC day the count belongs to
        public var accounts: Int
        public init(day: Date, accounts: Int) { self.day = day; self.accounts = accounts }
    }
    public struct Sample: Codable, Sendable, Equatable {
        public var date: Date
        /// Server → key ("tag:name" or "link:url") → that day's count so far.
        public var counts: [String: [String: Count]]
    }

    public var samples: [Sample] = []
    public static let window: TimeInterval = 6 * 3600
    /// A baseline may be up to 3 hours older than 6 hours (the app or widgets may not have refreshed).
    public static let slack: TimeInterval = 3 * 3600

    public init() {}

    public static func tagKey(_ name: String) -> String { "tag:" + name.lowercased() }
    public static func linkKey(_ url: String) -> String { "link:" + url }

    /// Adds this refresh's counts and drops samples no longer needed.
    public mutating func record(tags: [String: [TrendTag]], links: [String: [TrendLink]], now: Date) {
        var counts: [String: [String: Count]] = [:]
        for (host, list) in tags {
            for tag in list { if let d = tag.history.first { counts[host, default: [:]][Self.tagKey(tag.name)] = Count(day: d.day, accounts: d.accounts) } }
        }
        for (host, list) in links {
            for link in list { if let d = link.history.first { counts[host, default: [:]][Self.linkKey(link.url)] = Count(day: d.day, accounts: d.accounts) } }
        }
        guard !counts.isEmpty else { return }
        samples.append(Sample(date: now, counts: counts))
        samples.sort { $0.date < $1.date }
        samples.removeAll { $0.date < now.addingTimeInterval(-(Self.window + Self.slack)) }
    }

    /// The newest sample at least 6 hours old (and not over 9), for the 6-hour counts.
    public func baseline(now: Date) -> Sample? {
        samples.last { $0.date <= now.addingTimeInterval(-Self.window) && $0.date >= now.addingTimeInterval(-(Self.window + Self.slack)) }
    }

    /// When the 6-hour view becomes available: 6 hours after the oldest kept sample (nil without samples).
    public func availableFrom() -> Date? { samples.first.map { $0.date.addingTimeInterval(Self.window) } }

    /// Accounts since the baseline, from the history the server gives now and the count it gave then.
    /// Not in the baseline (it started trending since) → today's count, plus the part of yesterday
    /// the 6 hours still cover when the day is younger than that.
    public static func recent(_ history: [TrendDay], then: Count?, now: Date) -> Double {
        guard let today = history.first else { return 0 }
        let yesterday = history.count > 1 ? history[1] : nil
        if let then {
            if then.day == today.day { return Double(max(0, today.accounts - then.accounts)) }
            if let yesterday, then.day == yesterday.day {
                return Double(today.accounts + max(0, yesterday.accounts - then.accounts))
            }
        }
        let elapsed = now.timeIntervalSince(today.day)
        let part = max(0, (window - elapsed) / 86_400)
        return Double(today.accounts) + part * Double(yesterday?.accounts ?? 0)
    }

    /// A history standing in for the 6-hour count, for the merger: today = the 6-hour count; two days
    /// back = a quarter of the last 24 hours, so growth (and the arrows) compare the last 6 hours
    /// with the day's pace. `Blend.accounts(…, hours: 6)` reads the first entry.
    static func standIn(recent: Double, day24: Double, now: Date) -> [TrendDay] {
        [TrendDay(day: now, uses: 0, accounts: Int(recent.rounded())),
         TrendDay(day: now.addingTimeInterval(-86_400), uses: 0, accounts: 0),
         TrendDay(day: now.addingTimeInterval(-2 * 86_400), uses: 0, accounts: Int((day24 / 4).rounded()))]
    }

    /// Tags and links with their 6-hour counts as history (nil without a baseline).
    public func sixHours(tags: [String: [TrendTag]], links: [String: [TrendLink]], now: Date)
        -> (tags: [String: [TrendTag]], links: [String: [TrendLink]])? {
        guard let base = baseline(now: now) else { return nil }
        func standIn(_ history: [TrendDay], _ host: String, _ key: String) -> [TrendDay] {
            let then = base.counts[host]?[key]
            let recent = Self.recent(history, then: then, now: now)
            return Self.standIn(recent: recent, day24: Blend.accounts(history, now: now, hours: 24), now: now)
        }
        var outTags: [String: [TrendTag]] = [:]
        for (host, list) in tags {
            outTags[host] = list.map { TrendTag(name: $0.name, url: $0.url, history: standIn($0.history, host, Self.tagKey($0.name))) }
        }
        var outLinks: [String: [TrendLink]] = [:]
        for (host, list) in links {
            outLinks[host] = list.map { TrendLink(url: $0.url, title: $0.title, providerName: $0.providerName, publishedAt: $0.publishedAt,
                                                  history: standIn($0.history, host, Self.linkKey($0.url))) }
        }
        return (outTags, outLinks)
    }
}
