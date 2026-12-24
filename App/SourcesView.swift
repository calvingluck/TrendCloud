import SwiftUI
import TrendsKit

/// The Sources view, next to Cloud and List: each server with its Local timeline and the switch that
/// counts its trends. Accounts and "Add account" join each Mastodon server with login.
struct SourcesView: View {
    @Environment(AppModel.self) private var model
    @State private var servers = TrendStore.servers
    @State private var disabled = TrendStore.disabledServers
    @State private var platforms = TrendStore.serverPlatforms

    var body: some View {
        List {
            ForEach(servers, id: \.self) { host in
                Section {
                    if (platforms[host] ?? .mastodon) == .mastodon {
                        NavigationLink(value: FeedRef(host: host)) {
                            Label("Local timeline", systemImage: "person.3")
                        }
                        .accessibilityLabel("Local timeline, \(host)")
                    }
                    Toggle("Count its trends", isOn: Binding(
                        get: { !disabled.contains(host) },
                        set: { on in
                            if on { disabled.remove(host) } else { disabled.insert(host) }
                            TrendStore.disabledServers = disabled
                        }))
                    .disabled(!disabled.contains(host) && servers.count - disabled.count <= 1)   // keep one on
                    .accessibilityLabel("Count trends from \(host)")
                } header: {
                    HStack {
                        Text(host).font(.headline).textCase(nil).foregroundStyle(.primary)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Menu {
                            Button("Remove \(host)", systemImage: "trash", role: .destructive) { remove(host) }
                                .disabled(!canRemove(host))
                        } label: {
                            Label("More for \(host)", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                        }
                        .fixedSize()
                    }
                }
            }
            Section {
                NavigationLink(CloudSpeech.addServer + "…") {
                    AddServerView { host, platform in
                        guard !servers.contains(host) else { return }
                        servers.append(host)
                        platforms[host] = platform == .mastodon ? nil : platform
                        TrendStore.servers = servers
                        TrendStore.serverPlatforms = platforms
                    }
                }
            } footer: {
                Text("Trends are merged from the servers that are counted. The others are still asked for posts and for who shared a headline when the counted ones can't say.")
            }
        }
        .onDisappear { Task { await model.refreshIfSettingsChanged() } }
    }

    /// At least one server stays, and at least one that's counted.
    private func canRemove(_ host: String) -> Bool {
        servers.contains { $0 != host && !disabled.contains($0) }
    }

    private func remove(_ host: String) {
        servers.removeAll { $0 == host }
        disabled.remove(host)
        platforms[host] = nil
        TrendStore.servers = servers
        TrendStore.disabledServers = disabled
        TrendStore.serverPlatforms = platforms
    }
}
