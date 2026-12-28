import Foundation

/// Which notifications of an account are unread (CZ). The server only keeps one bookmark for all kinds, "read up to
/// here", shared with its website and other apps. `seen` are those looked at since the app started: the bookmark
/// moves past them only once nothing older is still unread, so looking at mentions never marks a boost as read.
public struct UnreadNotifications: Sendable {
    public private(set) var bookmark: UInt64 = 0
    /// Newest first, without gaps from the newest down to `floor`.
    private var items: [(id: UInt64, kind: ServerNotification.Kind)] = []
    private var floor = UInt64.max
    private var seen: Set<UInt64> = []

    public init() {}

    /// The bookmark of the server; it never goes back.
    public mutating func move(to id: String) { bookmark = max(bookmark, UInt64(id) ?? 0) }

    /// The newest notifications of every kind; `end`: there are none older.
    public mutating func note(_ page: [ServerNotification], end: Bool) {
        let new = page.compactMap { one in UInt64(one.id).map { ($0, one.kind) } }
        let bottom = end ? 0 : new.last?.0 ?? .max
        // What was known further down still counts when it follows on without a gap.
        if bottom <= items.first?.id ?? 0 {
            items = new + items.filter { $0.id < bottom }
            floor = min(floor, bottom)
        } else {
            items = new
            floor = bottom
        }
    }

    public mutating func see(_ ids: [String]) { seen.formUnion(ids.compactMap { UInt64($0) }) }

    public func isUnread(_ id: String) -> Bool { UInt64(id).map(isUnread) ?? false }
    private func isUnread(_ id: UInt64) -> Bool { id > bookmark && !seen.contains(id) }

    /// Unread ones of these kinds (empty: all) among those known; `complete` is false when there can be more.
    public func count(_ kinds: [ServerNotification.Kind] = []) -> Int {
        items.count { isUnread($0.id) && (kinds.isEmpty || kinds.contains($0.kind)) }
    }
    public var complete: Bool { floor <= bookmark }

    /// Where the bookmark can move: the last one before the oldest unread; nil when it can't move.
    public var next: String? {
        guard complete else { return nil }
        let new = items.reversed().filter { $0.id > bookmark }.prefix { seen.contains($0.id) }.last?.id
        return new.map(String.init)
    }
}

extension MastodonClient {
    private struct Marker: Decodable { let last_read_id: String }

    /// The last notification that was read, on the server's website or in any app that keeps track; nil: never set.
    public func notificationBookmark() async throws -> String? {
        let all: [String: Marker] = try await get("/api/v1/markers", ["timeline[]": "notifications"])
        return all["notifications"]?.last_read_id
    }

    public func setNotificationBookmark(_ id: String) async throws {
        let body = try JSONEncoder().encode(["notifications": ["last_read_id": id]])
        let _: [String: Marker] = try await send("/api/v1/markers", body: body, type: "application/json")
    }
}
