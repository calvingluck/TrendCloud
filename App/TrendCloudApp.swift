import SwiftUI
import TrendsKit

@main
struct TrendCloudApp: App {
    @State private var model = AppModel()

    init() {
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
    private let speech = CloudSpeech()

    var body: some View {
        NavigationStack {
            Group {
                if let snapshot = model.snapshot, !snapshot.items.isEmpty {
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
            .toolbar {
                Button {
                    Task { await model.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(model.refreshing)
            }
        }
        .task { await model.refreshIfDue() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refreshIfDue() } }
        }
    }

    @ViewBuilder private func cloud(_ snapshot: TrendSnapshot) -> some View {
        let items = snapshot.top(40)
        VStack(spacing: 12) {
            CloudView(items: items, intro: intro(snapshot))
            ForEach(notes(snapshot), id: \.self) { note in
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)   // already in the intro
            }
        }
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
