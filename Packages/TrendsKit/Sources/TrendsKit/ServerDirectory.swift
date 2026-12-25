import Foundation

/// A server in joinmastodon.org's public list (CF), or in Trend Cloud's own list of others (CK).
public struct DirectoryServer: Codable, Sendable, Hashable, Identifiable {
    public let host: String
    /// Its name, when that says more than its address (only in Trend Cloud's list).
    public let title: String?
    public let about: String
    /// Language codes, the main one first.
    public let languages: [String]
    /// "general", "regional", "tech" …; the main one first.
    public let topics: [String]
    /// "europe", "north_america" …; empty when unknown.
    public let region: String
    public let accounts: Int
    /// People active in a month. joinmastodon.org calls it "last week", but it's the servers' number for
    /// the month (the same as FediDB's for nearly all of them, 2026-12-25).
    public let monthlyActive: Int
    /// Someone approves each new account.
    public let approval: Bool
    /// Takes no new accounts (or only by invitation).
    public let closed: Bool
    public let picture: String?
    /// In joinmastodon.org's list: the operators promised to moderate, back up and give notice before closing.
    public var listed = true
    /// Only in Trend Cloud's list: mastodon.social's decision about it.
    public var blockedBy: [String: ServerBlocks.Block]?
    public var id: String { host }

    enum CodingKeys: String, CodingKey {
        case host = "domain", about = "description", languages, topics = "categories", region
        case accounts = "total_users", monthlyActive = "last_week_users", approval = "approval_required", picture = "proxied_thumbnail", title, closed, listed, blockedBy = "blocked_by"
    }

    private enum Correction: String, CodingKey { case languages = "language_override" }

    public init(host: String, about: String = "", languages: [String] = ["en"], topics: [String] = ["general"], region: String = "",
                accounts: Int = 0, monthlyActive: Int = 0, approval: Bool = false, picture: String? = nil,
                title: String? = nil, closed: Bool = false, listed: Bool = true) {
        self.host = host; self.about = about; self.languages = languages; self.topics = topics; self.region = region
        self.accounts = accounts; self.monthlyActive = monthlyActive; self.approval = approval; self.picture = picture
        self.title = title; self.closed = closed; self.listed = listed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decode(String.self, forKey: .host).lowercased()
        about = ((try? c.decode(String.self, forKey: .about)) ?? "").replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // joinmastodon.org's own correction, where a server names the wrong language (mastodon.nl says English).
        let corrected = try? decoder.container(keyedBy: Correction.self).decode([String].self, forKey: .languages)
        languages = corrected ?? (try? c.decode([String].self, forKey: .languages)) ?? []
        topics = (try? c.decode([String].self, forKey: .topics)) ?? []
        region = (try? c.decode(String.self, forKey: .region)) ?? ""
        accounts = (try? c.decode(Int.self, forKey: .accounts)) ?? 0
        monthlyActive = (try? c.decode(Int.self, forKey: .monthlyActive)) ?? 0
        approval = (try? c.decode(Bool.self, forKey: .approval)) ?? false
        picture = try? c.decode(String.self, forKey: .picture)
        title = try? c.decode(String.self, forKey: .title)
        closed = (try? c.decode(Bool.self, forKey: .closed)) ?? false
        listed = (try? c.decode(Bool.self, forKey: .listed)) ?? true
        blockedBy = try? c.decode([String: ServerBlocks.Block].self, forKey: .blockedBy)
    }

    public var size: Size { monthlyActive >= 1000 ? .large : monthlyActive >= 100 ? .medium : .small }

    /// By people active in a month.
    public enum Size: String, Sendable, CaseIterable, Identifiable {
        case large, medium, small
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .large: "Large (1,000 or more active)"
            case .medium: "Medium (100 to 999)"
            case .small: "Small (under 100)"
            }
        }
    }

    public static func topicName(_ topic: String) -> String {
        ["tech": "Technology", "games": "Gaming", "lgbt": "LGBTQ+", "hobby": "Hobbies", "academia": "Academia", "bipoc": "BIPOC"][topic]
            ?? spaced(topic)
    }
    public static func regionName(_ region: String) -> String { spaced(region) }
    private static func spaced(_ code: String) -> String { code.replacingOccurrences(of: "_", with: " ").capitalized }
}

/// The list as saved on the device: read again after a week at the earliest (CF).
public struct ServerDirectory: Codable, Sendable {
    public var date: Date
    public var servers: [DirectoryServer]
    /// Whether the servers that aren't on joinmastodon.org were read too; nil in lists saved before CK.
    public var complete: Bool?
    public init(date: Date, servers: [DirectoryServer], complete: Bool? = true) { self.date = date; self.servers = servers; self.complete = complete }

    static let source = "api.joinmastodon.org"
    static let week: TimeInterval = 7 * 24 * 3600
    /// After a week; after a day when a part is missing; at once when saved by an earlier version.
    public func isDue(at now: Date = .now) -> Bool {
        guard let complete, !servers.isEmpty else { return true }
        return now.timeIntervalSince(date) >= (complete ? Self.week : 24 * 3600)
    }

    /// Trend Cloud's own list (CK): Mastodon servers that aren't on joinmastodon.org, with the short
    /// description each publishes. Made with Tools/server_list.py about once a month.
    static let ownHost = "raw.githubusercontent.com"
    static let ownPath = "/calvingluck/TrendCloud/main/Directory/servers.json"

    /// Reads an entry, or nothing when it can't be read.
    private struct Entry: Decodable {
        let server: DirectoryServer?
        init(from decoder: Decoder) throws { server = try? DirectoryServer(from: decoder) }
    }
    struct OwnList: Decodable {
        let servers: [DirectoryServer]
        private enum Keys: String, CodingKey { case servers }
        init(from decoder: Decoder) throws {
            servers = try decoder.container(keyedBy: Keys.self).decode([Entry].self, forKey: .servers).compactMap(\.server)
                .map { var s = $0; s.listed = false; return s }
        }
    }

    /// joinmastodon.org's servers, then the others that aren't among them.
    static func merged(_ listed: [DirectoryServer], _ others: [DirectoryServer]) -> [DirectoryServer] {
        let known = Set(listed.map(\.host))
        return listed + others.filter { !known.contains($0.host) }
    }

    /// Two requests, about 210 and 100 KB. An entry that can't be read is left out. Without the second
    /// list, the other servers are kept from `previous`.
    public static func fetch(previous: ServerDirectory? = nil) async throws -> ServerDirectory {
        async let own: OwnList? = try? MastodonClient(host: ownHost, timeout: 20).get(ownPath, [:])
        let list: [Entry] = try await MastodonClient(host: source, timeout: 20).get("/servers", [:])
        let others = await own
        return ServerDirectory(date: .now, servers: merged(list.compactMap(\.server), others?.servers ?? previous?.servers.filter { !$0.listed } ?? []),
                               complete: others != nil)
    }

    /// What Browse Servers shows (CH): the reader's languages first, the largest servers on top.
    public struct Filter: Sendable, Equatable {
        /// Any of these languages; empty = all.
        public var languages: Set<String> = []
        public var topic: String?
        public var size: DirectoryServer.Size?
        public var region: String?
        /// True: anyone can join right away. False: someone approves new accounts. Neither: servers that take none.
        public var openSignUp: Bool?
        public var search = ""
        public init(languages: Set<String> = [], topic: String? = nil, size: DirectoryServer.Size? = nil, region: String? = nil,
                    openSignUp: Bool? = nil, search: String = "") {
            self.languages = languages; self.topic = topic; self.size = size; self.region = region
            self.openSignUp = openSignUp; self.search = search
        }

        public func keeps(_ s: DirectoryServer) -> Bool {
            (languages.isEmpty || !languages.isDisjoint(with: s.languages))
                && (topic == nil || s.topics.contains(topic!))
                && (size == nil || s.size == size)
                && (region == nil || s.region == region)
                && (openSignUp == nil || !s.closed && s.approval != openSignUp)
                && finds(s)
        }

        /// Every word of the search begins a word of the server's address, name, description or topics, in any
        /// order: "ham" finds "hams.social" and "(Ham)", not "Birmingham". Four letters or more are also found
        /// inside the address ("photo" in "myphotos.example"), and text without spaces between words anywhere.
        func finds(_ s: DirectoryServer) -> Bool {
            let wanted = Self.words(search)
            guard !wanted.isEmpty else { return true }
            let text = ([s.host, s.title ?? "", s.about] + s.topics.map(DirectoryServer.topicName)).joined(separator: " ")
            let words = Self.words(text), host = Self.plain(s.host)
            return wanted.allSatisfy { w in
                words.contains { $0.hasPrefix(w) } || (w.count >= 4 && host.contains(w))
                    || (w.unicodeScalars.contains { $0.value >= 0x0E00 } && Self.plain(text).contains(w))
            }
        }
        private static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
        private static func words(_ text: String) -> [String] { plain(text).split { !$0.isLetter && !$0.isNumber }.map(String.init) }

        /// The search alone, to say how many servers the other filters hide.
        public var searchOnly: Filter { Filter(search: search) }
    }

    public func matching(_ filter: Filter) -> [DirectoryServer] {
        servers.filter(filter.keeps).sorted { ($1.monthlyActive, $0.host) < ($0.monthlyActive, $1.host) }
    }

    /// Everything the list has, for the filter menus; topics by how many servers have them.
    public var languages: Set<String> { Set(servers.flatMap(\.languages)) }
    public var topics: [String] {
        let count = servers.flatMap(\.topics).reduce(into: [:]) { $0[$1, default: 0] += 1 }
        return count.keys.sorted { (count[$1]!, $0) < (count[$0]!, $1) }
    }
    public var regions: [String] { Set(servers.map(\.region)).subtracting([""]).sorted() }

    /// "Suggested for trend ranking" (CI): hand-picked for hashtags and headlines that differ from each
    /// other. Checked 2026-12-25; every one shared 10 or more of both.
    public static let suggested: [(host: String, reason: String)] = [
        ("mastodon.social", "The largest server"),
        ("infosec.exchange", "Security and technology"),
        ("mastodon.world", "Large, on every topic"),
        ("social.vivaldi.net", "Run by the makers of the Vivaldi browser"),
        ("troet.cafe", "Large, in German"),
        ("hessen.social", "Regional, in German"),
        ("piaille.fr", "Large, in French"),
        ("masto.es", "Large, in Spanish"),
        ("mastodon.uno", "Large, in Italian"),
        ("mastodon.nl", "Large, in Dutch"),
    ]

    /// The suggestions still in the list, in the given languages (empty = all).
    public func suggestions(languages: Set<String>) -> [(server: DirectoryServer, reason: String)] {
        let filter = Filter(languages: languages)
        return Self.suggested.compactMap { pick in
            servers.first { $0.host == pick.host && filter.keeps($0) }.map { ($0, pick.reason) }
        }
    }
}

/// What a server's trends look like right now, for its page in Browse Servers (CG): two small requests.
public struct ServerTrends: Sendable {
    public enum Answer: Sendable, Equatable { case shared, none, login, unreachable }
    public var answer: Answer
    public var tags: [TrendTag] = []
    public var links: [TrendLink] = []

    public init(answer: Answer, tags: [TrendTag] = [], links: [TrendLink] = []) { self.answer = answer; self.tags = tags; self.links = links }

    public static func read(_ host: String) async -> ServerTrends {
        let client = MastodonClient(host: host, timeout: 15)
        do {
            let tags = try await client.trendTags(limit: 10)
            // Without hashtags it can't be added, the same rule as in Add a server.
            guard !tags.isEmpty else { return ServerTrends(answer: .none) }
            return ServerTrends(answer: .shared, tags: tags, links: (try? await client.trendLinks(limit: 5)) ?? [])
        } catch ClientError.http(let code) where [401, 403, 422].contains(code) {
            return ServerTrends(answer: .login)
        } catch ClientError.http(404) {
            return ServerTrends(answer: .none)
        } catch {
            return ServerTrends(answer: .unreachable)
        }
    }

    /// Accounts over the last two days, as Mastodon's own pages count them.
    public static func recentAccounts(_ history: [TrendDay]) -> Int { history.prefix(2).reduce(0) { $0 + $1.accounts } }
}
