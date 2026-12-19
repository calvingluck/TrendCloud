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

    /// Hidden words (decision F), kept in the App Group so widgets leave them out too.
    private(set) var hidden = TrendStore.hiddenWords
    /// How each hidden word was drawn ("#SilentSunday"), for Settings › Hidden words.
    private(set) var hiddenNames = TrendStore.hiddenNames
    /// The snapshot without hidden words: what the cloud and list show.
    var visible: TrendSnapshot? { snapshot?.visible(hiding: hidden) }

    private let store = TrendStore.shared()
    private let lexicon = SystemLexicon()

    init() {
        snapshot = store.snapshot()
        #if os(macOS)
        startTimer()
        #endif
    }

    /// How often trends are refreshed at most, unless asked (polite to servers, AJ).
    static let refreshInterval: TimeInterval = {
        #if DEBUG
        // Debug builds: `-refreshMinutes 2` shortens it to test the Mac timer.
        let minutes = UserDefaults.standard.double(forKey: "refreshMinutes")
        if minutes > 0 { return minutes * 60 }
        #endif
        return 30 * 60
    }()
    /// When the last refresh started, reached a server or not.
    private var lastAttempt: Date?

    #if os(macOS)
    /// The Mac app refreshes every 30 minutes while it runs (BH), with or without a window,
    /// so the 6-hour view gets regular counts. After a refresh that reached no server it tries
    /// again in 5 minutes. The clock keeps counting while the Mac sleeps, so a refresh that came
    /// due during sleep runs on waking.
    private func startTimer() {
        Task { [weak self] in
            while true {
                guard let wait = self?.secondsUntilDue() else { return }
                try? await Task.sleep(for: .seconds(wait))
                await self?.refreshIfDue()
            }
        }
    }

    private func secondsUntilDue() -> TimeInterval {
        if offline, let lastAttempt { return max(60, 5 * 60 - Date.now.timeIntervalSince(lastAttempt)) }
        guard let date = snapshot?.date else { return 60 }
        return max(60, Self.refreshInterval - Date.now.timeIntervalSince(date))
    }
    #endif

    func hide(_ item: TrendSnapshot.Item) {
        let key = TrendMerger.matchKey(item.key)
        hidden.insert(key)
        hiddenNames[key] = item.shown
        TrendStore.hiddenWords = hidden
        TrendStore.hiddenNames = hiddenNames
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// How a hidden word is shown in Settings: as drawn when hidden, else as the current trends draw
    /// it (words hidden before names were saved), else its key.
    func hiddenName(_ key: String) -> String {
        if let name = hiddenNames[key] { return name }
        let all = (snapshot?.items ?? []) + (snapshot?.week ?? [])
        return all.first { TrendMerger.matchKey($0.key) == key }?.shown ?? key
    }

    func unhide(_ item: TrendSnapshot.Item) { unhide(key: TrendMerger.matchKey(item.key)) }

    func unhide(key: String) {
        hidden.remove(key)
        hiddenNames[key] = nil
        TrendStore.hiddenWords = hidden
        TrendStore.hiddenNames = hiddenNames
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The settings the last refresh used; Settings closing refreshes only if they changed.
    private var usedSettings = AppModel.settingsKey()

    private static func settingsKey() -> String {
        [TrendStore.enabledServers.joined(separator: ","), (TrendStore.languages ?? []).sorted().joined(separator: ","),
         "\(TrendStore.guessCapitals)", "\(TrendStore.includeReplies)", "\(TrendStore.includeQuotes)",
         "\(TrendStore.listNonIndexable)", "\(TrendStore.blockUnreviewedTags)", "\(TrendStore.lemmyOn)", TrendStore.lemmyServer,
         TrendStore.serverPlatforms.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.rawValue)" }.joined(separator: ",")
        ].joined(separator: "|")
    }

    func refreshIfSettingsChanged() async {
        WidgetCenter.shared.reloadAllTimelines()   // cloud style and other shared settings
        guard Self.settingsKey() != usedSettings else { return }
        await refresh()
    }

    /// Trends are refreshed at most every 30 minutes unless asked (polite to servers).
    func refreshIfDue() async {
        if let date = snapshot?.date, Date.now.timeIntervalSince(date) < Self.refreshInterval { return }
        await refresh()
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        lastAttempt = .now
        defer { refreshing = false }
        let casing = store.casing()
        usedSettings = Self.settingsKey()
        let refresher = TrendStore.refresher(lexicon: lexicon)
        // The dictionary reads Title Case headlines, and guesses hashtag capitals when that's on.
        await lexicon.warmUp(Array(refresher.counter.languages) + (TrendStore.guessCapitals ? ["en", "de", "fr", "es"] : ["en"]))
        let result = await refresher.refreshAll(casing: casing)
        let (fresh, newCasing, wordPosts) = (result.snapshot, result.casing, result.wordPosts)
        _ = try? store.save(newCasing)
        if !fresh.servers.isEmpty {
            _ = try? store.save(result.names)
            _ = try? store.save(result.counts)
        }
        guard !fresh.servers.isEmpty else { offline = true; return }
        if refresher.samplePosts { _ = try? store.save(wordPosts: wordPosts) }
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
