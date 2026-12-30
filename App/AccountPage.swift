import SwiftUI
import TrendsKit

/// A logged-in account's page in Sources.
nonisolated struct AccountRef: Hashable, Sendable { var id: String }

/// An account's timeline, its notifications, mentions, boosts and favorites, and its profile.
struct AccountPage: View {
    let ref: AccountRef
    private let accounts = AccountStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var loggingOut = false

    var body: some View {
        List {
            if let account = accounts.accounts.first(where: { $0.id == ref.id }) {
                Section {
                    NavigationLink(value: FeedRef(host: account.host, account: account.id)) {
                        Label("Timeline", systemImage: "list.bullet.rectangle").rowLabel().opensMore()
                    }
                    ForEach(ActivityRef.Kind.allCases, id: \.self) { kind in
                        let count = Unread.shared.count(kind, account)
                        NavigationLink(value: ActivityRef(account: account, kind: kind)) {
                            HStack {
                                Label(kind.title, systemImage: kind.symbol).rowLabel()
                                if let count {
                                    Spacer(minLength: 8)
                                    UnreadCount(count: count)
                                }
                            }
                            .opensMore()
                        }
                        .accessibilityValue(count.map { "\($0) unread" } ?? "")
                    }
                    NavigationLink(value: Person(server: account.host, id: account.userID, handle: account.handle, account: account.id)) {
                        Label("Profile", systemImage: "person.crop.circle").rowLabel().opensMore()
                    }
                }
                Section {
                    Button("Log Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { loggingOut = true }
                        .confirmationDialog("Log out \(account.handle)?", isPresented: $loggingOut, titleVisibility: .visible) {
                            Button("Log Out", role: .destructive) { accounts.logOut(account); dismiss() }
                        }
                }
            } else {
                Text("This account is logged out.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("@" + ref.id)
        .onAppear(perform: sync)
        .onChange(of: phase) { if phase == .active { sync() } }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .textSizeButtons()
    }
}

extension AccountPage {
    private func sync() {
        guard let account = accounts.accounts.first(where: { $0.id == ref.id }) else { return }
        Task { await Unread.shared.sync(account) }
    }
}

/// How many notifications are unread, at the end of a row; VoiceOver hears it as the row's value.
struct UnreadCount: View {
    let count: String
    var body: some View {
        Text(count).font(.app(.subheadline).weight(.semibold)).monospacedDigit()
            .padding(.horizontal, 9).padding(.vertical, 2)
            .background(Color.gray.opacity(0.22), in: .capsule)
            .fixedSize()   // a long name gives way, not the number
            .accessibilityHidden(true)
    }
}

/// One of an account's feeds of what people did.
struct ActivityRef: Hashable {
    enum Kind: String, CaseIterable {
        case notifications, mentions, boosts, favorites
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .notifications: "bell"
            case .mentions: "at"
            case .boosts: "arrow.2.squarepath"
            case .favorites: "star"
            }
        }
        /// What the server is asked for; empty: everything.
        var received: [ServerNotification.Kind] {
            switch self {
            case .notifications: []
            case .mentions: [.mention]
            case .boosts: [.boost]
            case .favorites: [.favorite]
            }
        }
    }
    var account: SavedAccount
    var kind: Kind
}

extension View {
    /// The ">" at the end of a row that opens a page; the iPhone's lists draw their own.
    func opensMore() -> some View {
        #if os(macOS)
        HStack {
            self
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.app(.caption)).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        #else
        self
        #endif
    }
}
