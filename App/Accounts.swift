import Foundation
import Observation
import Security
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

    private init() {
        let data = UserDefaults.standard.data(forKey: Self.listKey)
        accounts = data.flatMap { try? JSONDecoder().decode([SavedAccount].self, from: $0) } ?? []
    }

    func accounts(on host: String) -> [SavedAccount] { accounts.filter { $0.host == host } }

    /// The account to read a server with: the given one, or the first one there.
    func reader(host: String, account: String?) -> SavedAccount? {
        let there = accounts(on: host)
        return there.first { $0.id == account } ?? there.first
    }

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
        return account
    }

    func logOut(_ account: SavedAccount) {
        let old = secret(account.id)
        accounts.removeAll { $0.id == account.id }
        saveList()
        secrets[account.id] = nil
        SecItemDelete(Self.query(account.id) as CFDictionary)
        FeedPosition.forget(FeedRef(host: account.host, account: account.id))
        if let old { Task { try? await MastodonLogin.revoke(host: account.host, keys: old.keys, token: old.token) } }
    }

    private func saveList() {
        UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: Self.listKey)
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
