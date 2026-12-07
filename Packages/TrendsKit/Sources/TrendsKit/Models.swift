import Foundation

/// Where an item came from. Only Mastodon exists so far; Bluesky, Threads and RSS come later.
public enum SourceKind: String, Codable, Sendable {
    case mastodon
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
    public let history: [TrendDay]

    public init(url: String, title: String, providerName: String? = nil, history: [TrendDay]) {
        self.url = url; self.title = title; self.providerName = providerName; self.history = history
    }

    enum CodingKeys: String, CodingKey { case url, title, providerName = "provider_name", history }
}

public struct Account: Decodable, Sendable {
    public let id: String
    public let acct: String
    public let bot: Bool?
    public let indexable: Bool?
    public let note: String?

    public init(id: String, acct: String, bot: Bool? = nil, indexable: Bool? = nil, note: String? = nil) {
        self.id = id; self.acct = acct; self.bot = bot; self.indexable = indexable; self.note = note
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

    public init(id: String, createdAt: Date, language: String?, content: String, url: String? = nil,
                sensitive: Bool = false, spoilerText: String = "", account: Account, tags: [StatusTag] = []) {
        self.id = id; self.createdAt = createdAt; self.language = language; self.content = content; self.url = url
        self.sensitive = sensitive; self.spoilerText = spoilerText; self.account = account; self.tags = tags
    }

    enum CodingKeys: String, CodingKey {
        case id, createdAt = "created_at", language, content, url, sensitive, spoilerText = "spoiler_text", account, tags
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
