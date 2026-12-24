import Foundation

/// The order of posts in a feed (Settings › Feeds).
public enum FeedOrder: String, Sendable, CaseIterable {
    case newestFirst, oldestFirst
}

/// `/api/v1/statuses/:id/context`: the thread around a post.
public struct ThreadContext: Decodable, Sendable {
    public let ancestors: [Status]
    public let descendants: [Status]
    public init(ancestors: [Status], descendants: [Status]) { self.ancestors = ancestors; self.descendants = descendants }

    /// What a server returns at most without a login; a full list probably has more.
    public static let publicDescendants = 60
}

/// A reply under a post: `depth` 1 answers the post itself, 2 answers a reply, and so on.
public struct ThreadedReply: Sendable, Identifiable {
    public let status: Status
    public let depth: Int
    public var id: String { status.id }
}

public enum FeedThreads {
    /// The replies under `id`, each directly below the post it answers, oldest first.
    public static func nested(_ posts: [Status], under id: String) -> [ThreadedReply] {
        var children: [String: [Status]] = [:]
        var seen: Set<String> = [id]
        for post in posts {
            guard let parent = post.inReplyToID, seen.insert(post.id).inserted else { continue }
            children[parent, default: []].append(post)
        }
        var out: [ThreadedReply] = []
        func add(_ parent: String, depth: Int) {
            for post in (children[parent] ?? []).sorted(by: { isOlder($0, $1) }) {
                out.append(ThreadedReply(status: post, depth: depth))
                add(post.id, depth: depth + 1)
            }
        }
        add(id, depth: 1)
        return out
    }

    /// A post of the feed with the replies known so far.
    public struct Entry: Sendable, Identifiable {
        public let status: Status
        public let replies: [ThreadedReply]
        public var id: String { status.id }
        /// The post itself; `status` is the boost when someone boosted it.
        public var shown: Status { status.shown }
    }

    /// The feed's posts in order, each with its replies below it. A reply shown under its post isn't
    /// repeated as a post of its own (BI). `loaded`: the replies fetched for each post, by its own ID (not the boost's).
    public static func entries(_ posts: [Status], loaded: [String: [Status]], order: FeedOrder) -> [Entry] {
        var unique: Set<String> = []
        // Oldest first here, so a thread's first post claims its replies before they get entries.
        let sorted = posts.filter { unique.insert($0.id).inserted }.sorted(by: isOlder)
        let feedReplies = sorted.filter { $0.inReplyToID != nil }
        var claimed: Set<String> = []
        var out: [Entry] = []
        for post in sorted where !claimed.contains(post.shown.id) {
            let replies = nested(feedReplies + (loaded[post.shown.id] ?? []), under: post.shown.id)
            claimed.formUnion(replies.map(\.id))
            out.append(Entry(status: post, replies: replies))
        }
        return order == .oldestFirst ? out : out.reversed()
    }

    /// Older by post ID, which is how servers page a feed; IDs that aren't numbers go by date.
    static func isOlder(_ a: Status, _ b: Status) -> Bool {
        if let x = UInt64(a.id), let y = UInt64(b.id) { return x < y }
        return a.createdAt < b.createdAt
    }

    /// A post ID for a moment in time (Mastodon: milliseconds in the upper 48 bits), for starting a
    /// feed in the past.
    public static func id(at date: Date) -> String {
        String(UInt64(max(0, date.timeIntervalSince1970) * 1000) << 16)
    }

    /// The ID just before a post's, so that `min_id` includes the post itself.
    public static func id(before id: String) -> String {
        UInt64(id).map { String($0 == 0 ? 0 : $0 - 1) } ?? id
    }
}
