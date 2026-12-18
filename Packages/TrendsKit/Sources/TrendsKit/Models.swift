import Foundation

/// Where an item came from (decision H). Mastodon (the fediverse) is the only one the app
/// reads so far; Bluesky has a feasibility test; Threads and RSS come later.
/// What a fediverse server runs, for reading its trends (decision AT).
public enum ServerPlatform: String, Codable, Sendable {
    case mastodon   // Mastodon and servers with its trends API
    case misskey    // Misskey, Sharkey, Iceshrimp, Firefish …
}

public enum SourceKind: String, Codable, Sendable, CaseIterable {
    case mastodon
    case bluesky

    /// The name in Settings: "Fediverse" covers Mastodon and servers that talk to it.
    public var displayName: String {
        switch self {
        case .mastodon: "Fediverse"
        case .bluesky: "Bluesky"
        }
    }
}

/// One day of a trend's history. Mastodon sends the numbers as strings.
public struct TrendDay: Decodable, Sendable, Equatable {
    public let day: Date
    public let uses: Int
    public let accounts: Int

    public init(day: Date, uses: Int, accounts: Int) {
        self.day = day; self.uses = uses; self.accounts = accounts
    }

    enum CodingKeys: String, CodingKey { case day, uses, accounts }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = Date(timeIntervalSince1970: TimeInterval(Int(try c.decode(String.self, forKey: .day)) ?? 0))
        uses = Int(try c.decode(String.self, forKey: .uses)) ?? 0
        accounts = Int(try c.decode(String.self, forKey: .accounts)) ?? 0
    }
}

/// `/api/v1/trends/tags` entry. `history[0]` is the current (partial) UTC day.
public struct TrendTag: Decodable, Sendable {
    public let name: String
    public let url: String
    public let history: [TrendDay]

    public init(name: String, url: String, history: [TrendDay]) {
        self.name = name; self.url = url; self.history = history
    }
}

/// `/api/v1/trends/links` entry.
public struct TrendLink: Decodable, Sendable {
    public let url: String
    public let title: String
    public let providerName: String?
    /// When the article was published, if the server says (newer Mastodon versions).
    public let publishedAt: Date?
    public let history: [TrendDay]

    public init(url: String, title: String, providerName: String? = nil, publishedAt: Date? = nil, history: [TrendDay]) {
        self.url = url; self.title = title; self.providerName = providerName; self.publishedAt = publishedAt
        self.history = history
    }

    enum CodingKeys: String, CodingKey { case url, title, providerName = "provider_name", publishedAt = "published_at", history }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        title = try c.decode(String.self, forKey: .title)
        providerName = try c.decodeIfPresent(String.self, forKey: .providerName)
        publishedAt = try? c.decodeIfPresent(Date.self, forKey: .publishedAt)
        history = try c.decode([TrendDay].self, forKey: .history)
    }
}

public struct Account: Decodable, Sendable {
    public let id: String
    public let acct: String
    public let bot: Bool?
    public let indexable: Bool?
    public let note: String?
    /// The profile page ("https://journa.host/@anna").
    public let url: String?

    public init(id: String, acct: String, bot: Bool? = nil, indexable: Bool? = nil, note: String? = nil, url: String? = nil) {
        self.id = id; self.acct = acct; self.bot = bot; self.indexable = indexable; self.note = note; self.url = url
    }
}

/// A photo, video or sound attached to a post.
public struct MediaAttachment: Decodable, Sendable {
    public let type: String          // image, gifv, video, audio, unknown
    public let description: String?  // alt text
    public let url: String?
    public let previewURL: String?
    /// Width ÷ height, when the server gives it.
    public let aspect: Double?

    public init(type: String, description: String? = nil, url: String? = nil, previewURL: String? = nil, aspect: Double? = nil) {
        self.type = type; self.description = description; self.url = url; self.previewURL = previewURL; self.aspect = aspect
    }

    enum CodingKeys: String, CodingKey { case type, description, url, previewURL = "preview_url", meta }
    private struct Meta: Decodable {
        struct Size: Decodable { let aspect: Double? }
        let small: Size?
        let original: Size?
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decode(String.self, forKey: .type)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        previewURL = try c.decodeIfPresent(String.self, forKey: .previewURL)
        // Optional extra: odd metadata must not lose the attachment.
        let meta = try? c.decodeIfPresent(Meta.self, forKey: .meta)
        aspect = (meta?.small?.aspect ?? meta?.original?.aspect).flatMap { $0 > 0 ? $0 : nil }
    }

    /// The image to show in a list (the server's small preview when there is one);
    /// nil for other media and for addresses that aren't https.
    public var image: PostImage? {
        guard type == "image", let s = previewURL ?? url, let link = URL(string: s), link.scheme == "https" else { return nil }
        return PostImage(url: link, alt: description, aspect: aspect)
    }
}

/// An image shown with a post.
public struct PostImage: Sendable, Equatable {
    public let url: URL
    public let alt: String?
    public let aspect: Double?

    /// The author's alt text; nil when missing or blank.
    public var altText: String? {
        let text = alt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    /// For VoiceOver: the author's alt text, or a plain note that there is none.
    public var spoken: String { altText.map { "Photo: " + $0 } ?? "Photo, no description" }
}

public struct Mention: Decodable, Sendable {
    public let id: String
    public let acct: String
    public init(id: String, acct: String) { self.id = id; self.acct = acct }
}

/// The account a quote post quotes (Mastodon 4.5+). Only the quoted post's author is kept.
public struct QuoteInfo: Decodable, Sendable {
    public let quotedAcct: String?
    public init(quotedAcct: String?) { self.quotedAcct = quotedAcct }

    enum Keys: String, CodingKey { case quotedStatus = "quoted_status", account, acct }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let status = try? c.nestedContainer(keyedBy: Keys.self, forKey: .quotedStatus)
        let account = try? status?.nestedContainer(keyedBy: Keys.self, forKey: .account)
        quotedAcct = try? account?.decodeIfPresent(String.self, forKey: .acct)
    }
}

public struct StatusTag: Decodable, Sendable {
    public let name: String
}

public struct Status: Decodable, Sendable {
    public let id: String
    public let createdAt: Date
    public let language: String?
    public let content: String
    public let url: String?
    public let sensitive: Bool
    public let spoilerText: String
    public let account: Account
    public let tags: [StatusTag]
    public let media: [MediaAttachment]
    /// Set on replies: the account replied to.
    public let inReplyToAccountID: String?
    public let mentions: [Mention]
    /// Set on quote posts.
    public let quote: QuoteInfo?

    public init(id: String, createdAt: Date, language: String?, content: String, url: String? = nil,
                sensitive: Bool = false, spoilerText: String = "", account: Account, tags: [StatusTag] = [],
                media: [MediaAttachment] = [], inReplyToAccountID: String? = nil, mentions: [Mention] = [],
                quote: QuoteInfo? = nil) {
        self.id = id; self.createdAt = createdAt; self.language = language; self.content = content; self.url = url
        self.sensitive = sensitive; self.spoilerText = spoilerText; self.account = account; self.tags = tags
        self.media = media; self.inReplyToAccountID = inReplyToAccountID; self.mentions = mentions; self.quote = quote
    }

    enum CodingKeys: String, CodingKey {
        case id, createdAt = "created_at", language, content, url, sensitive, spoilerText = "spoiler_text", account, tags
        case media = "media_attachments", inReplyToAccountID = "in_reply_to_account_id", mentions, quote
    }

    public var isReply: Bool { inReplyToAccountID != nil }
    public var isQuote: Bool { quote != nil }

    /// The account replied to, as Mastodon writes it ("ben@mastodon.social", or "ben" on the
    /// same server); nil when unknown.
    public var repliedTo: String? {
        guard let id = inReplyToAccountID else { return nil }
        if id == account.id { return account.acct }
        return mentions.first { $0.id == id }?.acct
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        language = try c.decodeIfPresent(String.self, forKey: .language)
        content = try c.decode(String.self, forKey: .content)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        sensitive = try c.decodeIfPresent(Bool.self, forKey: .sensitive) ?? false
        spoilerText = try c.decodeIfPresent(String.self, forKey: .spoilerText) ?? ""
        account = try c.decode(Account.self, forKey: .account)
        tags = try c.decodeIfPresent([StatusTag].self, forKey: .tags) ?? []
        media = (try? c.decodeIfPresent([MediaAttachment].self, forKey: .media)) ?? []
        inReplyToAccountID = try? c.decodeIfPresent(String.self, forKey: .inReplyToAccountID)
        mentions = (try? c.decodeIfPresent([Mention].self, forKey: .mentions)) ?? []
        quote = try? c.decodeIfPresent(QuoteInfo.self, forKey: .quote)
    }

    /// "2 photos", "1 video", "1 photo, 1 video"; nil without attachments.
    public var mediaNote: String? { Self.note(media) }

    /// The images to show with the post.
    public var images: [PostImage] { media.compactMap(\.image) }
    /// `mediaNote` for what `images` leaves out (videos, sounds).
    public var otherMediaNote: String? { Self.note(media.filter { $0.image == nil }) }

    private static func note(_ media: [MediaAttachment]) -> String? {
        var counts: [(String, Int)] = []
        func add(_ noun: String) {
            if let i = counts.firstIndex(where: { $0.0 == noun }) { counts[i].1 += 1 } else { counts.append((noun, 1)) }
        }
        for m in media {
            switch m.type {
            case "image": add("photo")
            case "video", "gifv": add("video")
            case "audio": add("sound")
            default: add("attachment")
            }
        }
        guard !counts.isEmpty else { return nil }
        return counts.map { "\($0.1) \($0.0)\($0.1 == 1 ? "" : "s")" }.joined(separator: ", ")
    }

    /// The post as plain text for a preview: paragraphs and line breaks kept, links and
    /// hashtags kept as their visible text ("#SilentSunday", "@anna").
    public var previewText: String {
        var s = content
        s = s.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "</p>\\s*<p[^>]*>", with: "\n\n", options: [.regularExpression, .caseInsensitive])
        // Mastodon hides the middle of long links in <span class="invisible">.
        s = s.replacingOccurrences(of: "<span class=\"invisible\">[^<]*</span>", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " "]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum MastodonJSON {
    /// Decoder for Mastodon dates ("2026-11-23T04:37:12.000Z", with or without fractions).
    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(s, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) { return date }
            if let date = try? Date(s, strategy: .iso8601) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(s)"))
        }
        return d
    }
}
