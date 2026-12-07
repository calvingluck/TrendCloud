import Foundation
import TrendsKit

/// The snapshot as sent from the iPhone to the Watch: only the top words (the Watch shows 1–3).
nonisolated enum WatchPayload {
    static let key = "snapshot"
    static let words = 10

    static func encode(_ snapshot: TrendSnapshot) throws -> Data {
        var small = snapshot
        small.items = snapshot.top(words).map { item in
            var item = item
            item.headlines = []
            return item
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(small)
    }

    static func decode(_ data: Data) throws -> TrendSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(TrendSnapshot.self, from: data)
    }
}
