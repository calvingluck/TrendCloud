import Foundation
import Testing
@testable import TrendsKit

/// Records requests and answers them without a network.
private final class Recorder: URLProtocol {
    nonisolated(unsafe) static var seen: [(String, String?, String)] = []
    nonisolated(unsafe) static var answers: [String: String] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = ""
        if let stream = request.httpBodyStream {
            stream.open(); var buffer = [UInt8](repeating: 0, count: 4096)
            let n = stream.read(&buffer, maxLength: 4096); body = String(decoding: buffer.prefix(max(0, n)), as: UTF8.self)
        }
        let url = request.url!
        Self.seen.append(("\(request.httpMethod!) \(url.path())\(url.query().map { "?" + $0 } ?? "")", request.value(forHTTPHeaderField: "Authorization"), body))
        let answer = Self.answers[url.path()]
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: answer == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((answer ?? "{}").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func actionsSendWhatMastodonExpects() async throws {
    MastodonClient.stub = Recorder.self
    defer { MastodonClient.stub = nil }
    let post = #"{"id":"7","created_at":"2026-12-24T10:00:00.000Z","content":"Hi","reblogs_count":3,"reblogged":true,"favourited":false,"account":{"id":"a","acct":"anna"}}"#
    Recorder.answers = [
        "/api/v1/statuses/7/reblog": #"{"id":"99","created_at":"2026-12-24T11:00:00.000Z","content":"","account":{"id":"me","acct":"me"},"reblog":\#(post)}"#,
        "/api/v1/accounts/a/follow": #"{"id":"a","following":false,"requested":true,"muting":false,"blocking":false}"#,
        "/api/v1/reports": #"{"id":"1"}"#, "/api/v1/statuses/9": post,
        "/api/v1/followed_tags": #"[{"name":"iss","url":"https://demo.example/tags/iss","history":[]}]"#,
        "/api/v1/accounts/relationships": #"[{"id":"a","following":true},{"id":"b","following":false}]"#,
        "/api/v1/accounts/verify_credentials": #"{"id":"me","acct":"me","source":{"privacy":"unlisted","language":null}}"#, "/api/v2/search": #"{"accounts":[],"hashtags":[],"statuses":[\#(post)]}"#]
    func client() -> MastodonClient { MastodonClient(host: "demo.example", token: "secret") }

    let boosted = try await client().act(PostAction.boost, on: "7")
    #expect(boosted.id == "7" && boosted.boostedByMe == true && boosted.favoritedByMe == false && boosted.boosts == 3)
    #expect(try await client().act(AccountAction.follow, on: "a").requested)
    #expect(try await client().find(postAt: "https://b.example/@anna/7")?.id == "7")
    try await client().report(account: "a", post: "7", category: .spam, comment: "a&b", forward: true)
    await #expect(throws: ClientError.self) { try await client().act(PostAction.favorite, on: "8") }
    try await client().deletePost("9")
    #expect(try await client().followedTags() == FollowedTags(["ISS"]))
    #expect(try await client().relationships(with: ["a", "b"]).map(\.following) == [true, false])
    #expect(try await client().postDefaults().visibility == .quiet)

    #expect(Recorder.seen.map(\.0) == [
        "POST /api/v1/statuses/7/reblog", "POST /api/v1/accounts/a/follow",
        "GET /api/v2/search?limit=1&q=https://b.example/@anna/7&resolve=true&type=statuses",
        "POST /api/v1/reports", "POST /api/v1/statuses/8/favourite",
        "DELETE /api/v1/statuses/9", "GET /api/v1/followed_tags?limit=200",
        "GET /api/v1/accounts/relationships?id%5B%5D=a&id%5B%5D=b", "GET /api/v1/accounts/verify_credentials"])
    #expect(Recorder.seen.allSatisfy { $0.1 == "Bearer secret" })
    #expect(Recorder.seen[3].2 == "account_id=a&category=spam&comment=a%26b&forward=true&status_ids%5B%5D=7")
}

@Test func followersOnlyPostsCantBeBoosted() throws {
    func post(_ visibility: String) throws -> Status {
        try MastodonJSON.decoder().decode(Status.self, from: Data(#"{"id":"1","created_at":"2026-12-24T10:00:00.000Z","content":"","visibility":"\#(visibility)","account":{"id":"a","acct":"a"}}"#.utf8))
    }
    #expect(try post("public").canBeBoosted && post("unlisted").canBeBoosted)
    #expect(try !post("private").canBeBoosted && !post("direct").canBeBoosted)
}

@Test func imagesKeepTheirOriginal() {
    func image(_ url: String?, _ preview: String?) -> PostImage? { MediaAttachment(type: "image", url: url, previewURL: preview).image }
    #expect(image("https://a.example/big.jpg", "https://a.example/small.jpg")?.full.lastPathComponent == "big.jpg")
    #expect(image("https://a.example/big.jpg", "https://a.example/small.jpg")?.url.lastPathComponent == "small.jpg")
    #expect(image("http://a.example/big.jpg", "https://a.example/small.jpg")?.full.lastPathComponent == "small.jpg")
    #expect(image(nil, nil) == nil)
}
