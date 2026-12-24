import Foundation

/// Everything VoiceOver, read aloud and the widgets say (decisions AD–AG, the user's wording).
/// One place, tested word for word, so the app, widgets and Watch say the same thing.
public struct CloudSpeech: Sendable {
    public var locale: Locale
    public var timeZone: TimeZone

    public init(locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent) {
        self.locale = locale; self.timeZone = timeZone
    }

    // MARK: Names

    /// A hashtag's words with spaces at the capitals: "SilentSunday" → "Silent Sunday",
    /// "VolunteerATVShow" → "Volunteer ATV Show". Words and phrases are left as they are.
    public static func spokenName(_ item: TrendSnapshot.Item) -> String {
        guard item.kind == .hashtag else { return item.name }
        let starts = HashtagGuesser.wordStarts(item.name)
        var out = ""
        for (i, c) in item.name.enumerated() {
            if i > 0 && starts.contains(i) { out.append(" ") }
            out.append(c)
        }
        return out
    }

    /// The short label of a word in the cloud or list (AD): "Hashtag Silent Sunday", "Chuck Schumer".
    public func label(_ item: TrendSnapshot.Item) -> String {
        item.kind == .hashtag ? "Hashtag " + Self.spokenName(item) : Self.spokenName(item)
    }

    /// Inside a sentence (widgets, AE): "hashtag Silent Sunday".
    func inline(_ item: TrendSnapshot.Item) -> String {
        item.kind == .hashtag ? "hashtag " + Self.spokenName(item) : Self.spokenName(item)
    }

    // MARK: The cloud (AD)

    /// "Trending words and hashtags over the last 24 hours, as of 2:10 PM, from most mentioned to least."
    /// "Trending words and hashtags over the last 24 hours, …"; with one kind picked "Trending hashtags …".
    public func intro(windowHours: Int, asOf: Date, kinds: TrendSnapshot.Kinds = .both, now: Date = .now) -> String {
        "Trending \(what(kinds)) over \(window(windowHours)), as of \(time(asOf, now: now)), from most mentioned to least."
    }

    func what(_ kinds: TrendSnapshot.Kinds) -> String {
        kinds == .both ? "words and hashtags" : kinds == .hashtags ? "hashtags" : "words"
    }

    public static let readAllHint = "Swipe down with two fingers to hear all."

    /// Spoken when a word's post list opens:
    /// "Hashtag Silent Sunday, rising fast. 1,366 accounts on 4 servers. 2 headlines, 50 posts."
    public func details(_ item: TrendSnapshot.Item, posts: Int? = nil) -> String {
        var first = label(item)
        switch item.direction {
        case .rising: first += ", rising fast"
        case .falling: first += ", falling"
        case .steady: break
        }
        var parts = [first + ".", reach(item, spoken: true) + "."]
        var listed: [String] = []
        if !item.headlines.isEmpty { listed.append(count(item.headlines.count, "headline")) }
        if let posts, posts > 0 { listed.append(count(posts, "post")) }
        if !listed.isEmpty { parts.append(listed.joined(separator: ", ") + ".") }
        return parts.joined(separator: " ")
    }

    /// The line under a word on its page and in the list (AK): "1,366 accounts on 4 servers · rising fast".
    public func summary(_ item: TrendSnapshot.Item) -> String {
        var s = reach(item)
        switch item.direction {
        case .rising: s += " · rising fast"
        case .falling: s += " · falling"
        case .steady: break
        }
        return s
    }

    /// A list row's VoiceOver value, after its short label: "rising fast, 1,366 accounts on 4 servers".
    /// The list shows this line, so VoiceOver hears it too (the cloud keeps short labels only).
    public func listValue(_ item: TrendSnapshot.Item) -> String {
        let accounts = reach(item, spoken: true)
        switch item.direction {
        case .rising: return "rising fast, " + accounts
        case .falling: return "falling, " + accounts
        case .steady: return accounts
        }
    }

    /// The list's visible heading: "Last 24 hours, most mentioned first".
    public func listHeading(windowHours: Int) -> String {
        "Last " + window(windowHours).dropFirst("the last ".count) + ", most mentioned first"
    }

    /// Who and where: "1,366 accounts on 4 servers"; with Lemmy (AV) "… · 3 Lemmy posts" (spoken
    /// "… and 3 Lemmy posts"); only on Lemmy: "3 Lemmy posts".
    /// With sampled posts (AZ): "… · 14 accounts in recent posts"; only there: "14 accounts in recent posts".
    func reach(_ item: TrendSnapshot.Item, spoken: Bool = false) -> String {
        // A hashtag opened from a post, not from the cloud.
        if item.accounts == 0, item.servers == 0, item.lemmyPosts == nil, item.postAccounts == nil { return "Not in the cloud right now" }
        var parts: [String] = []
        if item.servers > 0 { parts.append(count(item.accounts, "account") + " on " + places(item, spoken: spoken)) }
        if let n = item.lemmyPosts, n > 0 { parts.append(count(n, "Lemmy post")) }
        if let n = item.postAccounts, n > 0 { parts.append(count(n, "account") + " in recent posts") }
        guard !parts.isEmpty else { return count(item.accounts, "account") }
        return parts.joined(separator: spoken ? " and " : " · ")
    }

    /// Where it trends: "4 servers"; with Misskey-family servers, whose counts cover only the last
    /// ~3 hours (AU): "2 servers · 1 Misskey server (last 3 hours)", spoken "2 servers and 1 Misskey
    /// server in the last 3 hours".
    func places(_ item: TrendSnapshot.Item, spoken: Bool = false) -> String {
        let recent = item.recentServers ?? 0
        let other = item.servers - recent
        guard recent > 0 else { return count(item.servers, "server") }
        let misskey = count(recent, "Misskey server") + (spoken ? " in the last 3 hours" : " (last 3 hours)")
        guard other > 0 else { return misskey }
        return count(other, "server") + (spoken ? " and " : " · ") + misskey
    }

    // MARK: Actions (AF)

    public static let showPosts = "Show posts"
    public static func openIn(_ app: String) -> String { "Open in \(app)" }
    public static let hide = "Hide this word"

    /// Why a headline's fold lists nobody (BF).
    public static func sharersProblem(_ problem: WordPosts.Sharers.Problem) -> String {
        switch problem {
        case .slow(let host): "\(host) didn't answer in time."
        case .needsLogin(let host): "\(host) only shows who shared it to people who are logged in."
        case .allFiltered: "The posts that shared it are left out: bots, content warnings, or accounts that opted out of search."
        case .notListed: "No server lists who shared it."
        }
    }

    /// Under a word's posts (AZ) when accounts that used it in recent posts opted out of search
    /// (`indexable: false`): they're counted but not listed (decision Z). nil when all are listed or
    /// Settings lists them anyway. `listed` = accounts among the listed posts; `capped` = the list hit
    /// its limit, so missing accounts may just be cut off.
    public static func unlistedPostsNote(accounts: Int, listed: Int, capped: Bool, listingOptedOut: Bool) -> String? {
        guard !listingOptedOut, !capped, accounts > listed else { return nil }
        let missing = accounts - listed
        let who = missing == 1 ? "1 account" : "\(missing) accounts"
        if listed == 0 {
            return "\(who) used this word in recent posts but opted out of search, so \(missing == 1 ? "its posts aren't" : "their posts aren't") listed."
        }
        return "Posts from \(missing == 1 ? "1 more account" : "\(missing) more accounts") aren't listed: \(missing == 1 ? "it" : "they") opted out of search."
    }
    /// Voice Control alternatives.
    public static let showPostsInput = ["Posts"], openInput = ["Open"], hideInput = ["Hide"], undoInput = ["Undo"]

    /// "Hidden. Hashtag Silent Sunday won't appear again." (followed by an Undo button)
    public func hidden(_ item: TrendSnapshot.Item) -> String {
        "Hidden. \(label(item)) won't appear again."
    }

    // MARK: Replies and quotes (AL)

    /// Shown: "Reply to @ben@mastodon.social"; spoken: "Reply to ben at mastodon.social".
    public static func replyLine(_ acct: String?) -> String { acct.map { "Reply to \($0)" } ?? "Reply" }
    public static func quoteLine(_ acct: String?) -> String { acct.map { "Quoting \($0)" } ?? "Quote post" }
    /// "@ben@mastodon.social" → "ben at mastodon.social".
    public static func spokenAccount(_ acct: String) -> String {
        let parts = acct.drop { $0 == "@" }.split(separator: "@", maxSplits: 1)
        return parts.count == 2 ? "\(parts[0]) at \(parts[1])" : String(parts.first ?? "")
    }
    public static func spokenReplyLine(_ acct: String?) -> String { replyLine(acct.map(spokenAccount)) }
    public static func spokenQuoteLine(_ acct: String?) -> String { quoteLine(acct.map(spokenAccount)) }

    /// "Shared by 42 accounts" (a headline's sharers, folded).
    public func sharedBy(_ n: Int) -> String { "Shared by \(count(n, "account"))" }

    // MARK: Widgets (AE)

    /// "Trending over the last 24 hours: hashtag Silent Sunday, hashtag Volunteer ATV Show, …"
    /// `more` > 0 adds "and 16 more." (large widget).
    public func widget(_ items: [TrendSnapshot.Item], windowHours: Int, more: Int = 0) -> String {
        guard !items.isEmpty else { return noTrends(servers: []) }
        var names = items.map(inline)
        if more > 0 { names.append("and \(more) more") }
        return "Trending over \(window(windowHours)): " + names.joined(separator: ", ") + "."
    }

    /// Lock Screen and Watch: "Trending: hashtag Silent Sunday."
    public func glance(_ items: [TrendSnapshot.Item]) -> String {
        guard !items.isEmpty else { return noTrends(servers: []) }
        return "Trending: " + items.map(inline).joined(separator: ", ") + "."
    }

    // MARK: Thin or old data (AG)

    /// "Only 5 trending words over the last 24 hours." (followed by a "Show the last 7 days" button)
    public func onlyFew(_ n: Int, windowHours: Int, kinds: TrendSnapshot.Kinds = .both) -> String {
        let noun = kinds == .hashtags ? (n == 1 ? "hashtag" : "hashtags") : (n == 1 ? "word" : "words")
        return "Only \(n) trending \(noun) over \(window(windowHours))."
    }
    public static let showSevenDays = "Show the last 7 days"

    /// The 6-hour picker before there are counts from 6 hours ago (AX):
    /// "The last 6 hours need counts from 6 hours ago. They'll be ready at 10:31 PM."
    public func sixHoursNotReady(from: Date?, now: Date = .now) -> String {
        let when = from.map { "at " + time($0, now: now) } ?? "6 hours after this refresh"
        return "The last 6 hours need counts from 6 hours ago. They'll be ready \(when)."
    }

    /// Over 24 hours old: "As of yesterday, 6:40 PM. Not updated since then."
    public func stale(since date: Date, now: Date = .now) -> String {
        "As of \(time(date, now: now)). Not updated since then."
    }

    /// "Offline. Showing trends as of 2:10 PM."
    public func offline(asOf date: Date, now: Date = .now) -> String {
        "Offline. Showing trends as of \(time(date, now: now))."
    }

    /// "No trends yet. gluck.cc has no trends today." (followed by an "Add a server" button)
    public func noTrends(servers: [String]) -> String {
        servers.count == 1 ? "No trends yet. \(servers[0]) has no trends today." : "No trends yet."
    }
    public static let addServer = "Add a server"

    /// Whether a snapshot counts as old (AG): more than 24 hours.
    public static func isStale(_ date: Date, now: Date = .now) -> Bool { now.timeIntervalSince(date) > 86_400 }

    // MARK: Pieces

    /// "the last 24 hours", "the last 6 hours", "the last 7 days".
    public func window(_ hours: Int) -> String {
        hours % 24 == 0 && hours > 24 ? "the last \(hours / 24) days" : "the last \(hours) hours"
    }

    /// "2:10 PM" today, "yesterday, 6:40 PM", else "December 4, 6:40 PM"; follows the 12/24-hour setting.
    public func time(_ date: Date, now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var clock = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar)
        clock.timeZone = timeZone
        let t = date.formatted(clock)
        let out: String
        if calendar.isDate(date, inSameDayAs: now) {
            out = t
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            out = "yesterday, " + t
        } else {
            var day = Date.FormatStyle(locale: locale, calendar: calendar).month(.wide).day()
            day.timeZone = timeZone
            out = date.formatted(day) + ", " + t
        }
        // Formatted times contain narrow no-break spaces (U+202F); speech and tests want plain ones.
        return out.replacingOccurrences(of: "\u{202F}", with: " ")
    }

    func count(_ n: Int, _ noun: String) -> String {
        let number = n.formatted(.number.locale(locale))
        return "\(number) \(noun)\(n == 1 ? "" : "s")"
    }
}
