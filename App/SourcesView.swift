import AuthenticationServices
import SwiftUI
import TrendsKit

/// The Sources view, next to Cloud and List: each server with its Local timeline and the switch that
/// counts its trends. Each Mastodon server also has its logged-in accounts and "Add account".
struct SourcesView: View {
    @Environment(AppModel.self) private var model
    @State private var servers = TrendStore.servers
    @State private var disabled = TrendStore.disabledServers
    @State private var platforms = TrendStore.serverPlatforms
    private let accounts = AccountStore.shared
    /// The server a login is running for.
    @State private var loggingIn: String?
    @State private var loginProblem: String?
    /// A server with accounts, waiting for "Remove" to be confirmed.
    @State private var removing: String?

    var body: some View {
        List {
            ForEach(servers, id: \.self) { host in
                Section {
                    if (platforms[host] ?? .mastodon) == .mastodon {
                        NavigationLink(value: FeedRef(host: host)) {
                            Label("Local timeline", systemImage: "person.3")
                        }
                        .accessibilityLabel("Local timeline, \(host)")
                        ForEach(accounts.accounts(on: host)) { account in accountRow(account) }
                        Button { Task { await logIn(host) } } label: {
                            Label(loggingIn == host ? "Logging in…" : "Add account", systemImage: "person.badge.plus")
                        }
                        .disabled(loggingIn != nil || accounts.accounts.count >= AccountStore.limit)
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
                        Text(host).font(.headline).textCase(nil).foregroundStyle(.primary)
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
        .onDisappear { Task { await model.refreshIfSettingsChanged() } }
    }

    private func accountRow(_ account: SavedAccount) -> some View {
        NavigationLink(value: FeedRef(host: account.host, account: account.id)) {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text("@" + account.username)
                    Text("Home feed").font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                AsyncImage(url: account.avatar.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: {
                    Image(systemName: "person.crop.circle").resizable()
                }
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .accessibilityLabel("Home feed, \(account.handle)")
        .swipeActions(edge: .trailing) { logOutButton(account) }
        .contextMenu { logOutButton(account) }
        .accessibilityAction(named: "Log out") { accounts.logOut(account) }
    }

    private func logOutButton(_ account: SavedAccount) -> some View {
        Button("Log Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { accounts.logOut(account) }
    }

    /// Opens the server's own login page; the password never reaches Trend Cloud. A private browser
    /// session, so a second account on the same server can log in too.
    private func logIn(_ host: String) async {
        guard loggingIn == nil else { return }
        loggingIn = host
        defer { loggingIn = nil }
        do {
            let login = try await accounts.startLogin(host)
            let callback = try await LoginSheet.open(login.page, scheme: MastodonLogin.callbackScheme)
            let account = try await accounts.add(login, callback: callback)
            AccessibilityNotification.Announcement("Logged in as \(account.handle)").post()
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
        } catch is CancellationError {
        } catch MastodonLogin.Problem.denied {
        } catch ClientError.rateLimited {
            loginProblem = "\(host) allows only a few login attempts in a row. Try again in 10 minutes."
        } catch AccountStore.LoginError.keychain {
            loginProblem = "This device's Keychain didn't save the login."
        } catch {
            #if DEBUG
            print("login failed:", error)
            #endif
            loginProblem = "\(host) didn't finish the login. Try again in a few minutes."
        }
    }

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
