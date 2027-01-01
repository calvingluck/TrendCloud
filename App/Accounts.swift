import AuthenticationServices
import Foundation
import Observation
import Security
import SwiftUI
import TrendsKit

/// A logged-in account. Its token is in the Keychain, not here.
struct SavedAccount: Codable, Identifiable, Hashable {
    var host: String
    var userID: String
    var username: String
    var name: String
    var avatar: String?

    /// "calvin@gluck.cc"
    var id: String { username + "@" + host }
    var handle: String { "@" + id }
}

/// The logged-in accounts (up to 10), on this device only. Tokens are kept in the Keychain and sent
/// only to their own server; logging out makes the server forget them.
@Observable final class AccountStore {
    static let shared = AccountStore()
    static let limit = 10
    private static let listKey = "accounts"

    private(set) var accounts: [SavedAccount]
    @ObservationIgnored private var secrets: [String: Secret] = [:]

    private struct Secret: Codable { var token: String; var keys: MastodonLogin.AppKeys }

    enum LoginError: Error { case keychain(OSStatus) }

    /// Debug builds: `-demo YES` uses a pretend server and accounts (DemoServer).
    static let isDemo: Bool = {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "demo") == "YES"
        #else
        return false
        #endif
    }()

    private init() {
        defaultID = UserDefaults.standard.string(forKey: Self.defaultKey)
        #if DEBUG
        if Self.isDemo {
            MastodonClient.stub = DemoServer.self
            URLProtocol.registerClass(DemoServer.self)   // images, through URLSession.shared
            accounts = DemoServer.accounts
            for a in accounts { secrets[a.id] = Secret(token: "demo-" + a.username, keys: .init(id: "", secret: "")) }
            return
        }
        #endif
        let data = UserDefaults.standard.data(forKey: Self.listKey)
        accounts = data.flatMap { try? JSONDecoder().decode([SavedAccount].self, from: $0) } ?? []
    }

    func accounts(on host: String) -> [SavedAccount] { accounts.filter { $0.host == host } }

    /// The account to read a server with: the given one, the default if it's there, or the first one there.
    func reader(host: String, account: String?) -> SavedAccount? {
        let there = accounts(on: host)
        return there.first { $0.id == account } ?? there.first { $0.id == defaultID } ?? there.first
    }

    private static let defaultKey = "defaultAccount"
    /// Settings › Accounts: used on servers without an account (BJ); the first one until chosen.
    var defaultID: String? { didSet { UserDefaults.standard.set(defaultID, forKey: Self.defaultKey) } }
    var defaultAccount: SavedAccount? { accounts.first { $0.id == defaultID } ?? accounts.first }

    /// The logged-in account that wrote a post, if one did.
    func author(of post: ListedPost) -> SavedAccount? {
        accounts.first { $0.handle.caseInsensitiveCompare(post.author) == .orderedSame }
    }

    /// Who boosts, follows and so on for this post: the account it was read with, one on its server,
    /// else the default account.
    func acting(for post: ListedPost) -> SavedAccount? { reader(host: post.server, account: post.account) ?? defaultAccount }
    func acting(for person: Person) -> SavedAccount? { reader(host: person.server, account: person.account) ?? defaultAccount }

    /// The server a login is running for.
    private(set) var loggingIn: String?

    /// Opens the server's own login page; the password never reaches Trend Cloud. Returns what went
    /// wrong, or nil (also when the person cancelled).
    func logIn(_ host: String) async -> String? {
        guard loggingIn == nil, accounts.count < Self.limit else { return nil }
        loggingIn = host
        defer { loggingIn = nil }
        do {
            let login = try await startLogin(host)
            let callback = try await LoginSheet.open(login.page, scheme: MastodonLogin.callbackScheme)
            let account = try await add(login, callback: callback)
            AccessibilityNotification.Announcement("Logged in as \(account.handle)").post()
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
        } catch is CancellationError {
        } catch MastodonLogin.Problem.denied {
        } catch ClientError.rateLimited {
            return "\(host) allows only a few login attempts in a row. Try again in 10 minutes."
        } catch LoginError.keychain {
            return "This device's Keychain didn't save the login."
        } catch {
            #if DEBUG
            print("login failed:", error)
            #endif
            return "\(host) didn't finish the login. Try again in a few minutes."
        }
        return nil
    }

    /// For the widget's copy.
    func token(of account: SavedAccount) -> String? { secret(account.id)?.token }

    func client(host: String, account: String?, timeout: TimeInterval = 20) -> MastodonClient {
        let token = reader(host: host, account: account).flatMap { secret($0.id)?.token }
        return MastodonClient(host: host, token: token, timeout: timeout)
    }

    /// This launch's registrations by server, so trying a login again doesn't register again.
    @ObservationIgnored private var registrations: [String: MastodonLogin.AppKeys] = [:]

    func startLogin(_ host: String) async throws -> MastodonLogin {
        let login = try await MastodonLogin.start(host: host, keys: registrations[host])
        registrations[host] = login.keys
        return login
    }

    /// Finishes a login: gets the token, asks whose it is, and saves both.
    @discardableResult func add(_ login: MastodonLogin, callback: URL) async throws -> SavedAccount {
        let token: String
        do { token = try await login.finish(callback) } catch let error as ClientError {
            registrations[login.host] = nil   // the server may have dropped it: register again next time
            throw error
        }
        let me = try await MastodonClient(host: login.host, token: token, timeout: 20).verifyCredentials()
        let account = SavedAccount(host: login.host, userID: me.id, username: me.acct, name: me.name, avatar: me.avatar)
        // Logging in again replaces the old token.
        if let old = secret(account.id) {
            try? await MastodonLogin.revoke(host: login.host, keys: old.keys, token: old.token)
        }
        try save(Secret(token: token, keys: login.keys), for: account.id)
        if let i = accounts.firstIndex(where: { $0.id == account.id }) { accounts[i] = account } else { accounts.append(account) }
        saveList()
        forgetOldLogins(account.id)
        Task { await Alerts.shared.start() }
        return account
    }

    func logOut(_ account: SavedAccount) {
        let old = secret(account.id)
        accounts.removeAll { $0.id == account.id }
        saveList()
        secrets[account.id] = nil
        SecItemDelete(Self.query(account.id) as CFDictionary)
        PostStates.shared.forget(account: account.id)
        Unread.shared.forget(account)
        if defaultID == account.id { defaultID = nil }
        FeedPositions.shared.forget(FeedRef(host: account.host, account: account.id))
        if let old { Task { try? await MastodonLogin.revoke(host: account.host, keys: old.keys, token: old.token) } }
    }

    private func saveList() {
        guard !Self.isDemo else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: Self.listKey)
    }

    // MARK: Logins without the newer permissions

    /// 2: reads notifications and favorites (2026-12-27).
    private static let loginVersion = 2
    private static let againKey = "logInAgain"
    /// Accounts an update logged out, until they're logged in again ("calvin@gluck.cc").
    private(set) var toLogInAgain = UserDefaults.standard.stringArray(forKey: "logInAgain") ?? []

    /// At launch, once: logs out accounts whose login is older than the permissions the app needs now (CQ). Their
    /// reading positions, and the people they muted or blocked, stay for the next login.
    func endOldLogins() {
        let store = UserDefaults.standard
        guard !Self.isDemo, store.integer(forKey: "loginVersion") < Self.loginVersion else { return }
        toLogInAgain = accounts.map(\.id)
        store.set(toLogInAgain, forKey: Self.againKey)
        let old = accounts
        accounts = []
        saveList()
        for account in old {
            if let secret = secret(account.id) {
                Task { try? await MastodonLogin.revoke(host: account.host, keys: secret.keys, token: secret.token) }
            }
            secrets[account.id] = nil
            SecItemDelete(Self.query(account.id) as CFDictionary)
        }
        store.set(Self.loginVersion, forKey: "loginVersion")
    }

    func forgetOldLogins(_ id: String? = nil) {
        toLogInAgain.removeAll { id == nil || $0 == id }
        UserDefaults.standard.set(toLogInAgain, forKey: Self.againKey)
    }

    // MARK: Keychain

    private static func query(_ id: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "cc.gluck.trendcloud.accounts", kSecAttrAccount: id]
    }

    private func secret(_ id: String) -> Secret? {
        if let known = secrets[id] { return known }
        var query = Self.query(id), found: CFTypeRef?
        query[kSecReturnData] = true
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data,
              let secret = try? JSONDecoder().decode(Secret.self, from: data) else { return nil }
        secrets[id] = secret
        return secret
    }

    private func save(_ secret: Secret, for id: String) throws {
        var item = Self.query(id)
        SecItemDelete(item as CFDictionary)
        item[kSecValueData] = try JSONEncoder().encode(secret)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw LoginError.keychain(status) }
        secrets[id] = secret
    }
}
