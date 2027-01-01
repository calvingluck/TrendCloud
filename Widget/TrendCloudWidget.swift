import SwiftUI
import TrendsKit
import WidgetKit

/// Widgets show what the app saved in the App Group, or the trend lists they fetched themselves (AJ).
struct Entry: TimelineEntry {
    var date: Date
    var snapshot: TrendSnapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, snapshot: Self.sample) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snapshot: TrendStore.shared().newestSnapshot() ?? Self.sample))
    }

    /// Fetches the trend lists itself (decision AJ) when the saved snapshot is over 30 minutes
    /// old: no posts, no lookups, no guessing; the capitals the app saved are reused. The spell
    /// checker reads Title Case headlines the way the app does (AY).
    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<Entry>) -> Void) {
        #if os(iOS)
        let isPreview = context.isPreview
        #endif
        Task {
            #if os(iOS)
            if !isPreview { await WidgetAlerts.check() }   // DE
            #endif
            let store = TrendStore.shared()
            var snapshot = store.newestSnapshot()
            if snapshot == nil || Date.now.timeIntervalSince(snapshot!.date) >= 30 * 60 {
                let lexicon = SystemLexicon()
                let refresher = TrendStore.refresher(lexicon: lexicon, readPosts: false)
                await lexicon.warmUp(Array(refresher.counter.languages) + ["en"])
                let result = await refresher.refreshAll(casing: store.casing())
                let fresh = result.snapshot
                if !fresh.servers.isEmpty {
                    snapshot = fresh
                    _ = try? store.saveWidgetSnapshot(fresh)
                    _ = try? store.save(result.counts)   // counts for the app's 6-hour window (AX)
                }
            }
            let entry = Entry(date: .now, snapshot: snapshot?.visible(hiding: TrendStore.hiddenWords))
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
        }
    }

    static let sample = TrendSnapshot(date: .now, servers: ["gluck.cc"], items: [
        .init(key: "silentsunday", kind: .hashtag, name: "SilentSunday", score: 4, accounts: 1366, servers: 4, direction: .rising),
        .init(key: "photography", kind: .hashtag, name: "Photography", score: 3, accounts: 412, servers: 2),
        .init(key: "chuck schumer", kind: .word, name: "Chuck Schumer", score: 2.5, accounts: 34, servers: 1),
        .init(key: "advent", kind: .hashtag, name: "Advent", score: 2.2, accounts: 210, servers: 3),
        .init(key: "nfl", kind: .hashtag, name: "NFL", score: 2, accounts: 150, servers: 2),
        .init(key: "spacex", kind: .word, name: "SpaceX", score: 1.6, accounts: 40, servers: 1),
    ])
}

struct MediumCloudView: View {
    var entry: Entry
    private let speech = CloudSpeech()
    static let shown = 14, spoken = 8

    var body: some View {
        Group {
            if let snapshot = entry.snapshot, !snapshot.items.isEmpty {
                let items = snapshot.top(Self.shown)
                CloudView(items: items, intro: nil, minFont: 11, maxFont: 26, linked: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(speech.widget(Array(items.prefix(Self.spoken)), windowHours: snapshot.windowHours,
                                                      more: max(0, items.count - Self.spoken)))
            } else {
                Text(speech.noTrends(servers: []))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .containerBackground(.background, for: .widget)
        .widgetURL(URL(string: "trendcloud://cloud"))   // beside the words: the whole cloud
    }
}

struct TrendCloudWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TrendCloudWidget", provider: Provider()) { entry in
            MediumCloudView(entry: entry)
        }
        .configurationDisplayName("Trend Cloud")
        .description("Trending hashtags and words over the last 24 hours.")
        .supportedFamilies([.systemMedium])
    }
}

@main
struct TrendCloudWidgets: WidgetBundle {
    var body: some Widget {
        TrendCloudWidget()
    }
}
