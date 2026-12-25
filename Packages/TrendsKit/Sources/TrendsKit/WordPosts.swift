import Foundation

/// A post listed under a word, with the server it was read from (for "@anna@journa.host").
public struct ListedPost: Sendable, Identifiable {
    public var status: Status
    public var server: String
    public var source: SourceKind

    /// The logged-in account it was read with ("calvin@gluck.cc"), if any.
    public var account: String?

    public init(status: Status, server: String, source: SourceKind = .mastodon, account: String? = nil) {
        self.status = status; self.server = server; self.source = source; self.account = account
    }

    public var id: String { status.url ?? server + "/" + status.id }

    /// The server a post was written on and its ID there, from a Mastodon-style link
    /// ("https://journa.host/@anna/1157…"); nil for other links (Misskey "/notes/…").
    public var origin: (host: String, id: String)? {
        guard let link = status.url.flatMap(URL.init), link.scheme == "https", let host = link.host(),
              let match = link.path().wholeMatch(of: /\/@[^\/]+\/([0-9]+)/) else { return nil }
        return (host, String(match.1))
    }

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
            for host in servers where platforms[host] != .friendica {   // its hashtag feeds need a login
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

    /// Who shared a headline, or why nobody is listed (BF).
    public struct Sharers: Sendable {
        public enum Problem: Sendable, Equatable {
            case slow(String)          // the server didn't answer in time
            case needsLogin(String)    // its link feeds need a login
            case allFiltered           // every post was left out (bots, content warnings, opted out of search)
            case notListed             // no server lists it (the link doesn't trend there any more)
        }
        public var posts: [ListedPost]
        public var problem: Problem?
        public init(posts: [ListedPost], problem: Problem? = nil) { self.posts = posts; self.problem = problem }
    }

    /// Who shared a trending headline (AL): posts linking to it, newest first, up to `limit`.
    /// Only servers where the link trends list it, so `servers` should be the headline's own (BF),
    /// most accounts first. The person is waiting, so each server gets up to 30 s.
    public static func sharers(of url: String, servers: [String], counter: WordCounter, limit: Int = 10,
                               timeout: TimeInterval = 30) async -> Sharers {
        var problems: [Sharers.Problem] = []
        for host in servers {
            let posts: [Status]
            do {
                posts = try await MastodonClient(host: host, timeout: timeout).linkTimeline(url)
            } catch let error as URLError where error.code == .timedOut {
                problems.append(.slow(host)); continue
            } catch ClientError.http(let code) where [401, 403, 422].contains(code) {
                problems.append(.needsLogin(host)); continue
            } catch {
                continue   // 404: the link doesn't trend there
            }
            guard !posts.isEmpty else { continue }
            // Language doesn't matter here: anyone who shared the link counts.
            let listed = posts.map { ListedPost(status: $0, server: host) }.filter { post in
                let reason = counter.skipReason(post.status)
                return reason == nil || reason == "other language"
            }
            let kept = Array(filter(listed, counter: counter, skipCheck: false).prefix(limit))
            if !kept.isEmpty { return Sharers(posts: kept) }
            problems.append(.allFiltered)
        }
        return Sharers(posts: [], problem: problems.first { $0 == .allFiltered }
                       ?? problems.first { if case .slow = $0 { true } else { false } }
                       ?? problems.first ?? .notListed)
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
