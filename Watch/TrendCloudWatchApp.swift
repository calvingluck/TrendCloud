import SwiftUI
import TrendsKit
import WatchConnectivity

/// The Watch app (skeleton): the top words from the iPhone's latest snapshot.
@main
struct TrendCloudWatchApp: App {
    @State private var link = PhoneLink()

    var body: some Scene {
        WindowGroup {
            WatchContentView()
                .environment(link)
                .task { link.activate() }
        }
    }
}

struct WatchContentView: View {
    @Environment(PhoneLink.self) private var link
    private let speech = CloudSpeech()

    var body: some View {
        if let snapshot = link.snapshot, !snapshot.items.isEmpty {
            List(snapshot.top(10)) { item in
                Text(CloudText.drawn(item))
                    .font(.headline)
                    .foregroundStyle(CloudColors.color(item.direction))
                    .accessibilityLabel(speech.label(item))
            }
            .navigationTitle("Trending")
        } else {
            Text("Open Trend Cloud on your iPhone.")
                .foregroundStyle(.secondary)
        }
    }
}

/// Receives snapshots from the iPhone and keeps the latest in the Watch's own store.
@Observable
final class PhoneLink: NSObject, WCSessionDelegate {
    private(set) var snapshot: TrendSnapshot?
    private let store = TrendStore.shared()

    override init() {
        super.init()
        snapshot = store.snapshot()
    }

    func activate() {
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let data = session.receivedApplicationContext[WatchPayload.key] as? Data
        Task { @MainActor in self.receive(data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let data = context[WatchPayload.key] as? Data
        Task { @MainActor in self.receive(data) }
    }

    private func receive(_ data: Data?) {
        guard let data, let fresh = try? WatchPayload.decode(data) else { return }
        snapshot = fresh
        _ = try? store.save(fresh)
    }
}
