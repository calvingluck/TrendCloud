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
    }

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
        if let date = snapshot?.date, Date.now.timeIntervalSince(date) < 30 * 60 { return }
        await refresh()
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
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
