import Foundation

/// What the reader can do to a post; the raw value is Mastodon's name for it.
public enum PostAction: String, Sendable {
    case boost = "reblog", undoBoost = "unreblog", favorite = "favourite", undoFavorite = "unfavourite"
}

/// What the reader can do to an account.
public enum AccountAction: String, Sendable {
    case follow, unfollow, mute, unmute, block, unblock
}

public enum ReportCategory: String, Sendable, CaseIterable {
    case spam, violation, legal, other
}

/// How the logged-in reader stands to an account.
public struct Relationship: Decodable, Sendable, Equatable {
    public let id: String
    public let following: Bool
    /// Waiting for the account to accept.
    public let requested: Bool
    public let muting: Bool
    public let blocking: Bool
    /// They follow the reader.
    public let followedBy: Bool

    enum CodingKeys: String, CodingKey { case id, following, requested, muting, blocking, followedBy = "followed_by" }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        following = try c.decodeIfPresent(Bool.self, forKey: .following) ?? false
        requested = try c.decodeIfPresent(Bool.self, forKey: .requested) ?? false
        muting = try c.decodeIfPresent(Bool.self, forKey: .muting) ?? false
        blocking = try c.decodeIfPresent(Bool.self, forKey: .blocking) ?? false
        followedBy = try c.decodeIfPresent(Bool.self, forKey: .followedBy) ?? false
    }
}

extension MastodonClient {
    /// Deletes one of the account's own posts.
    public func deletePost(_ id: String) async throws {
        struct Deleted: Decodable {}
        let _: Deleted = try await delete("/api/v1/statuses/\(id)")
    }
}

extension Status {
    /// Followers-only posts and private mentions can't be boosted.
    public var canBeBoosted: Bool { visibility == nil || visibility == "public" || visibility == "unlisted" }
}
