import Foundation

/// Where an item came from (decision H). Mastodon (the fediverse) is the only one the app
/// reads so far; Bluesky has a feasibility test; Threads and RSS come later.
/// What a fediverse server runs, for reading its trends (decision AT).
public enum ServerPlatform: String, Codable, Sendable {
    case mastodon   // Mastodon and servers with its trends API
    case misskey    // Misskey, Sharkey, Iceshrimp, Firefish …
    case friendica  // Mastodon's API with other numbers behind its trends (CJ)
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

public struct Account: Decodable, Sendable, Hashable {
    public let id: String
    public let acct: String
    public let bot: Bool?
    public let indexable: Bool?
    public let note: String?
    /// The profile page ("https://journa.host/@anna").
    public let url: String?
    public let displayName: String?
    public let avatar: String?

    public init(id: String, acct: String, bot: Bool? = nil, indexable: Bool? = nil, note: String? = nil, url: String? = nil,
                displayName: String? = nil, avatar: String? = nil) {
        self.id = id; self.acct = acct; self.bot = bot; self.indexable = indexable; self.note = note; self.url = url
        self.displayName = displayName; self.avatar = avatar
    }

    enum CodingKeys: String, CodingKey {
        case id, acct, bot, indexable, note, url, displayName = "display_name", avatar = "avatar_static"
    }

    /// The display name without custom-emoji codes (":verified:"); the user name when there is none.
    public var name: String {
        let plain = (displayName ?? "")
            .replacingOccurrences(of: ":[A-Za-z0-9_]+:", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return plain.isEmpty ? String(acct.split(separator: "@").first ?? Substring(acct)) : plain
    }
}

/// A photo, video or sound attached to a post.
public struct MediaAttachment: Decodable, Sendable {
    /// Its ID on the server; nil for posts from elsewhere or saved with a word.
    public private(set) var id: String? = nil
    public let type: String          // image, gifv, video, audio, unknown
    public let description: String?  // alt text
    public let url: String?
    public let previewURL: String?
    /// The file and its still picture on the author's own server, when they come from another one.
    public private(set) var remoteURL: String? = nil
    public private(set) var remotePreviewURL: String? = nil
    /// Width ÷ height, when the server gives it.
    public let aspect: Double?
    /// Length of a video in seconds, when the server gives it.
    public let seconds: Double?

    public init(type: String, description: String? = nil, url: String? = nil, previewURL: String? = nil, aspect: Double? = nil, seconds: Double? = nil) {
        self.type = type; self.description = description; self.url = url; self.previewURL = previewURL; self.aspect = aspect; self.seconds = seconds
    }

    enum CodingKeys: String, CodingKey { case id, type, description, url, previewURL = "preview_url", remoteURL = "remote_url", remotePreviewURL = "preview_remote_url", meta }
    private struct Meta: Decodable {
        struct Size: Decodable { let aspect: Double? }
        let small: Size?
        let original: Size?
    }
    private struct Times: Decodable {
        struct Length: Decodable { let duration: Double? }
        let original: Length?
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try? c.decodeIfPresent(String.self, forKey: .id)
        type = try c.decode(String.self, forKey: .type)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        previewURL = try c.decodeIfPresent(String.self, forKey: .previewURL)
        remoteURL = try? c.decodeIfPresent(String.self, forKey: .remoteURL)
        remotePreviewURL = try? c.decodeIfPresent(String.self, forKey: .remotePreviewURL)
        // Optional extra: odd metadata must not lose the attachment.
        let meta = try? c.decodeIfPresent(Meta.self, forKey: .meta)
        aspect = (meta?.small?.aspect ?? meta?.original?.aspect).flatMap { $0 > 0 ? $0 : nil }
        seconds = (try? c.decodeIfPresent(Times.self, forKey: .meta))?.original?.duration.flatMap { $0 > 0 ? $0 : nil }
    }

    /// The image or video to show in a list (the server's small preview when there is one);
    /// nil for sounds, other files and addresses that aren't https.
    public var image: PostImage? {
        let original = Self.link(url)
        switch type {
        case "image":
            guard let s = previewURL ?? url, let link = Self.link(s) else { return nil }
            let source = Self.link(remoteURL)
            return PostImage(url: link, full: original ?? link, alt: description, aspect: aspect,
                             source: source, sourcePreview: Self.link(remotePreviewURL) ?? source)
        case "video", "gifv":
            guard let original else { return nil }
            return PostImage(url: Self.link(previewURL) ?? original, full: original, alt: description, aspect: aspect,
                             video: PostVideo(loops: type == "gifv", seconds: seconds),
                             source: Self.link(remoteURL), sourcePreview: Self.link(remotePreviewURL))
        default: return nil
        }
    }

    private static func link(_ s: String?) -> URL? { s.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil } }
}

/// What makes a `PostImage` a video; `full` is the video itself.
public struct PostVideo: Sendable, Hashable {
    /// A GIF, which servers turn into a short video without sound.
    public let loops: Bool
    public let seconds: Double?
}

/// An image or video shown with a post.
public struct PostImage: Sendable, Hashable {
    public let url: URL
    /// The image at its full size; `url` when the server gives only that.
    public let full: URL
    public let alt: String?
    public let aspect: Double?
    public var video: PostVideo?
    /// The same file on the author's own server, and the picture there to show in a list (for a photo without
    /// a preview the photo itself). For when the reader's server doesn't give its copy.
    public var source: URL?
    public var sourcePreview: URL?

    /// A video the server gives no still picture for.
    public var lacksPreview: Bool { video != nil && url == full }

    /// "1:05"; nil for photos, GIFs and unknown lengths.
    public var length: String? {
        guard let video, !video.loops, let seconds = video.seconds else { return nil }
        return Duration.seconds(seconds.rounded()).formatted(.time(pattern: seconds.rounded() >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    /// "3 photos", "1 video", "1 photo, 1 GIF"; empty without any.
    public static func count(_ images: [PostImage]) -> String {
        ["photo", "video", "GIF"].compactMap { noun in
            let n = images.count { $0.noun.lowercased() == noun.lowercased() }
            return n == 0 ? nil : "\(n) \(noun)\(n == 1 ? "" : "s")"
        }.joined(separator: ", ")
    }

    /// "Photo", "Video" or "GIF".
    public var noun: String { video.map { $0.loops ? "GIF" : "Video" } ?? "Photo" }

    /// The author's alt text; nil when missing or blank.
    public var altText: String? {
        let text = alt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    /// For VoiceOver: the author's alt text, or a plain note that there is none.
    public var spoken: String { altText.map { noun + ": " + $0 } ?? noun + ", no description" }
}

public struct Mention: Decodable, Sendable {
    public let id: String
    public let acct: String
    /// The profile's address, as in the post's text.
    public let url: String?
    public init(id: String, acct: String, url: String? = nil) { self.id = id; self.acct = acct; self.url = url }
}

/// What a quote post quotes (Mastodon 4.5+): the author, and the post's text and ID when given.
public struct QuoteInfo: Decodable, Sendable {
    public let quotedAcct: String?
    public let quotedID: String?
    /// Plain text; the content warning instead when the quoted post has one.
    public let quotedText: String?
    /// `quotedText` with tappable hashtags and links; nil behind a content warning.
    public let quotedRichText: AttributedString?
    public init(quotedAcct: String?, quotedID: String? = nil, quotedText: String? = nil) {
        self.quotedAcct = quotedAcct; self.quotedID = quotedID; self.quotedText = quotedText
        quotedRichText = nil
    }

    enum Keys: String, CodingKey { case quotedStatus = "quoted_status", account, acct, id, content, spoiler = "spoiler_text" }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let status = try? c.nestedContainer(keyedBy: Keys.self, forKey: .quotedStatus)
        let account = try? status?.nestedContainer(keyedBy: Keys.self, forKey: .account)
        quotedAcct = try? account?.decodeIfPresent(String.self, forKey: .acct)
        quotedID = try? status?.decodeIfPresent(String.self, forKey: .id)
        let warning = (try? status?.decodeIfPresent(String.self, forKey: .spoiler)) ?? ""
        let content = try? status?.decodeIfPresent(String.self, forKey: .content)
        quotedText = warning.isEmpty ? content.map(PostText.plain) : warning
        quotedRichText = warning.isEmpty ? content.map(PostText.rich) : nil
    }
}

public struct StatusTag: Decodable, Sendable {
    public let name: String
}

/// The preview card of a link in a post.
public struct LinkCard: Decodable, Sendable {
    public let url: String
    public let title: String
    public let providerName: String?
    enum CodingKeys: String, CodingKey { case url, title, providerName = "provider_name" }
}

/// One of the reader's own server filters that a post matches (only when logged in).
public struct FilterMatch: Decodable, Sendable {
    public let title: String
    /// "warn", "hide" or "blur".
    public let action: String
    /// Where the filter applies: "home", "public", "thread" …
    public let contexts: [String]

    enum Keys: String, CodingKey { case filter, title, action = "filter_action", contexts = "context" }
    public init(from decoder: Decoder) throws {
        let filter = try decoder.container(keyedBy: Keys.self).nestedContainer(keyedBy: Keys.self, forKey: .filter)
        title = try filter.decode(String.self, forKey: .title)
        action = try filter.decodeIfPresent(String.self, forKey: .action) ?? "warn"
        contexts = try filter.decodeIfPresent([String].self, forKey: .contexts) ?? []
    }
}

/// The app a post was written with, when its author shares that.
public struct PostApplication: Decodable, Sendable { public let name: String }

public struct Status: Decodable, Sendable {
    public let id: String
    public let createdAt: Date
    public let language: String?
    public let content: String
    public let url: String?
    public let sensitive: Bool
    public let spoilerText: String
    /// A Friendica post's title.
    public let title: String?
    public let account: Account
    public let tags: [StatusTag]
    public let media: [MediaAttachment]
    /// Set on replies: the account replied to.
    public let inReplyToAccountID: String?
    public let mentions: [Mention]
    /// Set on quote posts.
    public let quote: QuoteInfo?
    /// Set on replies: the post replied to.
    public let inReplyToID: String?
    public let replies: Int
    public let boosts: Int
    public let favorites: Int
    public let editedAt: Date?
    public let visibility: String?
    public let application: PostApplication?
    public let card: LinkCard?
    public let poll: Poll?
    public let filtered: [FilterMatch]
    /// Whether the logged-in reader boosted or favorited it; nil without a login.
    public let boostedByMe: Bool?
    public let favoritedByMe: Bool?
    /// The boosted post, when this is a boost (an array, as a struct can't hold itself).
    private let boosted: [Status]

    /// The post to show: the boosted one for a boost, else this one.
    public var shown: Status { boosted.first ?? self }
    public var isBoost: Bool { !boosted.isEmpty }

    /// Left out by one of the reader's "hide" filters.
    public func isHidden(in context: String) -> Bool {
        shown.filtered.contains { $0.action == "hide" && $0.contexts.contains(context) }
    }
    /// The filters that fold this post behind their name.
    public func warnings(in context: String) -> [String] {
        shown.filtered.filter { $0.action == "warn" && $0.contexts.contains(context) }.map(\.title)
    }
    /// The reader's filters that only cover this post's pictures and videos.
    public func blurs(in context: String) -> [String] {
        shown.filtered.filter { $0.action == "blur" && $0.contexts.contains(context) }.map(\.title)
    }

    public init(id: String, createdAt: Date, language: String?, content: String, url: String? = nil,
                sensitive: Bool = false, spoilerText: String = "", account: Account, tags: [StatusTag] = [],
                media: [MediaAttachment] = [], inReplyToAccountID: String? = nil, mentions: [Mention] = [],
                quote: QuoteInfo? = nil, inReplyToID: String? = nil, replies: Int = 0) {
        self.id = id; self.createdAt = createdAt; self.language = language; self.content = content; self.url = url
        self.sensitive = sensitive; self.spoilerText = spoilerText; self.account = account; self.tags = tags
        self.media = media; self.inReplyToAccountID = inReplyToAccountID; self.mentions = mentions; self.quote = quote
        self.inReplyToID = inReplyToID; self.replies = replies; title = nil
        boosts = 0; favorites = 0; editedAt = nil; visibility = nil; application = nil; card = nil; poll = nil
        filtered = []; boosted = []; boostedByMe = nil; favoritedByMe = nil
    }

    enum CodingKeys: String, CodingKey {
        case inReplyToID = "in_reply_to_id", replies = "replies_count", boosts = "reblogs_count", favorites = "favourites_count"
        case editedAt = "edited_at", visibility, application, card, poll, filtered, boosted = "reblog", boostedByMe = "reblogged", favoritedByMe = "favourited"
        case id, createdAt = "created_at", language, content, url, sensitive, spoilerText = "spoiler_text", account, tags
        case media = "media_attachments", inReplyToAccountID = "in_reply_to_account_id", mentions, quote
    }

    private enum FriendicaKeys: String, CodingKey { case friendica, title }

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
        // Friendica sends a post's title where Mastodon has the content warning, and says so in a part of its own.
        let warning = try c.decodeIfPresent(String.self, forKey: .spoilerText) ?? ""
        let friendica = try? decoder.container(keyedBy: FriendicaKeys.self).nestedContainer(keyedBy: FriendicaKeys.self, forKey: .friendica)
        let titled = !sensitive && !warning.isEmpty && (try? friendica?.decode(String.self, forKey: .title)) == warning
        title = titled ? warning : nil
        spoilerText = titled ? "" : warning
        account = try c.decode(Account.self, forKey: .account)
        tags = try c.decodeIfPresent([StatusTag].self, forKey: .tags) ?? []
        media = (try? c.decodeIfPresent([MediaAttachment].self, forKey: .media)) ?? []
        inReplyToAccountID = try? c.decodeIfPresent(String.self, forKey: .inReplyToAccountID)
        mentions = (try? c.decodeIfPresent([Mention].self, forKey: .mentions)) ?? []
        quote = try? c.decodeIfPresent(QuoteInfo.self, forKey: .quote)
        inReplyToID = try? c.decodeIfPresent(String.self, forKey: .inReplyToID)
        replies = (try? c.decodeIfPresent(Int.self, forKey: .replies)) ?? 0
        boosts = (try? c.decodeIfPresent(Int.self, forKey: .boosts)) ?? 0
        favorites = (try? c.decodeIfPresent(Int.self, forKey: .favorites)) ?? 0
        editedAt = try? c.decodeIfPresent(Date.self, forKey: .editedAt)
        visibility = try? c.decodeIfPresent(String.self, forKey: .visibility)
        application = try? c.decodeIfPresent(PostApplication.self, forKey: .application)
        card = try? c.decodeIfPresent(LinkCard.self, forKey: .card)
        poll = try? c.decodeIfPresent(Poll.self, forKey: .poll)
        filtered = (try? c.decodeIfPresent([FilterMatch].self, forKey: .filtered)) ?? []
        boostedByMe = try? c.decodeIfPresent(Bool.self, forKey: .boostedByMe)
        favoritedByMe = try? c.decodeIfPresent(Bool.self, forKey: .favoritedByMe)
        boosted = (try? c.decodeIfPresent(Status.self, forKey: .boosted)).map { [$0] } ?? []
    }

    /// "2 photos", "1 video", "1 photo, 1 video"; nil without attachments.
    public var mediaNote: String? { Self.note(media) }

    /// The images and videos to show with the post.
    public var images: [PostImage] { media.compactMap(\.image) }
    /// `mediaNote` for what `images` leaves out (sounds, other files).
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
    public var previewText: String { PostText.plain(content) }

    /// The post's text with its links, hashtags and mentions tappable. Hashtags get the app's own
    /// links; `hashtag(in:)` reads them.
    public var richText: AttributedString { PostText.rich(content) }

    /// The hashtag of a `richText` link, without "#"; nil for other links.
    public static func hashtag(in link: URL) -> String? {
        guard link.scheme == "trendcloud", link.host() == "tag" else { return nil }
        let name = link.lastPathComponent
        return name.isEmpty || name == "/" ? nil : name
    }

    /// The profile address behind a `richText` link to someone ("@anna"); nil for other links.
    public static func mention(in link: URL) -> String? {
        guard link.scheme == "trendcloud", link.host() == "person" else { return nil }
        return URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "url" }?.value
    }
}

/// Mastodon's post HTML as text.
enum PostText {
    static func plain(_ html: String) -> String { text(html).trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Text with links; only https and http links are kept.
    static func rich(_ html: String) -> AttributedString {
        var out = AttributedString()
        var rest = Substring(html)
        while let match = rest.firstMatch(of: /(?is)<a\s[^>]*?href="([^"]*)"[^>]*>(.*?)<\/a>/) {
            let opening = match.0.prefix { $0 != ">" }
            out += tagged(text(String(rest[..<match.range.lowerBound])))
            var link = AttributedString(text(String(match.2)))
            if let tag = hashtag(String(link.characters)) {
                link.link = tag
            } else if let url = URL(string: unescape(String(match.1))), ["https", "http"].contains(url.scheme?.lowercased()) {
                let mentions = link.characters.first == "@" && opening.contains(/class="[^"]*\bmention\b/)
                link.link = mentions ? person(url) : url
            }
            out += link
            rest = rest[match.range.upperBound...]
        }
        out += tagged(text(String(rest)))
        while let c = out.characters.last, c.isWhitespace { out.characters.removeLast() }
        while let c = out.characters.first, c.isWhitespace { out.characters.removeFirst() }
        return out
    }

    /// Hashtags a server left as plain text (Misskey posts) become links too; "#1" and "/#top" don't.
    private static func tagged(_ plain: String) -> AttributedString {
        let whole = plain as NSString
        guard plain.contains("#"), let pattern = try? NSRegularExpression(pattern: #"(?<![\w/&#])#(?=\w*[^\W\d_])\w+"#) else {
            return AttributedString(plain)
        }
        var out = AttributedString(), end = 0
        for match in pattern.matches(in: plain, range: NSRange(location: 0, length: whole.length)) {
            out += AttributedString(whole.substring(with: NSRange(location: end, length: match.range.location - end)))
            let name = whole.substring(with: match.range)
            var link = AttributedString(name)
            link.link = hashtag(name)
            out += link
            end = match.range.upperBound
        }
        return out + AttributedString(whole.substring(from: end))
    }

    /// Hashtags open inside the app: "#SilentSunday" → trendcloud://tag/SilentSunday.
    static func hashtag(_ text: String) -> URL? {
        guard let name = text.wholeMatch(of: /[#＃](\w+)/)?.1 else { return nil }
        return URL(string: "trendcloud://tag")?.appending(path: String(name))
    }

    /// People open inside the app too: "@anna" → trendcloud://person?url=https://….
    static func person(_ profile: URL) -> URL? {
        URL(string: "trendcloud://person")?.appending(queryItems: [URLQueryItem(name: "url", value: profile.absoluteString)])
    }

    private static func text(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "</p>\\s*<p[^>]*>", with: "\n\n", options: [.regularExpression, .caseInsensitive])
        // Mastodon hides the middle of long links in <span class="invisible">.
        s = s.replacingOccurrences(of: "<span class=\"invisible\">[^<]*</span>", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return unescape(s)
    }

    /// "&amp;" last, so "&amp;lt;" stays "&lt;".
    private static func unescape(_ html: String) -> String {
        var s = html
        for (k, v) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: k, with: v)
        }
        return s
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
