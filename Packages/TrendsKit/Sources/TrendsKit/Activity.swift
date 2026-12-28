import Foundation

/// One page of a list whose place isn't an item's own ID (favorites, followers): `next` asks for the one after it.
public struct Page<Item: Sendable>: Sendable {
    public let items: [Item]
    public let next: String?
    public init(items: [Item], next: String?) { self.items = items; self.next = next }

    /// The `max_id` of a Link header's "next" address.
    static func next(in header: String?) -> String? {
        guard let match = header?.firstMatch(of: /<([^>]*)>\s*;\s*rel="?next"?/) else { return nil }
        return URLComponents(string: String(match.1))?.queryItems?.first { $0.name == "max_id" }?.value
    }
}

/// An entry of a list that can't be read is left out, not the whole page.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

/// `/api/v1/notifications` entry.
public struct ServerNotification: Decodable, Sendable, Identifiable {
    /// The raw value is Mastodon's name for it.
    public enum Kind: String, Sendable, CaseIterable {
        case mention, boost = "reblog", favorite = "favourite", follow, followRequest = "follow_request", poll
        case edit = "update", post = "status", quote, quotedEdit = "quoted_update"
        case warning = "moderation_warning", lostFollows = "severed_relationships", signUp = "admin.sign_up", report = "admin.report"
        /// Anything newer.
        case other
    }
    public let id: String
    public let kind: Kind
    public let date: Date
    /// Who caused it. For moderation, nobody the person needs to know about.
    public let account: Account?
    public let status: Status?
    /// The report's or warning's ID on the server.
    public let caseID: String?
    /// Whom a report is about.
    public let target: Account?
    /// The server or account that lost follows were with.
    public let lostWith: String?
    /// The server's own words for a kind this app doesn't know (Mastodon 4.6+).
    public let fallback: String?

    private enum Keys: String, CodingKey {
        case id, type, date = "created_at", account, status, report, warning = "moderation_warning", event, fallback
        case target = "target_account", targetName = "target_name", title
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = Kind(rawValue: try c.decode(String.self, forKey: .type)) ?? .other
        date = try c.decode(Date.self, forKey: .date)
        account = try? c.decodeIfPresent(Account.self, forKey: .account)
        status = (try? c.decodeIfPresent(Status.self, forKey: .status))?.shown
        let report = try? c.nestedContainer(keyedBy: Keys.self, forKey: .report)
        let warning = try? c.nestedContainer(keyedBy: Keys.self, forKey: .warning)
        caseID = (try? report?.decode(String.self, forKey: .id)) ?? (try? warning?.decode(String.self, forKey: .id))
        target = try? report?.decode(Account.self, forKey: .target)
        lostWith = try? c.nestedContainer(keyedBy: Keys.self, forKey: .event).decode(String.self, forKey: .targetName)
        fallback = (try? c.nestedContainer(keyedBy: Keys.self, forKey: .fallback).decode(String.self, forKey: .title)).map(PostText.plain)
    }
}

/// A row of Notifications, or of Received mentions, boosts and favorites. Boosts of one post are one entry, and so are
/// its favorites (CR), and the new followers of one day.
public struct ActivityEntry: Sendable, Identifiable {
    public let id: String
    /// The newest one.
    public let notification: ServerNotification
    /// Everyone loaded so far, newest first.
    public private(set) var people: [Account]
    /// Every notification in it.
    public private(set) var ids: [String]
    public var kind: ServerNotification.Kind { notification.kind }
    public var date: Date { notification.date }
    public var status: Status? { notification.status }

    /// `all`: newest first; an older one joins the entry its post already has.
    public static func entries(_ all: [ServerNotification], calendar: Calendar = .current) -> [ActivityEntry] {
        var out: [ActivityEntry] = [], places: [String: Int] = [:], seen: Set<String> = []
        for one in all where seen.insert(one.id).inserted {
            let key = switch one.kind {
            case .boost, .favorite: one.status.map { "\(one.kind.rawValue) \($0.id)" } ?? one.id
            case .follow: "follow \(Int(calendar.startOfDay(for: one.date).timeIntervalSince1970))"
            default: one.id
            }
            if let i = places[key] {
                out[i].ids.append(one.id)
                if let who = one.account, !out[i].people.contains(where: { $0.id == who.id }) { out[i].people.append(who) }
            } else {
                places[key] = out.count
                out.append(ActivityEntry(id: key, notification: one, people: one.account.map { [$0] } ?? [], ids: [one.id]))
            }
        }
        return out
    }

    /// How many people it's about. The post's own count covers those not loaded yet.
    public var total: Int {
        max(people.count, kind == .boost ? status?.boosts ?? 0 : kind == .favorite ? status?.favorites ?? 0 : 0)
    }

    /// The link of "and 3 others" in `line`.
    public static let othersLink = URL(string: "trendcloud://others")!

    /// "Dana, Ben and 3 others boosted", each name a link to the profile. `reader`: the account's ID.
    public func line(reader: String) -> AttributedString {
        let mine = status?.account.id == reader
        switch kind {
        case .mention: return names + AttributedString(status?.visibility == "direct" ? " mentioned you privately" : " mentioned you")
        case .boost: return names + AttributedString(" boosted")
        case .favorite: return names + AttributedString(" favorited")
        case .follow: return names + AttributedString(" followed you")
        case .followRequest: return names + AttributedString(" asked to follow you")
        case .poll: return AttributedString(mine ? "Your poll has ended" : "A poll you voted in has ended")
        case .edit: return names + AttributedString(" edited a post you boosted")
        case .post: return names + AttributedString(" posted")
        case .quote: return names + AttributedString(" quoted your post")
        case .quotedEdit: return names + AttributedString(" edited a post you quoted")
        case .warning: return AttributedString("Your server's moderators sent you a warning")
        case .lostFollows: return AttributedString("Some follows were removed" + (notification.lostWith.map { ": \($0) was blocked or suspended" } ?? ""))
        case .signUp: return names + AttributedString(" signed up")
        case .report: return AttributedString("New report") + (notification.target.map { AttributedString(" about ") + Self.link($0) } ?? AttributedString())
        case .other: return AttributedString(notification.fallback ?? "New kind of notification")
        }
    }

    private var names: AttributedString {
        guard !people.isEmpty else { return AttributedString("Someone") }
        let shown = people.prefix(2).map(Self.link), others = total - shown.count
        var out = shown[0]
        if shown.count == 2 { out += AttributedString(others > 0 ? ", " : " and ") + shown[1] }
        if others > 0 {
            var rest = AttributedString("\(others.formatted()) other\(others == 1 ? "" : "s")")
            rest.link = Self.othersLink
            out += AttributedString(" and ") + rest
        }
        return out
    }

    private static func link(_ who: Account) -> AttributedString {
        var name = AttributedString(who.name)
        name.link = who.url.flatMap(URL.init(string:)).flatMap(PostText.person)
        return name
    }

    /// Where the server's website shows it, for what the app has no page for.
    public func page(on host: String) -> URL? {
        let path: String? = switch kind {
        case .warning: notification.caseID.map { "/disputes/strikes/\($0)" } ?? "/notifications"
        case .lostFollows: "/severed_relationships"
        case .report: notification.caseID.map { "/admin/reports/\($0)" } ?? "/notifications"
        case .other: "/notifications"
        default: nil
        }
        return path.flatMap { URL(string: "https://\(host)\($0)") }
    }
}

extension Status {
    /// Names someone other than its author (CT): replies too, but not a thread's own next posts.
    public var namesOthers: Bool { mentions.contains { $0.id != account.id } }
}

/// A list of people a server gives.
public enum PeopleList: Hashable, Sendable {
    case followers(of: String), following(by: String), boosted(post: String), favorited(post: String)

    var path: String {
        switch self {
        case .followers(let id): "/api/v1/accounts/\(id)/followers"
        case .following(let id): "/api/v1/accounts/\(id)/following"
        case .boosted(let id): "/api/v1/statuses/\(id)/reblogged_by"
        case .favorited(let id): "/api/v1/statuses/\(id)/favourited_by"
        }
    }
}

extension MastodonClient {
    /// The account's notifications, newest first; `kinds` empty: all of them.
    public func notifications(_ kinds: [ServerNotification.Kind] = [], maxID: String? = nil, limit: Int = 40) async throws -> Page<ServerNotification> {
        var items = kinds.map { URLQueryItem(name: "types[]", value: $0.rawValue) }
        // For the others the server sends a text of its own.
        if kinds.isEmpty { items += ServerNotification.Kind.allCases.filter { $0 != .other }.map { URLQueryItem(name: "supported_types[]", value: $0.rawValue) } }
        let page: Page<ServerNotification> = try await page("/api/v1/notifications", items, maxID: maxID, limit: limit)
        // Servers that don't know `types` send everything.
        return kinds.isEmpty ? page : Page(items: page.items.filter { kinds.contains($0.kind) }, next: page.next)
    }

    /// The posts the account favorited, the last favorited first.
    public func favorites(maxID: String? = nil, limit: Int = 40) async throws -> Page<Status> {
        try await page("/api/v1/favourites", [], maxID: maxID, limit: limit)
    }

    /// Someone's posts to look through: their boosts and posts without replies, or everything they wrote themselves.
    public func posts(by id: String, boosts: Bool, maxID: String?, limit: Int) async throws -> [Status] {
        var query = [boosts ? "exclude_replies" : "exclude_reblogs": "true", "limit": "\(limit)"]
        if let maxID { query["max_id"] = maxID }
        return try await get("/api/v1/accounts/\(id)/statuses", query)
    }

    public func people(_ list: PeopleList, maxID: String? = nil, limit: Int = 40) async throws -> Page<Account> {
        try await page(list.path, [], maxID: maxID, limit: limit)
    }

    /// Accepts or declines someone who asked to follow the account.
    public func answerFollowRequest(from id: String, accept: Bool) async throws {
        struct Answer: Decodable {}
        let _: Answer = try await send("/api/v1/follow_requests/\(id)/\(accept ? "authorize" : "reject")", body: Data(), type: "application/x-www-form-urlencoded")
    }

    private func page<Item: Decodable & Sendable>(_ path: String, _ items: [URLQueryItem], maxID: String?, limit: Int) async throws -> Page<Item> {
        let more = [URLQueryItem(name: "limit", value: "\(limit)")] + (maxID.map { [URLQueryItem(name: "max_id", value: $0)] } ?? [])
        let (all, link): ([Lenient<Item>], String?) = try await getWithLink(path, items: items + more)
        return Page(items: all.compactMap(\.value), next: Page<Item>.next(in: link))
    }
}
