import SwiftUI
import TrendsKit

/// The Sources view, next to Cloud and List: each server with its Local timeline and the switch that
/// counts its trends. Each Mastodon server also has its logged-in accounts and "Add account".
struct SourcesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var servers = TrendStore.servers
    @State private var disabled = TrendStore.disabledServers
    @State private var platforms = TrendStore.serverPlatforms
    private let accounts = AccountStore.shared
    @State private var loginProblem: String?
    /// A server with accounts, waiting for "Remove" to be confirmed.
    @State private var removing: String?

    var body: some View {
        List {
            if !accounts.toLogInAgain.isEmpty { again }
            ForEach(servers, id: \.self) { host in
                Section {
                    if platforms[host] != .misskey {
                        NavigationLink(value: FeedRef(host: host)) {
                            Label("Local timeline", systemImage: "person.3").rowLabel().opensMore()
                        }
                        .accessibilityLabel("Local timeline, \(host)")
                    }
                    if (platforms[host] ?? .mastodon) == .mastodon {
                        ForEach(accounts.accounts(on: host)) { account in accountRow(account) }
                        Button { Task { await logIn(host) } } label: {
                            Label(accounts.loggingIn == host ? "Logging in…" : "Add account", systemImage: "person.badge.plus")
                        }
                        .disabled(accounts.loggingIn != nil || accounts.accounts.count >= AccountStore.limit)
                        .accessibilityLabel("Add account on \(host)")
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
                        Text(host).font(.app(.headline)).textCase(nil).foregroundStyle(.primary)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Menu {
                            Button("Remove \(host)", systemImage: "trash", role: .destructive) {
                                if accounts.accounts(on: host).isEmpty { remove(host) } else { removing = host }
                            }
                                .disabled(!canRemove(host))
                        } label: {
                            Label("More for \(host)", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                        }
                        .fixedSize()
                    }
                }
            }
            Section {
                NavigationLink {
                    AddServerView { host, platform in
                        guard !servers.contains(host) else { return }
                        servers.append(host)
                        platforms[host] = platform == .mastodon ? nil : platform
                        TrendStore.servers = servers
                        TrendStore.serverPlatforms = platforms
                    }
                } label: { Text(CloudSpeech.addServer + "…").opensMore() }
                NavigationLink(value: BrowseServersRef()) { Text("Browse Servers").opensMore() }
            } footer: {
                Text("Trends are merged from the servers that are counted. The others are still asked for posts and for who shared a headline when the counted ones can't say.")
            }
        }
        .toolbar { ToolbarItem(placement: .primaryAction) { NewPostButton() } }
        .alert("Couldn't log in", isPresented: Binding(get: { loginProblem != nil }, set: { if !$0 { loginProblem = nil } })) {
            Button("OK") {}
        } message: {
            Text(loginProblem ?? "")
        }
        .confirmationDialog("Remove \(removing ?? "server")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { host in
            Button("Remove and Log Out", role: .destructive) { remove(host) }
        } message: { host in
            Text("This also logs out \(accounts.accounts(on: host).map(\.handle).joined(separator: ", ")).")
        }
        #if DEBUG
        // Debug builds: `-startLogin gluck.cc` opens that server's login page (simulator screenshots).
        .task { 
            guard let host = UserDefaults.standard.string(forKey: "startLogin") else { return }
            try? await Task.sleep(for: .seconds(UserDefaults.standard.double(forKey: "loginDelay")))
            await logIn(host)
        }
        #endif
        // Browse Servers may add some. On the Mac this page doesn't appear anew when going back to it.
        .onAppear(perform: reload)
        // The unread counts, also after logging in; each account's server is asked at most every 15 seconds.
        .task(id: accounts.accounts) { sync() }
        .onChange(of: phase) { if phase == .active { sync() } }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in reload() }
        .onDisappear { Task { await model.refreshIfSettingsChanged() } }
    }

    private func sync() {
        for account in accounts.accounts { Task { await Unread.shared.sync(account) } }
    }

    private func reload() {
        if servers != TrendStore.servers { servers = TrendStore.servers }
        if disabled != TrendStore.disabledServers { disabled = TrendStore.disabledServers }
        if platforms != TrendStore.serverPlatforms { platforms = TrendStore.serverPlatforms }
    }

    /// After an update that needs new permissions (CQ).
    private var again: some View {
        Section {
            ForEach(accounts.toLogInAgain, id: \.self) { id in
                let host = String(id.split(separator: "@").last ?? "")
                Button { Task { await logIn(host) } } label: {
                    Label(accounts.loggingIn == host ? "Logging in…" : "Log in as @\(id)", systemImage: "person.badge.plus")
                }
                .disabled(accounts.loggingIn != nil)
            }
            Button("Hide This") { accounts.forgetOldLogins() }
        } header: {
            Text("Log in again").font(.app(.headline)).textCase(nil).foregroundStyle(.primary)
        } footer: {
            Text("Notifications, mentions, boosts and favorites need permissions your logins didn't have, so this update logged them out.")
        }
    }

    private func accountRow(_ account: SavedAccount) -> some View {
        let count = Unread.shared.count(.notifications, account)
        return NavigationLink(value: AccountRef(id: account.id)) {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("@" + account.username)
                        Text(account.name).font(.app(.caption)).foregroundStyle(.secondary)
                    }
                } icon: {
                    AsyncImage(url: account.avatar.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: {
                        Image(systemName: "person.crop.circle").resizable()
                    }
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                if let count {
                    Spacer(minLength: 8)
                    UnreadCount(count: count)
                }
            }
            .opensMore()
        }
        .accessibilityLabel("Account \(account.handle)")
        .accessibilityValue(count.map { "\($0) unread" } ?? "")
        .swipeActions(edge: .trailing) { logOutButton(account) }
        .contextMenu { logOutButton(account) }
        .accessibilityAction(named: "Log out") { accounts.logOut(account) }
    }

    private func logOutButton(_ account: SavedAccount) -> some View {
        Button("Log Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { accounts.logOut(account) }
    }

    private func logIn(_ host: String) async { loginProblem = await accounts.logIn(host) }

    /// At least one server stays, and at least one that's counted.
    private func canRemove(_ host: String) -> Bool {
        servers.contains { $0 != host && !disabled.contains($0) }
    }

    private func remove(_ host: String) {
        for account in accounts.accounts(on: host) { accounts.logOut(account) }
        servers.removeAll { $0 == host }
        disabled.remove(host)
        platforms[host] = nil
        TrendStore.servers = servers
        TrendStore.disabledServers = disabled
        TrendStore.serverPlatforms = platforms
    }
}
