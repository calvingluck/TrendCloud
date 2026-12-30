import Foundation

/// Why a post by someone the reader doesn't follow is in their home feed. Servers don't say, so it's worked
/// out: one of its hashtags is among those the reader follows.
public struct FollowedTags: Sendable, Equatable {
    private let keys: Set<String>
    public init(_ names: [String]) { keys = Set(names.map(Self.key)) }
    public var isEmpty: Bool { keys.isEmpty }

    /// Mastodon treats "#Café", "#cafe" and "#CAFE" as one hashtag.
    static func key(_ name: String) -> String { name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// The followed hashtags of a post, written as in its text and in that order, without "#". Empty for boosts:
    /// those come from someone the reader follows.
    public func names(in post: Status) -> [String] {
        guard !post.isBoost, !keys.isEmpty else { return [] }
        let written = HashtagCasing.spellings(in: post.content).map { String($0.trimmingPrefix("#")) }
        var seen: Set<String> = []
        // Tags some servers send only as data come last.
        return (written + post.tags.map(\.name)).filter { keys.contains(Self.key($0)) && seen.insert(Self.key($0)).inserted }
    }

    /// The accounts among `posts` to ask the server about: only those can need the note.
    public func authorsToCheck(_ posts: [Status], reader: String, known: Set<String>) -> [String] {
        var seen = known.union([reader])
        return posts.filter { !names(in: $0).isEmpty }.map(\.account.id).filter { seen.insert($0).inserted }
    }

    /// "Followed Hashtags: #ISS #Satellites", each hashtag a link to its page.
    public static func line(_ names: [String]) -> AttributedString {
        var out = AttributedString(names.count == 1 ? "Followed Hashtag:" : "Followed Hashtags:")
        for name in names {
            var tag = AttributedString("#" + name)
            tag.link = PostText.hashtag("#" + name)
            out += AttributedString(" ") + tag
        }
        return out
    }
}

/// Which posts a feed lists, and what it doesn't cover (Settings › Include in home feeds, Include in local timelines, and
/// the feed's "…" menu). Replies below
/// the post they answer stay either way.
public struct FeedFilter: Sendable, Equatable {
    public var replies = true
    public var quotes = true
    public var boosts = true
    /// Home feeds: posts that are only there because of a followed hashtag.
    public var followedTags = true
    /// Posts and boosts by accounts marked as automated. A bot's post boosted by a person stays.
    public var bots = true
    /// What shows without a tap (user, 2026-12-25). Off: the post is listed with that part covered.
    public var reveals = Reveals()
    /// Only posts whose author picked one of these languages ("de"); empty: every language.
    public var languages: Set<String> = []
    public init(replies: Bool = true, quotes: Bool = true, boosts: Bool = true, followedTags: Bool = true, bots: Bool = true, reveals: Reveals = Reveals(), languages: Set<String> = []) {
        self.replies = replies; self.quotes = quotes; self.boosts = boosts; self.followedTags = followedTags; self.bots = bots; self.reveals = reveals; self.languages = languages
    }

    /// Everything, nothing covered ("Show all posts").
    public static let everything = FeedFilter(reveals: Reveals(warnings: true, sensitive: true, muted: true))

    public struct Reveals: Sendable, Equatable {
        /// The text behind a subject / warning.
        public var warnings: Bool
        public var sensitive: Bool
        /// Posts the account's own filters fold, blur or leave out.
        public var muted: Bool
        public init(warnings: Bool = false, sensitive: Bool = false, muted: Bool = false) {
            self.warnings = warnings; self.sensitive = sensitive; self.muted = muted
        }
    }

    /// The language of a post, or of the post it boosts, without its region ("pt" for "pt-BR"); "" when none is given.
    public static func language(of post: Status) -> String {
        post.shown.language?.split(whereSeparator: { "-_".contains($0) }).first?.lowercased() ?? ""
    }
    /// Asked before replies go below the posts they answer, so a reply isn't lost with a post in another language.
    public func speaks(_ post: Status) -> Bool { languages.isEmpty || languages.contains(Self.language(of: post)) }

    public func keeps(_ post: Status) -> Bool {
        if post.isBoost, !boosts { return false }
        if post.account.bot == true, !bots { return false }
        // A boosted reply was picked by the one who boosted it.
        if !post.isBoost, post.isReply, !replies { return false }
        return quotes || !post.shown.isQuote
    }
}

extension MastodonClient {
    /// The hashtags the account follows (up to 200).
    public func followedTags() async throws -> FollowedTags {
        let tags: [StatusTag] = try await get("/api/v1/followed_tags", ["limit": "200"])
        return FollowedTags(tags.map(\.name))
    }

    /// How the reader stands to several accounts, in one request (at most 40).
    public func relationships(with ids: [String]) async throws -> [Relationship] {
        guard !ids.isEmpty else { return [] }
        return try await get("/api/v1/accounts/relationships", items: ids.prefix(40).map { URLQueryItem(name: "id[]", value: $0) })
    }
}
