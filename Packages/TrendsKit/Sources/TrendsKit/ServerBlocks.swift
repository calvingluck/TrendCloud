import CryptoKit
import Foundation

/// Which servers the reader's own sources block, and why: the list on their About pages, for a server's page
/// in Browse Servers (user, 2026-12-25: facts that help choosing; nothing is left out because of them).
public struct ServerBlocks: Codable, Sendable, Equatable {
    /// One server's decision about another.
    public struct Block: Codable, Sendable, Hashable {
        /// "suspend" (no contact at all) or "silence" (kept out of public timelines).
        public var severity: String
        public var reason: String?
        public init(severity: String, reason: String? = nil) { self.severity = severity; self.reason = reason }
    }
    /// A server's list; `blocks` is nil when it doesn't publish one. By SHA-256 of the blocked address, as
    /// servers may star out parts of the address itself.
    public struct List: Codable, Sendable, Equatable {
        public var date: Date
        public var blocks: [String: Block]?
        public init(date: Date, blocks: [String: Block]?) { self.date = date; self.blocks = blocks }
    }
    public var lists: [String: List]
    public init(lists: [String: List] = [:]) { self.lists = lists }

    struct Entry: Decodable { let digest: String, severity: String, comment: String? }

    static func list(_ entries: [Entry], now: Date) -> List {
        List(date: now, blocks: Dictionary(entries.map {
            let reason = $0.comment?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ($0.digest.lowercased(), Block(severity: $0.severity, reason: reason?.isEmpty == false ? reason : nil))
        }, uniquingKeysWith: { a, _ in a }))
    }

    /// One request; nil when the server didn't answer (tried again next time).
    public static func read(_ client: MastodonClient, now: Date = .now) async -> List? {
        do {
            let entries: [Entry] = try await client.get("/api/v1/instance/domain_blocks", [:])
            return list(entries, now: now)
        } catch ClientError.http(let code) where [401, 403, 404, 422].contains(code) {
            return List(date: now, blocks: nil)
        } catch { return nil }
    }

    /// Read again after a week.
    public func isDue(_ source: String, now: Date = .now) -> Bool {
        lists[source].map { now.timeIntervalSince($0.date) >= 7 * 24 * 3600 } ?? true
    }

    /// What `source` decided about a server, or about a domain it's part of.
    public func block(of host: String, by source: String) -> Block? {
        guard let blocks = lists[source]?.blocks else { return nil }
        let parts = host.lowercased().split(separator: ".")
        return (0..<max(1, parts.count - 1)).lazy.compactMap { blocks[Self.digest(parts.dropFirst($0).joined(separator: "."))] }.first
    }
    static func digest(_ host: String) -> String { SHA256.hash(data: Data(host.utf8)).map { String(format: "%02x", $0) }.joined() }

    /// `gluck.cc has blocked this server. Its reason: "Spam"`
    public static func line(_ source: String, _ block: Block) -> String {
        (block.severity == "suspend" ? "\(source) has blocked this server." : "\(source) keeps this server's posts out of its public timelines.")
            + (block.reason.map { " Its reason: “\($0)”" } ?? " It gives no reason.")
    }
}
