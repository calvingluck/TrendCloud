import Foundation
import Observation
import TrendsKit

/// The last read post of each oldest-first feed, to continue there on any device (BP). Kept on this
/// device and in the person's own iCloud; without iCloud it's this device alone.
@Observable final class FeedPositions {
    static let shared = FeedPositions()

    /// Positions that arrived from another device during this launch.
    private(set) var arrived: [String: ReadPosition] = [:]
    @ObservationIgnored private let cloud: NSUbiquitousKeyValueStore? = AccountStore.isDemo ? nil : .default
    /// Saved here, not yet handed to iCloud, which wants few changes at a time.
    @ObservationIgnored private var waiting: [String: ReadPosition] = [:]
    @ObservationIgnored private var sending: Task<Void, Never>?

    static func key(_ feed: FeedRef) -> String {
        feed.account.map { "feedPosition.home." + $0 } ?? "feedPosition.local." + feed.host
    }

    /// At launch: listens for other devices.
    func start() {
        guard let cloud else { return }
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: cloud, queue: .main) { note in
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
            MainActor.assumeIsolated { FeedPositions.shared.changed(keys) }
        }
        cloud.synchronize()
    }

    private func changed(_ keys: [String]) {
        for key in keys where key.hasPrefix("feedPosition.") {
            if let new = ReadPosition(stored: cloud?.object(forKey: key)) { arrived[key] = new } else { arrived[key] = nil }
        }
    }

    func read(_ feed: FeedRef) -> ReadPosition? {
        let key = Self.key(feed)
        return .latest(here(feed), ReadPosition(stored: cloud?.object(forKey: key)), arrived[key])
    }
    /// This device's own.
    func here(_ feed: FeedRef) -> ReadPosition? { ReadPosition(stored: UserDefaults.standard.object(forKey: Self.key(feed))) }

    func save(_ id: String, feed: FeedRef) {
        guard read(feed)?.id != id else { return }   // against the latest one, so staying here outdates another device's
        let key = Self.key(feed), new = ReadPosition(id: id, date: .now)
        UserDefaults.standard.set(new.stored, forKey: key)
        waiting[key] = new
        sending?.cancel()
        sending = Task {
            guard (try? await Task.sleep(for: .seconds(5))) != nil else { return }
            send()
        }
    }

    /// Continues at another device's position.
    func adopt(_ position: ReadPosition, feed: FeedRef) {
        waiting[Self.key(feed)] = nil
        UserDefaults.standard.set(position.stored, forKey: Self.key(feed))
    }

    /// Now rather than in a few seconds: the feed was closed or the app is leaving the screen.
    func send() {
        sending?.cancel()
        guard !waiting.isEmpty else { return }
        for (key, position) in waiting { cloud?.set(position.stored, forKey: key) }
        waiting = [:]
        cloud?.synchronize()
    }

    /// After logging out.
    func forget(_ feed: FeedRef) {
        let key = Self.key(feed)
        waiting[key] = nil
        arrived[key] = nil
        UserDefaults.standard.removeObject(forKey: key)
        cloud?.removeObject(forKey: key)
    }

    #if DEBUG
    /// Pretends another device just stopped at a post.
    func pretend(_ id: String, feed: FeedRef) { arrived[Self.key(feed)] = ReadPosition(id: id, date: .now) }
    #endif
}
