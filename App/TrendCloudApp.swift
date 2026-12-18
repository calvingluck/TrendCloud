import SwiftUI
import TrendsKit

@main
struct TrendCloudApp: App {
    @State private var model = AppModel()

    init() {
        #if DEBUG
        // `-includeReplies YES` / `-includeQuotes YES` set the Posts settings (simulator tests).
        if let v = UserDefaults.standard.object(forKey: "includeReplies") as? String { TrendStore.includeReplies = v == "YES" }
        if let v = UserDefaults.standard.object(forKey: "includeQuotes") as? String { TrendStore.includeQuotes = v == "YES" }
        // `-missingAltOutline.mastodon YES` turns the red outline on for one source (AP; off by default).
        for source in SourceKind.allCases {
            if let v = UserDefaults.standard.object(forKey: TrendStore.missingAltKey(source)) as? String {
                TrendStore.setOutlinesMissingAlt(v == "YES", for: source)
            }
        }
        #endif
        #if os(iOS)
        WatchLink.shared.activate()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
        }
    }
}

/// The cloud screen (skeleton). The list view, word details and settings come next.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [TrendSnapshot.Item] = []
    /// The word just hidden, for the Undo banner.
    @State private var justHidden: TrendSnapshot.Item?
    private let speech = CloudSpeech()

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let snapshot = model.visible, !snapshot.items.isEmpty {
                    cloud(snapshot)
                } else if model.refreshing {
                    ProgressView()
                } else {
                    Text(speech.noTrends(servers: model.snapshot?.servers ?? []))
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .navigationTitle("Trend Cloud")
            .navigationDestination(for: TrendSnapshot.Item.self) { item in
                WordDetailView(item: item, servers: model.snapshot?.servers ?? []) { hide($0) }
            }
            .safeAreaInset(edge: .bottom) {
                if let item = justHidden { undoBanner(item) }
            }
            .toolbar {
                Button {
                    Task { await model.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(model.refreshing)
            }
        }
        .task {
            await model.refreshIfDue()
            #if DEBUG
            // Debug builds: `-openWord <rank>` opens that word's page (simulator screenshots).
            if let i = UserDefaults.standard.object(forKey: "openWord") as? Int ?? Int(UserDefaults.standard.string(forKey: "openWord") ?? ""),
               let items = model.visible?.top(40), items.indices.contains(i) {
                path = [items[i]]
            }
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refreshIfDue() } }
        }
    }

    @ViewBuilder private func cloud(_ snapshot: TrendSnapshot) -> some View {
        let items = snapshot.top(40)
        VStack(spacing: 12) {
            CloudView(items: items, intro: intro(snapshot)) { path.append($0) }
            ForEach(notes(snapshot), id: \.self) { note in
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)   // already in the intro
            }
        }
    }

    private func hide(_ item: TrendSnapshot.Item) {
        model.hide(item)
        withAnimation { justHidden = item }
        AccessibilityNotification.Announcement(speech.hidden(item)).post()
        Task {
            try? await Task.sleep(for: .seconds(8))
            if justHidden == item { withAnimation { justHidden = nil } }
        }
    }

    /// "Hidden. Hashtag Silent Sunday won't appear again. Undo, button." (AF)
    private func undoBanner(_ item: TrendSnapshot.Item) -> some View {
        HStack {
            Text(speech.hidden(item))
                .font(.subheadline)
            Spacer()
            Button("Undo") {
                model.unhide(item)
                withAnimation { justHidden = nil }
            }
            .accessibilityInputLabels(CloudSpeech.undoInput)
            .fontWeight(.semibold)
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
        .accessibilityElement(children: .contain)
    }

    /// The intro VoiceOver reads on arriving (AD), with any thin or old data note first (AG).
    private func intro(_ snapshot: TrendSnapshot) -> String {
        (notes(snapshot) + [speech.intro(windowHours: snapshot.windowHours, asOf: snapshot.date)]).joined(separator: " ")
    }

    private func notes(_ snapshot: TrendSnapshot) -> [String] {
        var notes: [String] = []
        if model.offline {
            notes.append(speech.offline(asOf: snapshot.date))
        } else if CloudSpeech.isStale(snapshot.date) {
            notes.append(speech.stale(since: snapshot.date))
        }
        if snapshot.items.count < 10 {
            notes.append(speech.onlyFew(snapshot.items.count, windowHours: snapshot.windowHours))
        }
        return notes
    }
}
