import Foundation
import Testing
@testable import TrendsKit

private let list = ServerDirectory(date: .now, servers: [
    DirectoryServer(host: "small.example", about: "Tea and books", languages: ["en"], topics: ["books"], region: "europe", weeklyActive: 40),
    DirectoryServer(host: "mastodon.social", languages: ["en"], topics: ["general"], weeklyActive: 300_000),
    DirectoryServer(host: "troet.cafe", about: "Hallo im Café", languages: ["de"], topics: ["general"], region: "europe", weeklyActive: 5_000, approval: true),
    DirectoryServer(host: "tech.example", languages: ["en", "de"], topics: ["tech", "general"], region: "north_america", weeklyActive: 400, approval: true),
])
private func hosts(_ f: ServerDirectory.Filter) -> [String] { list.matching(f).map(\.host) }

@Test func directoryReadsJoinMastodonAndItsOwnCopy() throws {
    let json = #"{"domain":"Piaille.fr","version":"5.0.4","description":"Un serveur\r\n\r\nfrancophone \r\n","languages":["fr"],"region":"europe","categories":["general"],"proxied_thumbnail":"https://proxy.example/a.png","blurhash":null,"total_users":20538,"last_week_users":7007,"approval_required":true,"language":"fr","category":"general"}"#
    let s = try MastodonJSON.decoder().decode(DirectoryServer.self, from: Data(json.utf8))
    #expect(s.host == "piaille.fr" && s.about == "Un serveur\n\nfrancophone" && s.languages == ["fr"] && s.weeklyActive == 7007 && s.approval && s.size == .large)
    let store = TrendStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: store.directory) }
    try store.save(ServerDirectory(date: Date(timeIntervalSince1970: 1_000_000), servers: [s]))
    let saved = try #require(store.serverDirectory())
    #expect(saved.servers == [s])
    #expect(!saved.isDue(at: saved.date + 6 * 24 * 3600) && saved.isDue(at: saved.date + 7 * 24 * 3600))
    let corrected = try MastodonJSON.decoder().decode(DirectoryServer.self, from: Data(#"{"domain":"b.example","languages":["en"],"language_override":["nl","de"]}"#.utf8))
    #expect(corrected.languages == ["nl", "de"] && s.languages == ["fr"])
    // Missing details don't lose the server.
    #expect(try MastodonJSON.decoder().decode(DirectoryServer.self, from: Data(#"{"domain":"a.example"}"#.utf8)).size == .small)
}

@Test func directoryFiltersAndPutsTheLargestFirst() {
    #expect(hosts(.init()) == ["mastodon.social", "troet.cafe", "tech.example", "small.example"])
    #expect(hosts(.init(languages: ["de"])) == ["troet.cafe", "tech.example"])
    #expect(hosts(.init(languages: ["en"], topic: "general")) == ["mastodon.social", "tech.example"])
    #expect(hosts(.init(size: .medium)) == ["tech.example"] && hosts(.init(region: "europe")) == ["troet.cafe", "small.example"])
    #expect(hosts(.init(openSignUp: true)) == ["mastodon.social", "small.example"] && hosts(.init(openSignUp: false)) == ["troet.cafe", "tech.example"])
    #expect(hosts(.init(search: " cafe ")) == ["troet.cafe"] && hosts(.init(search: "BOOKS")) == ["small.example"] && hosts(.init(search: "zzz")).isEmpty)
    #expect(list.topics.first == "general" && list.regions == ["europe", "north_america"] && list.languages == ["en", "de"])
}

@Test func suggestionsFollowTheLanguageAndTheList() {
    #expect(list.suggestions(languages: ["en"]).map(\.server.host) == ["mastodon.social"])
    #expect(list.suggestions(languages: []).map(\.server.host) == ["mastodon.social", "troet.cafe"])
    #expect(DirectoryServer.topicName("lgbt") == "LGBTQ+" && DirectoryServer.regionName("north_america") == "North America")
}
