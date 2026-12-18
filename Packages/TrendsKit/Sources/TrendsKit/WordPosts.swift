import Foundation

/// A post listed under a word, with the server it was read from (for "@anna@journa.host").
public struct ListedPost: Sendable, Identifiable {
    public var status: Status
    public var server: String
    public var source: SourceKind = .mastodon
    public var id: String { status.url ?? server + "/" + status.id }

    /// "@anna@journa.host": local accounts get the server's name added.
    public var author: String { full(status.account.acct) }
    /// "@ben@mastodon.social" for a reply, nil otherwise or when the account is unknown.
    public var repliedTo: String? { status.repliedTo.map(full) }
    public var quoted: String? { status.quote?.quotedAcct.map(full) }

    func full(_ acct: String) -> String { "@" + (acct.contains("@") ? acct : acct + "@" + server) }
}

/// The posts behind a hashtag, loaded when its page opens (one page of the tag's feed on each
/// server that allows it). Filtered like the counting (decisions F, Z): no content warnings,
/// sensitive posts, bots or #nobot accounts; `indexable: false` accounts are not listed unless
/// the user turned that on.
public enum WordPosts {
    public static let limit = 50

    /// Misskey-family servers (`platforms`) are read with their tag search (one request of ~20 notes).
    public static func load(hashtag: String, servers: [String], platforms: [String: ServerPlatform] = [:],
                            counter: WordCounter) async -> [ListedPost] {
        let pages: [[ListedPost]] = await withTaskGroup(of: [ListedPost].self) { group in
            for host in servers {
                group.addTask {
                    if platforms[host] == .misskey {
                        let notes = (try? await MisskeyClient(host: host).notes(tag: hashtag)) ?? []
                        return notes.compactMap { $0.status(server: host) }.map { ListedPost(status: $0, server: host) }
                    }
                    let posts = (try? await MastodonClient(host: host).tagTimeline(hashtag)) ?? []
                    return posts.map { ListedPost(status: $0, server: host) }
                }
            }
            var all: [[ListedPost]] = []
            for await page in group { all.append(page) }
            return all
        }
        return filter(pages.flatMap { $0 }, counter: counter)
    }

    /// Who shared a trending headline (AL): posts linking to it, newest first, up to `limit`.
    /// Tries the servers in turn; only servers whose link feeds are public answer.
    public static func sharers(of url: String, servers: [String], counter: WordCounter, limit: Int = 10) async -> [ListedPost] {
        for host in servers {
            guard let posts = try? await MastodonClient(host: host).linkTimeline(url), !posts.isEmpty else { continue }
            // Language doesn't matter here: anyone who shared the link counts.
            let listed = posts.map { ListedPost(status: $0, server: host) }.filter { post in
                let reason = counter.skipReason(post.status)
                return reason == nil || reason == "other language"
            }
            return Array(filter(listed, counter: counter, skipCheck: false).prefix(limit))
        }
        return []
    }

    /// Filtered, one copy of each post (the same post arrives from several servers), newest first.
    public static func filter(_ posts: [ListedPost], counter: WordCounter, skipCheck: Bool = true) -> [ListedPost] {
        var seen: Set<String> = []
        return posts
            .filter { !skipCheck || counter.skipReason($0.status) == nil }
            .filter { counter.listNonIndexable || $0.status.account.indexable != false }
            .sorted { $0.status.createdAt > $1.status.createdAt }
            .filter { seen.insert($0.status.url ?? $0.id).inserted }
            .prefix(limit)
            .map { $0 }
    }
}
