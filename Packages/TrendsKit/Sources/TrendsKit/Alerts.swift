import Foundation

/// The kinds of notifications that can be switched on and off as alerts (DD).
public enum AlertKind: String, CaseIterable, Sendable {
    case mentions, boosts, favorites, follows, polls, others

    public var title: String {
        switch self {
        case .mentions: "Mentions"
        case .boosts: "Boosts"
        case .favorites: "Favorites"
        case .follows: "New followers and requests"
        case .polls: "Ended polls"
        case .others: "Everything else"
        }
    }
    public init(_ kind: ServerNotification.Kind) {
        self = switch kind {
        case .mention, .quote: .mentions
        case .boost: .boosts
        case .favorite: .favorites
        case .follow, .followRequest: .follows
        case .poll: .polls
        default: .others
        }
    }
    public var notifications: [ServerNotification.Kind] { ServerNotification.Kind.allCases.filter { AlertKind($0) == self } }
}

/// An alert for one or more notifications of an account.
public struct ServerAlert: Sendable, Equatable {
    public let title: String
    /// The post's text, or only its subject / warning when it has one.
    public let body: String
    /// The notifications it stands for, newest first.
    public let ids: [String]
    /// When it happened: the newest one's time, or the oldest one's when the alert only counts them.
    public let date: Date
    private var isCount = false

    /// "8:09 AM", for alerts that come late: the system shows when it got them ("1m ago") and lets no app change
    /// that. Nil within 2 minutes; the day comes along when it's another one.
    public func time(now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard now.timeIntervalSince(date) >= 120 else { return nil }
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        if !calendar.isDate(date, inSameDayAs: now) { style = style.month(.abbreviated).day() }
        return (isCount ? "Since " : "") + date.formatted(style)
    }

    /// With more than this at once, one alert says how many there are.
    public static let most = 5

    /// Alerts for what came after `last`, oldest first, so the newest ends up on top. `all`: newest first. Those read
    /// meanwhile, on another device or the website, are left out.
    public static func alerts(for all: [ServerNotification], after last: String, kinds: Set<AlertKind>, reader: String,
                              isUnread: (String) -> Bool) -> [ServerAlert] {
        guard let last = UInt64(last) else { return [] }
        let new = all.filter { one in (UInt64(one.id) ?? 0) > last && kinds.contains(AlertKind(one.kind)) && isUnread(one.id) }
        let entries = ActivityEntry.entries(new)
        if entries.count > most {
            return [ServerAlert(title: "\(new.count.formatted()) new notifications", body: "", ids: new.map(\.id), date: new.last?.date ?? .now, isCount: true)]
        }
        return entries.reversed().map { ServerAlert(title: title($0, reader: reader), body: body($0.status), ids: $0.ids, date: $0.date) }
    }

    /// The newest ID, where the next look starts.
    public static func newest(_ all: [ServerNotification]) -> String? {
        all.compactMap { UInt64($0.id) }.max().map(String.init)
    }

    /// Only the new ones are named and counted, not everyone who ever boosted the post.
    private static func title(_ entry: ActivityEntry, reader: String) -> String {
        let people = entry.people.map(\.name)
        let who = switch people.count {
        case 0: "Someone"
        case 1: people[0]
        case 2: "\(people[0]) and \(people[1])"
        default: "\(people[0]), \(people[1]) and \(people.count - 2) other\(people.count == 3 ? "" : "s")"
        }
        switch entry.kind {
        // The important words first: the system cuts off long titles (DI).
        case .mention where entry.status?.visibility == "direct": return "Private mention from " + who
        case .boost: return who + " boosted your post"
        case .favorite: return who + " favorited your post"
        case .follow: return who + " followed you"
        default: return String(entry.line(reader: reader).characters)
        }
    }

    private static func body(_ status: Status?) -> String {
        guard let status else { return "" }
        if !status.spoilerText.isEmpty { return status.spoilerText }
        let filters = status.warnings(in: "notifications")
        if !filters.isEmpty { return "Filtered: " + filters.joined(separator: ", ") }
        return String(WordCounter.plainText(status.content).trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
    }
}
