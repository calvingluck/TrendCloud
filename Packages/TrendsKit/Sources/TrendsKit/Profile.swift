import Foundation

/// Someone on the fediverse, as one server knows them.
public struct Person: Hashable, Sendable {
    /// The server they were seen on.
    public var server: String
    /// Their ID there; nil when only their name or address is known.
    public var id: String?
    /// "@dana@far.example"
    public var handle: String
    /// Their profile's web address.
    public var url: String?
    /// The logged-in account they were seen with ("calvin@gluck.cc"), if any.
    public var account: String?

    public init(server: String, id: String? = nil, handle: String, url: String? = nil, account: String? = nil) {
        self.server = server; self.id = id; self.handle = handle; self.url = url; self.account = account
    }

    /// From a profile's address ("https://far.example/@dana", "…/users/dana"); nil without a name in it.
    public init?(link: String, server: String, account: String? = nil) {
        guard let url = URL(string: link), url.scheme == "https", let host = url.host() else { return nil }
        let name = url.lastPathComponent.trimmingPrefix("@")
        guard !name.isEmpty, name != "/" else { return nil }
        self.init(server: server, handle: "@" + (name.contains("@") ? String(name) : "\(name)@\(host)"), url: link, account: account)
    }

    /// Whether `server` is their own.
    public var isLocal: Bool { handle.hasSuffix("@" + server) }

    /// How a server is asked for them: "dana" on their own server, else "dana@far.example".
    func name(on host: String) -> String {
        let full = handle.trimmingPrefix("@")
        return handle.hasSuffix("@" + host) ? String(full.dropLast(host.count + 1)) : String(full)
    }

    /// Their own server, read directly, when `server` doesn't know them.
    public var atHome: Person? {
        // The web address first: some servers' names use another domain ("@dana@example.org" on social.example.org).
        let link = url.flatMap { Person(link: $0, server: "") }
        guard let there = link ?? self as Person?, let host = there.handle.split(separator: "@").last.map(String.init),
              host != server else { return nil }
        return Person(server: host, handle: there.handle, url: url)
    }
}

extension ListedPost {
    /// The post's author.
    public var person: Person { person(status.account) }
    public func person(_ a: Account) -> Person {
        Person(server: server, id: a.id, handle: full(a.acct), url: a.url, account: account)
    }

    /// Whom a link in the post mentions; nil for other links.
    public func person(in link: URL) -> Person? {
        guard let address = Status.mention(in: link) else { return nil }
        let known = status.shown.mentions.first { $0.url == address }
        return known.map { Person(server: server, id: $0.id, handle: full($0.acct), url: address, account: account) }
            ?? Person(link: address, server: server, account: account)
    }
}

/// A profile page's contents (BM).
public struct Profile: Decodable, Sendable {
    /// One of the links or facts in a profile's table.
    public struct Field: Decodable, Sendable {
        public let name: String
        public let value: AttributedString
        /// The linked page links back, so it's really theirs.
        public let verified: Bool

        enum CodingKeys: String, CodingKey { case name, value, verified = "verified_at" }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = PostText.plain(try c.decode(String.self, forKey: .name))
            value = PostText.rich(try c.decode(String.self, forKey: .value))
            verified = (try? c.decodeIfPresent(String.self, forKey: .verified)) != nil
        }
    }

    public let account: Account
    public let bio: AttributedString
    public let fields: [Field]
    public let posts: Int
    public let following: Int
    public let followers: Int
    /// They accept each follower themselves.
    public let locked: Bool
    /// The author's description of the picture.
    public let avatarAlt: String?
    /// They keep their followers and whom they follow to themselves; nil when the server doesn't say.
    public let hidesPeople: Bool?
    /// Where they moved to.
    public let moved: Account?

    enum CodingKeys: String, CodingKey {
        case fields, posts = "statuses_count", following = "following_count", followers = "followers_count", locked, moved
        case avatarAlt = "avatar_description", hidesPeople = "hide_collections"
    }
    public init(from decoder: Decoder) throws {
        account = try Account(from: decoder)
        bio = PostText.rich(account.note ?? "")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fields = (try? c.decodeIfPresent([Field].self, forKey: .fields)) ?? []
        posts = (try? c.decodeIfPresent(Int.self, forKey: .posts)) ?? 0
        following = (try? c.decodeIfPresent(Int.self, forKey: .following)) ?? 0
        followers = (try? c.decodeIfPresent(Int.self, forKey: .followers)) ?? 0
        locked = (try? c.decodeIfPresent(Bool.self, forKey: .locked)) ?? false
        avatarAlt = (try? c.decodeIfPresent(String.self, forKey: .avatarAlt)).flatMap { $0.isEmpty ? nil : $0 }
        hidesPeople = try? c.decodeIfPresent(Bool.self, forKey: .hidesPeople)
        moved = try? c.decodeIfPresent(Account.self, forKey: .moved)
    }

    /// The person as `seen.server` knows them.
    public func person(on seen: Person) -> Person { account.person(seenBy: seen) }
}

extension Account {
    /// This account, read where and as `reader` was.
    public func person(seenBy reader: Person) -> Person {
        Person(server: reader.server, id: id, handle: "@" + (acct.contains("@") ? acct : acct + "@" + reader.server), url: url, account: reader.account)
    }
}

extension MastodonClient {
    /// A profile by ID when this server gave one, else by name. Only people this server already knows.
    public func profile(_ person: Person) async throws -> Profile {
        if let id = person.id, person.server == host { return try await get("/api/v1/accounts/\(id)", [:]) }
        return try await get("/api/v1/accounts/lookup", ["acct": person.name(on: host)])
    }

    /// Someone this server may not know yet: it asks theirs. Needs a login.
    public func find(_ person: Person) async throws -> Profile? {
        struct Results: Decodable { let accounts: [Profile] }
        let found: Results = try await get("/api/v2/search", [
            "q": person.url ?? person.handle, "resolve": "true", "type": "accounts", "limit": "1"])
        return found.accounts.first
    }

    /// One page of someone's posts and boosts, newest first, without replies to others.
    public func posts(by id: String, maxID: String? = nil, limit: Int = 20) async throws -> [Status] {
        var query = ["exclude_replies": "true", "limit": "\(limit)"]
        if let maxID { query["max_id"] = maxID }
        return try await get("/api/v1/accounts/\(id)/statuses", query)
    }

    public func pinnedPosts(by id: String) async throws -> [Status] {
        try await get("/api/v1/accounts/\(id)/statuses", ["pinned": "true"])
    }
}
