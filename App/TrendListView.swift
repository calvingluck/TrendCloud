import SwiftUI
import TrendsKit

/// Cloud, list or sources on the main screen (decision R, AH; Sources 2026-12-24).
enum MainView: String, CaseIterable, Identifiable {
    case cloud, list, sources
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// The same words as the cloud, one per row, most mentioned first (decision R).
/// Shown when picked, at accessibility text sizes, and when there are only a few words.
/// Each row: the word as drawn (color and arrow), then "1,366 accounts · rising fast".
/// VoiceOver: the short label (AD), then that line as the value; actions Show posts and Hide this word.
struct TrendListView: View {
    var items: [TrendSnapshot.Item]
    var windowHours: Int
    /// The intro (AD) with any notes first (AG), spoken on the heading.
    var intro: String
    /// Thin or old data notes (AG), shown under the list.
    var notes: [String]
    var onHide: (TrendSnapshot.Item) -> Void
    var onRefresh: () async -> Void
    /// "Show the last 7 days" under thin 24-hour data (AG); nil = no button.
    var onShowWeek: (() -> Void)? = nil
    /// Tags the "Leave out adult and opt-out tags" setting left out; a link to them.
    var leftOut = 0

    private let speech = CloudSpeech()

    var body: some View {
        List {
            Section {
                ForEach(Array(items.enumerated()), id: \.element.id) { rank, item in
                    NavigationLink(value: item) { row(item, rank: rank + 1) }
                        .listRowInsets(.vertical, 5)   // tighter than the default (user, 2026-12-17)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(speech.label(item))
                        .accessibilityValue(speech.listValue(item))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityInputLabels([CloudSpeech.spokenName(item), item.shown])
                        .accessibilityAction(named: CloudSpeech.hide) { onHide(item) }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { onHide(item) } label: {
                                Label("Hide", systemImage: "eye.slash")
                            }
                        }
                        .contextMenu {
                            Button(CloudSpeech.hide, systemImage: "eye.slash", role: .destructive) { onHide(item) }
                        }
                }
            } header: {
                Text(speech.listHeading(windowHours: windowHours))
                    .accessibilityLabel(intro)
                    .accessibilityAddTraits(.isHeader)
            } footer: {
                if !notes.isEmpty || onShowWeek != nil || leftOut > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        if !notes.isEmpty {
                            Text(notes.joined(separator: "\n"))
                                .accessibilityHidden(true)   // already in the heading
                        }
                        if let onShowWeek {
                            Button(CloudSpeech.showSevenDays, action: onShowWeek)
                                .font(.app(.subheadline).weight(.semibold))
                        }
                        if leftOut > 0 {
                            NavigationLink(CloudSpeech.leftOut(leftOut), value: LeftOutRef()).font(.app(.subheadline).weight(.semibold))
                        }
                    }
                }
            }
        }
        .environment(\.defaultMinListRowHeight, 0)
        .refreshable { await onRefresh() }
    }

    private func row(_ item: TrendSnapshot.Item, rank: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(rank, format: .number)
                .font(.app(.subheadline).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 24, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(CloudText.drawn(item))
                    .font(.app(.body).weight(.semibold))
                    .foregroundStyle(CloudColors.color(item.direction))
                Text(speech.summary(item))
                    .font(.app(.subheadline))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
