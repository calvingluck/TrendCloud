import Foundation

/// The post someone last read in a feed, and when. Post IDs are the server's, so they mean the same on
/// every device (BP).
public struct ReadPosition: Sendable, Equatable {
    public let id: String
    public let date: Date

    public init(id: String, date: Date) { self.id = id; self.date = date }

    /// As kept in settings and iCloud; earlier versions kept only the ID.
    public init?(stored: Any?) {
        if let id = stored as? String { self.init(id: id, date: .distantPast); return }
        guard let d = stored as? [String: Any], let id = d["id"] as? String, let time = d["date"] as? Double else { return nil }
        self.init(id: id, date: Date(timeIntervalSince1970: time))
    }
    public var stored: [String: Any] { ["id": id, "date": date.timeIntervalSince1970] }

    /// The one to continue at: the latest reading, on whichever device.
    public static func latest(_ all: ReadPosition?...) -> ReadPosition? {
        all.compactMap { $0 }.max { $0.date < $1.date }
    }

    /// What to do when another device's position arrives while the feed is open.
    public enum Arrival: Sendable { case ignore, jump, ask }
    /// Jumps only right after opening and before any scrolling, so the list never moves under a reader.
    public static func arrival(_ new: ReadPosition, known: ReadPosition?, reading: String?, scrolled: Bool, openFor: TimeInterval) -> Arrival {
        if new.id == reading || new.id == known?.id { return .ignore }
        if let known, known.date >= new.date { return .ignore }
        return !scrolled && openFor < 10 ? .jump : .ask
    }

    /// Where to continue in a list of IDs, oldest first, when the post itself is gone: the next one after it.
    public static func place(of id: String, in ids: [String]) -> String? {
        if ids.contains(id) { return id }
        guard let wanted = UInt64(id) else { return nil }
        return ids.first { UInt64($0).map { $0 > wanted } ?? false }
    }
}
