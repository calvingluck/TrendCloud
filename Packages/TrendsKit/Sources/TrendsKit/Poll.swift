import Foundation

/// A poll in a post, as the account that read it sees it.
public struct Poll: Decodable, Sendable, Equatable {
    public struct Option: Decodable, Sendable, Equatable {
        public let title: String
        /// nil when the server hides results until the poll ends.
        public let votes: Int?
        enum CodingKeys: String, CodingKey { case title, votes = "votes_count" }
    }
    public let id: String?
    public let options: [Option]
    public let votes: Int
    /// People who voted; with several choices each, fewer than the votes. Not every server tells.
    public let voters: Int?
    public let expiresAt: Date?
    public let multiple: Bool
    /// Whether the reader's account has voted (also true for its own polls); nil without a login.
    public let voted: Bool?
    /// The choices the reader's account picked.
    public let ownVotes: [Int]
    private let expired: Bool

    enum CodingKeys: String, CodingKey {
        case id, options, votes = "votes_count", voters = "voters_count", expiresAt = "expires_at", multiple, voted, ownVotes = "own_votes", expired
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try? c.decodeIfPresent(String.self, forKey: .id)
        options = try c.decode([Option].self, forKey: .options)
        votes = try c.decodeIfPresent(Int.self, forKey: .votes) ?? 0
        voters = try? c.decodeIfPresent(Int.self, forKey: .voters)
        expiresAt = try? c.decodeIfPresent(Date.self, forKey: .expiresAt)
        multiple = try c.decodeIfPresent(Bool.self, forKey: .multiple) ?? false
        voted = try? c.decodeIfPresent(Bool.self, forKey: .voted)
        ownVotes = (try? c.decodeIfPresent([Int].self, forKey: .ownVotes)) ?? []
        expired = try c.decodeIfPresent(Bool.self, forKey: .expired) ?? false
    }

    /// Also when it ran out after it was read.
    public func ended(at now: Date = .now) -> Bool { expired || expiresAt.map { $0 <= now } ?? false }
    /// The author keeps the results hidden until the end.
    public var hidesResults: Bool { options.contains { $0.votes == nil } }

    /// The part of the voters who picked a choice, 0 to 1; nil while hidden.
    public func share(_ choice: Int) -> Double? {
        guard let count = options[choice].votes else { return nil }
        let all = multiple ? max(voters ?? votes, options.compactMap(\.votes).max() ?? 0) : votes
        return all > 0 ? min(Double(count) / Double(all), 1) : 0
    }
}

/// A poll to post, or the one an edited post keeps.
public struct NewPoll: Codable, Sendable, Hashable {
    public var options: [String]
    /// Seconds from sending until it ends.
    public var seconds: Int
    public var multiple: Bool
    public var hidesResults: Bool
    public init(options: [String], seconds: Int, multiple: Bool = false, hidesResults: Bool = false) {
        self.options = options; self.seconds = seconds; self.multiple = multiple; self.hidesResults = hidesResults
    }
    enum CodingKeys: String, CodingKey { case options, seconds = "expires_in", multiple, hidesResults = "hide_totals" }

    /// The lengths offered, as far as the server allows them.
    public static func lengths(_ limits: PostLimits) -> [Int] {
        [300, 1800, 3600, 6 * 3600, 12 * 3600, 86400, 3 * 86400, 7 * 86400, 14 * 86400, 30 * 86400].filter { limits.pollSeconds.contains($0) }
    }

    /// Choices as they're sent: without the empty ones.
    public static func filled(_ choices: [String]) -> [String] {
        choices.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Why the server wouldn't take these choices, in words for the person writing; nil when it would.
    public static func problem(_ choices: [String], limits: PostLimits) -> String? {
        let filled = filled(choices)
        if filled.contains(where: { $0.count > limits.pollCharacters }) { return "A choice can have up to \(limits.pollCharacters) characters." }
        if Set(filled).count < filled.count { return "Two choices are the same." }
        if filled.count > limits.pollOptions { return "A poll can have up to \(limits.pollOptions) choices." }
        return filled.count < 2 ? "A poll needs at least 2 choices." : nil
    }

    /// Whether saving this in place of `old` makes the server erase the votes so far.
    public func erasesVotes(of old: Poll) -> Bool { options != old.options.map(\.title) || multiple != old.multiple }
}

extension MastodonClient {
    /// Votes with the logged-in account, which can't be undone; returns the poll as it is now.
    /// `id`: the poll's ID on this server.
    public func vote(_ choices: [Int], in id: String) async throws -> Poll {
        try await send("/api/v1/polls/\(id)/votes", body: try JSONEncoder().encode(["choices": choices]), type: "application/json")
    }
}
