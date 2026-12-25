import Foundation

/// A server in joinmastodon.org's public list (decision CF; other platforms come later from FediDB).
public struct DirectoryServer: Codable, Sendable, Hashable, Identifiable {
    public let host: String
    public let about: String
    /// Language codes, the main one first.
    public let languages: [String]
    /// "general", "regional", "tech" …; the main one first.
    public let topics: [String]
    /// "europe", "north_america" …; empty when unknown.
    public let region: String
    public let accounts: Int
    public let weeklyActive: Int
    /// Someone approves each new account.
    public let approval: Bool
    public let picture: String?
    public var id: String { host }

    enum CodingKeys: String, CodingKey {
        case host = "domain", about = "description", languages, topics = "categories", region
        case accounts = "total_users", weeklyActive = "last_week_users", approval = "approval_required", picture = "proxied_thumbnail"
    }

    private enum Correction: String, CodingKey { case languages = "language_override" }

    public init(host: String, about: String = "", languages: [String] = ["en"], topics: [String] = ["general"], region: String = "",
                accounts: Int = 0, weeklyActive: Int = 0, approval: Bool = false, picture: String? = nil) {
        self.host = host; self.about = about; self.languages = languages; self.topics = topics; self.region = region
        self.accounts = accounts; self.weeklyActive = weeklyActive; self.approval = approval; self.picture = picture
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
        weeklyActive = (try? c.decode(Int.self, forKey: .weeklyActive)) ?? 0
        approval = (try? c.decode(Bool.self, forKey: .approval)) ?? false
        picture = try? c.decode(String.self, forKey: .picture)
    }

    public var size: Size { weeklyActive >= 1000 ? .large : weeklyActive >= 100 ? .medium : .small }

    /// By people active in a week.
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
    public init(date: Date, servers: [DirectoryServer]) { self.date = date; self.servers = servers }

    static let source = "api.joinmastodon.org"
    static let week: TimeInterval = 7 * 24 * 3600
    public func isDue(at now: Date = .now) -> Bool { now.timeIntervalSince(date) >= Self.week || servers.isEmpty }

    /// One request, about 210 KB. An entry that can't be read is left out.
    public static func fetch() async throws -> ServerDirectory {
        struct Entry: Decodable {
            let server: DirectoryServer?
            init(from decoder: Decoder) throws { server = try? DirectoryServer(from: decoder) }
        }
        let list: [Entry] = try await MastodonClient(host: source, timeout: 20).get("/servers", [:])
        return ServerDirectory(date: .now, servers: list.compactMap(\.server))
    }

    /// What Browse Servers shows (CH): the reader's languages first, the largest servers on top.
    public struct Filter: Sendable, Equatable {
        /// Any of these languages; empty = all.
        public var languages: Set<String> = []
        public var topic: String?
        public var size: DirectoryServer.Size?
        public var region: String?
        /// True: anyone can join right away. False: someone approves new accounts.
        public var openSignUp: Bool?
        public var search = ""
        public init(languages: Set<String> = [], topic: String? = nil, size: DirectoryServer.Size? = nil, region: String? = nil,
                    openSignUp: Bool? = nil, search: String = "") {
            self.languages = languages; self.topic = topic; self.size = size; self.region = region
            self.openSignUp = openSignUp; self.search = search
        }

        public func keeps(_ s: DirectoryServer) -> Bool {
            let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
            return (languages.isEmpty || !languages.isDisjoint(with: s.languages))
                && (topic == nil || s.topics.contains(topic!))
                && (size == nil || s.size == size)
                && (region == nil || s.region == region)
                && (openSignUp == nil || s.approval != openSignUp)
                && (text.isEmpty || s.host.localizedStandardContains(text) || s.about.localizedStandardContains(text))
        }
    }

    public func matching(_ filter: Filter) -> [DirectoryServer] {
        servers.filter(filter.keeps).sorted { ($1.weeklyActive, $0.host) < ($0.weeklyActive, $1.host) }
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
