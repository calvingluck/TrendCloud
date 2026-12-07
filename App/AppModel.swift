import Foundation
import Observation
import TrendsKit
import WidgetKit

/// Loads the saved snapshot at once, refreshes from the servers, saves for the widgets
/// (and sends it to the Watch).
@Observable
final class AppModel {
    private(set) var snapshot: TrendSnapshot?
    private(set) var refreshing = false
    /// The last refresh reached no server (shows "Offline. Showing trends as of …").
    private(set) var offline = false

    private let store = TrendStore.shared()
    private let lexicon = SystemLexicon()

    init() {
        snapshot = store.snapshot()
    }

    /// Trends are refreshed at most every 30 minutes unless asked (polite to servers).
    func refreshIfDue() async {
        if let date = snapshot?.date, Date.now.timeIntervalSince(date) < 30 * 60 { return }
        await refresh()
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let casing = store.casing()
        let refresher = TrendRefresher(lexicon: lexicon)
        await lexicon.warmUp(Array(refresher.counter.languages) + ["en", "de", "fr", "es"])
        let (fresh, newCasing) = await refresher.refresh(casing: casing)
        _ = try? store.save(newCasing)
        guard !fresh.servers.isEmpty else { offline = true; return }
        offline = false
        snapshot = fresh
        if (try? store.save(fresh)) == true {
            WidgetCenter.shared.reloadAllTimelines()
            #if os(iOS)
            WatchLink.shared.send(fresh)
            #endif
        }
    }
}
