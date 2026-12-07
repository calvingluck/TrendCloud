#if os(iOS)
import Foundation
import TrendsKit
import WatchConnectivity

/// Sends each new snapshot to the Watch (decision: the Watch gets its data from the iPhone).
/// Application context keeps only the latest, which is all the Watch needs.
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ snapshot: TrendSnapshot) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isWatchAppInstalled,
              let data = try? WatchPayload.encode(snapshot) else { return }
        try? WCSession.default.updateApplicationContext([WatchPayload.key: data])
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
}
#endif
