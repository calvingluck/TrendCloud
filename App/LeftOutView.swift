import SwiftUI
import TrendsKit

struct LeftOutRef: Hashable {}

/// The tags "Leave out adult and opt-out tags" is about: those trending now, each a link to its posts,
/// and the whole list, so nothing is hidden without a way to see it (user, 2026-12-25).
struct LeftOutView: View {
    /// In Settings, tags have no page to open.
    var linksTags = true
    @Environment(AppModel.self) private var model
    @AppStorage("blockUnreviewedTags", store: UserDefaults(suiteName: TrendStore.appGroup)) private var isOn = false

    var body: some View {
        // The four tags left out either way (CM) are only named below, in the list of every tag.
        let tags = (model.snapshot?.adultOrOptOut ?? []).filter { !MisskeyClient.alwaysLeftOut.contains($0.id) }
        List {
            Section {
                if tags.isEmpty { Text("None of these tags are trending on your Friendica and Misskey servers now.").foregroundStyle(.secondary) }
                ForEach(tags) { tag in
                    if linksTags, let host = tag.servers.first {
                        NavigationLink(value: TagRef(name: tag.name, host: host)) { row(tag) }
                    } else { row(tag) }
                }
            } header: {
                Text(isOn ? "Left out now" : "Trending now, not left out")
            } footer: {
                Text("A tag that also trends on a Mastodon server stays in the cloud.")
            }
            Section {
                Toggle("Leave out these tags", isOn: $isOn)
                    .onChange(of: isOn) { if linksTags { Task { await model.refreshIfSettingsChanged() } } }
            }
            Section("Every tag this setting leaves out") {
                names("Adult", MisskeyClient.adultTags.subtracting(MisskeyClient.alwaysLeftOut))
                names("Opting out of bots, AI or search", MisskeyClient.optOutTags)
            }
            Section {
                Text(MisskeyClient.alwaysLeftOut.sorted().map { "#" + $0 }.joined(separator: "  "))
            } header: {
                Text("Always left out")
            } footer: {
                Text("These usually mark sexualized drawings of children, so they're left out of Friendica and Misskey trends even when the setting is off.")
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("Adult and Opt-Out Tags")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func row(_ tag: TrendSnapshot.LeftOutTag) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("#" + tag.name)
            Text("\(tag.accounts.formatted()) account\(tag.accounts == 1 ? "" : "s") · \(tag.servers.joined(separator: ", "))")
                .font(.app(.caption)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func names(_ title: String, _ tags: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.app(.caption)).foregroundStyle(.secondary)
            Text(tags.sorted().map { "#" + $0 }.joined(separator: "  "))
        }
        .accessibilityElement(children: .combine)
    }
}
