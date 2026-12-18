import Foundation

/// Which words from posts may enter the cloud (decision AZ): names and name phrases used by
/// 3+ accounts, and other words only when they already trend as a hashtag or headline word
/// ("backed"; posts then add their accounts). Everyday words ("moment", "read") stay out.
public enum PostWords {
    public static let minimumAccounts = 3

    public struct Word: Sendable, Equatable {
        public var display: String
        public var key: String
        public var accounts: Int
        public var absorbs: [String]
        public var isName: Bool
        public var backed: Bool
    }

    /// `backed`: match keys (`TrendMerger.matchKey`) of the hashtags and headline words trending now.
    public static func select(_ result: WordCounter.Result, backed: Set<String>) -> [Word] {
        result.ranked().compactMap { entry in
            let isName = result.isName(entry.key)
            let isBacked = backed.contains(TrendMerger.matchKey(entry.key))
            // A single name counts only from accounts using it on its own ("Los", "White" stay out).
            let nameAccounts = entry.key.contains(" ") ? entry.accounts : result.soloNameAccounts[entry.key]?.count ?? 0
            guard isBacked || (isName && nameAccounts >= minimumAccounts) else { return nil }
            return Word(display: entry.display, key: entry.key, accounts: entry.accounts, absorbs: entry.absorbs,
                        isName: isName, backed: isBacked)
        }
    }
}

extension PostWords {
    /// How much of each federated feed to sample (BA: the Mac only for now).
    public static let samplePosts = 400
    public static let sampleHours: Double = 3
    /// Posts kept per word for its page.
    public static let postsPerWord = 20

    /// Cloud entries from sampled posts, for the 24-hour window: names on their own, and backed words
    /// that `combine` merges into their hashtag or headline word. Posts are one source: score 1 + share
    /// of the top post word; accounts go to `postAccounts`, not `accounts` (they may overlap).
    public static func items(_ words: [Word]) -> [CloudItem] {
        let top = Double(words.map(\.accounts).max() ?? 1)
        return words.map {
            var item = CloudItem(key: $0.key, display: $0.display, kind: .word, score: 1 + Double($0.accounts) / top,
                                 accounts: 0, servers: [], direction: .steady, linkTitles: [])
            item.postAccounts = $0.accounts
            return item
        }
    }

    /// The counted posts behind each word, by match key, newest first, listable ones only.
    public static func postsByWord(_ result: WordCounter.Result, _ words: [Word], posts: [ListedPost],
                                   counter: WordCounter) -> [String: [ListedPost]] {
        let byURL = Dictionary(posts.compactMap { p in p.status.url.map { ($0, p) } }, uniquingKeysWith: { a, _ in a })
        var out: [String: [ListedPost]] = [:]
        for word in words {
            let listed = (result.statusesPerWord[word.key] ?? []).compactMap { byURL[$0] }
            let kept = Array(WordPosts.filter(listed, counter: counter, skipCheck: false).prefix(postsPerWord))
            if !kept.isEmpty { out[TrendMerger.matchKey(word.key)] = kept }
        }
        return out
    }
}

/// A post as saved for a word's page (the server's JSON format isn't kept).
public struct SavedPost: Codable, Sendable {
    struct Media: Codable, Sendable { var type: String; var alt: String?; var url: String?; var preview: String?; var aspect: Double? }
    var server: String, source: SourceKind
    var id: String, created: Date, language: String?, content: String, url: String?
    var accountID: String, acct: String, bot: Bool?, indexable: Bool?, profile: String?
    var media: [Media]
    var inReplyTo: String?, mentions: [[String]]   // [id, acct]
    var quoted: Bool, quotedAcct: String?

    public init(_ p: ListedPost) {
        let s = p.status
        server = p.server; source = p.source
        id = s.id; created = s.createdAt; language = s.language; content = s.content; url = s.url
        accountID = s.account.id; acct = s.account.acct; bot = s.account.bot; indexable = s.account.indexable; profile = s.account.url
        media = s.media.map { Media(type: $0.type, alt: $0.description, url: $0.url, preview: $0.previewURL, aspect: $0.aspect) }
        inReplyTo = s.inReplyToAccountID; mentions = s.mentions.map { [$0.id, $0.acct] }
        quoted = s.quote != nil; quotedAcct = s.quote?.quotedAcct
    }

    public var listed: ListedPost {
        let status = Status(id: id, createdAt: created, language: language, content: content, url: url,
                            account: Account(id: accountID, acct: acct, bot: bot, indexable: indexable, url: profile),
                            media: media.map { MediaAttachment(type: $0.type, description: $0.alt, url: $0.url, previewURL: $0.preview, aspect: $0.aspect) },
                            inReplyToAccountID: inReplyTo,
                            mentions: mentions.compactMap { $0.count == 2 ? Mention(id: $0[0], acct: $0[1]) : nil },
                            quote: quoted ? QuoteInfo(quotedAcct: quotedAcct) : nil)
        return ListedPost(status: status, server: server, source: source)
    }
}
