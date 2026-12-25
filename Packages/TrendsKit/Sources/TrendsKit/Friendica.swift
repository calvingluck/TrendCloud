import Foundation

/// Friendica servers (decision CJ) answer Mastodon's trends requests, with other numbers behind them
/// (checked in its source, 2026-12-25):
/// - Hashtags: different people over the last 24 hours, dated now, without earlier days. They count like a
///   Mastodon server's for 24 hours; there's nothing to work out 6 hours from.
/// - Links: people who commented on or reacted to one post with that link, up to a week old. Not people who
///   shared it, so they only weigh the headlines against each other, like Lemmy's votes.
/// - Nobody reviews either list. Hashtag feeds need a login; the local timeline does on some servers.
public enum Friendica {
    public static let software = "friendica"

    /// All Friendica servers' headlines as one source: the same page trends on most of them, and would
    /// otherwise count once for each. Without those a Mastodon server lists too (`known` titles).
    static func headlines(_ servers: [String: [TrendLink]], known: Set<String>) -> [TrendLink] {
        var best: [String: TrendLink] = [:]
        for link in servers.sorted(by: { $0.key < $1.key }).flatMap(\.value) where !known.contains(link.title) && !link.title.isEmpty {
            if let other = best[link.title], people(other) >= people(link) { continue }
            best[link.title] = link
        }
        return best.values.sorted { (people($1), $0.title) < (people($0), $1.title) }
    }

    /// People in the conversation about a link.
    static func people(_ link: TrendLink) -> Int { link.history.first?.accounts ?? 0 }
}
