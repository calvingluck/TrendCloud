import CryptoKit
import Foundation

/// Logging in to a Mastodon server: the person logs in on the server's own page in a browser sheet,
/// and Trend Cloud only gets a token (OAuth authorization code with PKCE).
public struct MastodonLogin: Sendable {
    /// Only what the app uses or has planned (BR): reading feeds, filters and relationships; replies with
    /// images, boosts, favorites, follows, mutes, blocks and reports.
    public static let scopes = [
        "read:accounts", "read:favourites", "read:filters", "read:follows", "read:notifications", "read:search", "read:statuses",
        "write:blocks", "write:favourites", "write:follows", "write:media", "write:mutes", "write:reports", "write:statuses",
    ].joined(separator: " ")
    public static let callbackScheme = "trendcloud"
    static let redirect = "trendcloud://login"
    static let website = "https://github.com/calvingluck/TrendCloud"

    /// What the server gave this app for this login; needed again to log out.
    public struct AppKeys: Codable, Sendable, Equatable {
        public let id: String
        public let secret: String
        enum CodingKeys: String, CodingKey { case id = "client_id", secret = "client_secret" }
        public init(id: String, secret: String) { self.id = id; self.secret = secret }
    }

    public enum Problem: Error, Equatable {
        case denied            // "Deny" on the server's page
        case badAnswer         // the answer doesn't belong to this login
    }

    public let host: String
    public let keys: AppKeys
    let state: String
    let verifier: String

    init(host: String, keys: AppKeys, state: String, verifier: String) {
        self.host = host; self.keys = keys; self.state = state; self.verifier = verifier
    }

    /// Prepares one login. Registers the app with the server unless it already has `keys`: servers
    /// allow only a few registrations in a row.
    public static func start(host: String, keys known: AppKeys? = nil) async throws -> MastodonLogin {
        if let known { return MastodonLogin(host: host, keys: known, state: random(), verifier: random()) }
        let keys: AppKeys = try await post(host, "/api/v1/apps", [
            "client_name": "Trend Cloud", "redirect_uris": redirect, "scopes": scopes, "website": website])
        return MastodonLogin(host: host, keys: keys, state: random(), verifier: random())
    }

    /// The server's login page.
    public var page: URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = "/oauth/authorize"
        parts.queryItems = [
            .init(name: "response_type", value: "code"), .init(name: "client_id", value: keys.id),
            .init(name: "redirect_uri", value: Self.redirect), .init(name: "scope", value: Self.scopes),
            .init(name: "state", value: state), .init(name: "code_challenge", value: Self.challenge(verifier)),
            .init(name: "code_challenge_method", value: "S256"),
        ]
        return parts.url!
    }

    /// Trades the page's answer for a token.
    public func finish(_ callback: URL) async throws -> String {
        struct Token: Decodable { let access_token: String }
        let token: Token = try await Self.post(host, "/oauth/token", [
            "grant_type": "authorization_code", "code": try code(from: callback), "client_id": keys.id,
            "client_secret": keys.secret, "redirect_uri": Self.redirect, "code_verifier": verifier])
        return token.access_token
    }

    /// Logging out: the server forgets the token.
    public static func revoke(host: String, keys: AppKeys, token: String) async throws {
        struct Empty: Decodable {}
        let _: Empty = try await post(host, "/oauth/revoke",
                                      ["client_id": keys.id, "client_secret": keys.secret, "token": token])
    }

    func code(from callback: URL) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { throw Problem.badAnswer }
        if value("error") != nil { throw Problem.denied }
        guard let code = value("code"), !code.isEmpty else { throw Problem.badAnswer }
        return code
    }

    static func challenge(_ verifier: String) -> String { base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func form(_ fields: [String: String]) -> Data {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return Data(fields.sorted { $0.key < $1.key }
            .map { [$0.key, $0.value].map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }.joined(separator: "=") }
            .joined(separator: "&").utf8)
    }

    private static func post<T: Decodable>(_ host: String, _ path: String, _ fields: [String: String]) async throws -> T {
        guard let url = URL(string: "https://\(host)\(path)") else { throw ClientError.badURL }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = form(fields)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(MastodonClient.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request, delegate: SameHostOnly())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 429 { throw ClientError.rateLimited(retryAfter: nil) }
        guard (200..<300).contains(status) else { throw ClientError.http(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
