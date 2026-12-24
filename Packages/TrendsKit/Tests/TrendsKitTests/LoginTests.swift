import Foundation
import Testing
@testable import TrendsKit

private let login = MastodonLogin(host: "gluck.example", keys: .init(id: "app", secret: "s"), state: "st", verifier: "v")

@Test func pkceMatchesTheStandardsExample() {   // RFC 7636, appendix B
    #expect(MastodonLogin.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    #expect(MastodonLogin.random().count == 43 && MastodonLogin.random() != MastodonLogin.random())
}

@Test func loginPageAsksOnlyForWhatTheAppUses() {
    let items = URLComponents(url: login.page, resolvingAgainstBaseURL: false)!.queryItems!
    #expect(login.page.host() == "gluck.example" && login.page.path() == "/oauth/authorize")
    #expect(items.first { $0.name == "code_challenge_method" }?.value == "S256")
    let scopes = items.first { $0.name == "scope" }!.value!.split(separator: " ")
    #expect(!scopes.contains("read") && !scopes.contains("write") && !scopes.contains("write:accounts"))
}

@Test func onlyThisLoginsAnswerIsTaken() throws {
    #expect(try login.code(from: URL(string: "trendcloud://login?code=abc&state=st")!) == "abc")
    #expect(throws: MastodonLogin.Problem.badAnswer) { try login.code(from: URL(string: "trendcloud://login?code=abc&state=other")!) }
    #expect(throws: MastodonLogin.Problem.badAnswer) { try login.code(from: URL(string: "trendcloud://login?code=abc")!) }
    #expect(throws: MastodonLogin.Problem.denied) { try login.code(from: URL(string: "trendcloud://login?error=access_denied&state=st")!) }
}

@Test func formFieldsAreEscaped() {
    #expect(String(decoding: MastodonLogin.form(["b": "x&y=z +", "a": "é"]), as: UTF8.self) == "a=%C3%A9&b=x%26y%3Dz%20%2B")
}

private func home(_ json: String) throws -> [Status] {
    try MastodonJSON.decoder().decode([Status].self, from: Data(json.utf8))
}

@Test func boostsShowTheBoostedPostWithItsReplies() throws {
    let posts = try home(#"""
    [{"id":"50","created_at":"2026-12-24T10:00:00.000Z","content":"","account":{"id":"b","acct":"ben","display_name":"Ben"},
      "reblog":{"id":"7","created_at":"2026-12-20T10:00:00.000Z","content":"<p>Hi</p>","replies_count":1,"account":{"id":"a","acct":"anna"}}}]
    """#)
    #expect(posts[0].isBoost && posts[0].shown.previewText == "Hi" && !posts[0].shown.isBoost)
    let reply = Status(id: "8", createdAt: .now, language: nil, content: "", account: Account(id: "c", acct: "c"),
                       inReplyToAccountID: "a", inReplyToID: "7")
    let entries = FeedThreads.entries(posts, loaded: ["7": [reply]], order: .newestFirst)
    #expect(entries.map(\.id) == ["50"] && entries[0].replies.map(\.id) == ["8"])
}

@Test func serverFiltersApplyWhereTheyAreSet() throws {
    func post(_ action: String) -> String {
        #"{"id":"1","created_at":"2026-12-24T10:00:00.000Z","content":"","account":{"id":"a","acct":"a"},"filtered":[{"filter":{"id":"1","title":"Spoilers","context":["home"],"filter_action":"\#(action)"},"keyword_matches":["x"]}]}"#
    }
    let posts = try home("[\(post("hide")),\(post("warn"))]")
    #expect(posts[0].isHidden(in: "home") && !posts[0].isHidden(in: "public"))
    #expect(!posts[1].isHidden(in: "home") && posts[1].warnings(in: "home") == ["Spoilers"] && posts[1].warnings(in: "thread").isEmpty)
}
