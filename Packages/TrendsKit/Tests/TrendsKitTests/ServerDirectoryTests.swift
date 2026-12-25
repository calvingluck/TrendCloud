import Foundation
import Testing
@testable import TrendsKit

private let list = ServerDirectory(date: .now, servers: [
    DirectoryServer(host: "small.example", about: "Tea and books", languages: ["en"], topics: ["books"], region: "europe", monthlyActive: 40),
    DirectoryServer(host: "mastodon.social", languages: ["en"], topics: ["general"], monthlyActive: 300_000),
    DirectoryServer(host: "troet.cafe", about: "Hallo im Café", languages: ["de"], topics: ["general"], region: "europe", monthlyActive: 5_000, approval: true),
    DirectoryServer(host: "tech.example", languages: ["en", "de"], topics: ["tech", "general"], region: "north_america", monthlyActive: 400, approval: true),
])
private func hosts(_ f: ServerDirectory.Filter) -> [String] { list.matching(f).map(\.host) }

@Test func directoryReadsJoinMastodonAndItsOwnCopy() throws {
    let json = #"{"domain":"Piaille.fr","version":"5.0.4","description":"Un serveur\r\n\r\nfrancophone \r\n","languages":["fr"],"region":"europe","categories":["general"],"proxied_thumbnail":"https://proxy.example/a.png","blurhash":null,"total_users":20538,"last_week_users":7007,"approval_required":true,"language":"fr","category":"general"}"#
    let s = try MastodonJSON.decoder().decode(DirectoryServer.self, from: Data(json.utf8))
    #expect(s.host == "piaille.fr" && s.about == "Un serveur\n\nfrancophone" && s.languages == ["fr"] && s.monthlyActive == 7007 && s.approval && s.size == .large)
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

@Test func searchFindsWordBeginningsInAnyOrder() {
    let radio = ServerDirectory(date: .now, servers: [
        DirectoryServer(host: "mastodon.radio", about: "A space for the Amateur (Ham) Radio community", monthlyActive: 755),
        DirectoryServer(host: "mastodon.hams.social", about: "A home on the Fediverse for Amateur Radio operators.", monthlyActive: 116, closed: true, listed: false),
        DirectoryServer(host: "birmingham.example", about: "For champions", topics: ["regional"], monthlyActive: 90),
        DirectoryServer(host: "myphotos.example", about: "Pictures", topics: ["art"], monthlyActive: 80, title: "Snapshots"),
        DirectoryServer(host: "nippon.example", about: "日本の写真サーバー", languages: ["ja"], monthlyActive: 70)])
    func hosts(_ text: String) -> [String] { radio.matching(.init(search: text)).map(\.host) }
    for word in ["ham", "radio", "Amateur", "radio amateur", "  RADIO, ham"] { #expect(hosts(word) == ["mastodon.radio", "mastodon.hams.social"], "\(word)") }
    #expect(hosts("mastodon.radio") .first == "mastodon.radio" && hosts("ingham").first == "birmingham.example" && hosts("amp").isEmpty)
    #expect(hosts("photo") == ["myphotos.example"] && hosts("snap") == ["myphotos.example"] && hosts("region") == ["birmingham.example"] && hosts("写真") == ["nippon.example"])
    #expect(hosts("  .").count == 5)
    // Closed servers are neither "join right away" nor "need approval".
    #expect(!radio.matching(.init(openSignUp: true)).contains { $0.closed } && !radio.matching(.init(openSignUp: false)).contains { $0.closed })
    let narrow = ServerDirectory.Filter(languages: ["ja"], search: "radio")
    #expect(radio.matching(narrow).isEmpty && radio.matching(narrow.searchOnly).count == 2)
}

@Test func ownListJoinsWithoutRepeats() throws {
    let json = #"{"date":"2026-12-25","credit":"x","servers":[{"domain":"Hams.example","title":"Hams","description":"Radio","languages":["en"],"last_week_users":116,"total_users":840,"approval_required":false,"closed":true},{"broken":1},{"domain":"small.example","description":"again"}]}"#
    let own = try MastodonJSON.decoder().decode(ServerDirectory.OwnList.self, from: Data(json.utf8)).servers
    #expect(own.map(\.host) == ["hams.example", "small.example"] && own[0].closed && own[0].title == "Hams" && own.allSatisfy { !$0.listed })
    let all = ServerDirectory.merged(list.servers, own)
    #expect(all.count == list.servers.count + 1 && all.first { $0.host == "small.example" }?.listed == true)
    // Kept when saved and read again.
    let again = try JSONDecoder().decode(ServerDirectory.self, from: JSONEncoder().encode(ServerDirectory(date: .now, servers: all, complete: false)))
    #expect(again.servers == all && again.isDue(at: again.date + 25 * 3600) && !again.isDue(at: again.date + 3600))
    // A list saved before CK is read again at once.
    #expect(ServerDirectory(date: .now, servers: all, complete: nil).isDue())
}

@Test func blocksOfTheReadersSources() throws {
    let json = #"[{"domain":"spam.example","digest":"\#(ServerBlocks.digest("spam.example"))","severity":"suspend","comment":" Unmanaged spam "},{"domain":"l***.example","digest":"\#(ServerBlocks.digest("loud.example"))","severity":"silence","comment":""}]"#
    let now = Date.now
    var blocks = ServerBlocks()
    #expect(blocks.isDue("a.example"))
    blocks.lists["a.example"] = ServerBlocks.list(try JSONDecoder().decode([ServerBlocks.Entry].self, from: Data(json.utf8)), now: now)
    blocks.lists["b.example"] = .init(date: now, blocks: nil)
    let spam = try #require(blocks.block(of: "social.Spam.example", by: "a.example")), loud = try #require(blocks.block(of: "loud.example", by: "a.example"))
    #expect(ServerBlocks.line("a.example", spam) == "a.example has blocked this server. Its reason: “Unmanaged spam”")
    #expect(ServerBlocks.line("a.example", loud) == "a.example keeps this server's posts out of its public timelines. It gives no reason.")
    #expect(blocks.block(of: "notspam.example", by: "a.example") == nil && blocks.block(of: "spam.example", by: "b.example") == nil)
    #expect(!blocks.isDue("a.example", now: now + 3600) && blocks.isDue("a.example", now: now + 8 * 24 * 3600))
    // The published digests are of the plain address (mastodon.social's list, 2026-12-25).
    #expect(ServerBlocks.digest("ac.akirin.xyz") == "5eb73fede7eaa19e7ad756c30783e858acffea6ff0afb574fde9c351922c62bb")
    let own = #"{"domain":"spam.example","blocked_by":{"mastodon.social":{"severity":"suspend","reason":"Spam"}}}"#
    #expect(try JSONDecoder().decode(DirectoryServer.self, from: Data(own.utf8)).blockedBy == ["mastodon.social": .init(severity: "suspend", reason: "Spam")])
}

@Test func leftOutTagsAreListed() {
    let found = TrendSnapshot.LeftOutTag.find(["b.example": [("nsfw", 5), ("cats", 90)], "a.example": [("NSFW", 13), ("noai", 2)]])
    #expect(found.map(\.id) == ["nsfw", "noai"] && found[0].accounts == 18 && found[0].servers == ["a.example", "b.example"])
    #expect(CloudSpeech.leftOut(1) == "1 adult or opt-out tag left out" && MisskeyClient.blockList.count == 19)
    // Four are left out whatever the setting (CM).
    #expect(MisskeyClient.alwaysLeftOut.isSubset(of: MisskeyClient.adultTags) && TrendRefresher(servers: [], counter: WordCounter()).blockedTags == ["loli", "lolicon", "shota", "cub"])
}

@Test func aServersOwnCapitalsBeatAGuess() throws {
    // Decoded, as guesses come from the system's dictionaries.
    let empty = try JSONSerialization.jsonObject(with: JSONEncoder().encode(HashtagCasing())) as! [String: Any]
    let data = try JSONSerialization.data(withJSONObject: empty.merging(["guesses": ["riverwalk": "Riverwalk", "silentsunday": "SilentSunday"]]) { $1 })
    let casing = try JSONDecoder().decode(HashtagCasing.self, from: data)
    #expect(casing.display("RiverWalk", fallback: "RiverWalk") == "RiverWalk" && casing.display("riverwalk", fallback: "riverwalk") == "Riverwalk")
    #expect(casing.display("Silentsunday", fallback: "Silentsunday") == "SilentSunday")
}
