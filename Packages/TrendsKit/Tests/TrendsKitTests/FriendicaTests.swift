import Foundation
import Testing
@testable import TrendsKit

private let now = Date(timeIntervalSince1970: 1_798_220_289)
/// As Friendica sends it: one entry dated now, for the last 24 hours.
private func rolling(_ n: Int) -> [TrendDay] { [TrendDay(day: now, uses: n, accounts: n)] }

private func post(_ extra: String) throws -> Status {
    try MastodonJSON.decoder().decode(Status.self, from: Data(#"{"id":"1","created_at":"2026-12-25T18:58:25.000Z","content":"Text","language":"en","account":{"id":"a","acct":"anna"},\#(extra)}"#.utf8))
}

@Test func friendicaTitlesArentContentWarnings() throws {
    let titled = try post(#""sensitive":false,"spoiler_text":"My garden","friendica":{"title":"My garden","platform":"Friendica"}"#)
    #expect(titled.title == "My garden" && titled.spoilerText.isEmpty && WordCounter(languages: ["en"]).skipReason(titled) == nil)
    // Real warnings stay: marked sensitive, not the title, or not from Friendica at all.
    let marked = try post(#""sensitive":true,"spoiler_text":"Food","friendica":{"title":"Food"}"#)
    let other = try post(#""sensitive":false,"spoiler_text":"Food","friendica":{"title":""}"#)
    let mastodon = try post(#""sensitive":false,"spoiler_text":"Food""#)
    for s in [marked, other, mastodon] { #expect(s.title == nil && s.spoilerText == "Food") }
    #expect(try post(#""spoiler_text":"","friendica":{"title":""}"#).title == nil)
}

@Test func friendicaHashtagsCountInFullForADay() {
    let tags = ["friendica.example": [TrendTag(name: "christmas", url: "", history: rolling(480)), TrendTag(name: "Gaza", url: "", history: rolling(60))]]
    let day = TrendMerger().mergeTags(tags, now: now.addingTimeInterval(1800))   // read half an hour ago
    #expect(day.first { $0.key == "christmas" }?.accounts == 480 && day.first { $0.key == "gaza" }?.accounts == 60)
    #expect(day.allSatisfy { $0.growth == nil })   // no earlier days, no arrow
}

@Test func friendicaHeadlinesAreOneSourceWithoutAccounts() throws {
    func link(_ title: String, _ n: Int) -> TrendLink { TrendLink(url: "https://news.example/\(n)", title: title, history: rolling(n)) }
    let both = "Netflix opens a studio in Winnipeg"
    let friendica = Friendica.headlines(["a.example": [link(both, 40), link("Trump visits Oslo", 90)], "b.example": [link(both, 70), link("Shared on Mastodon", 5)]],
                                        known: ["Shared on Mastodon"])
    #expect(friendica.map(\.title) == ["Trump visits Oslo", both] && friendica.map(Friendica.people) == [90, 70])
    let words = TrendMerger().mergeLinkWords(["m.example": [link("Congress overrides Trump again", 30)]], friendica: friendica, counter: WordCounter(languages: ["en"]), now: now)
    let trump = try #require(words.first { $0.key == "trump" }), winnipeg = try #require(words.first { $0.key == "winnipeg" })
    #expect(trump.accounts == 30 && trump.servers == ["m.example"] && trump.friendicaPosts == 1 && trump.weight == 31)
    #expect(winnipeg.accounts == 0 && winnipeg.servers.isEmpty && winnipeg.friendicaPosts == 1)
    var item = TrendSnapshot.Item(key: "winnipeg", kind: .word, name: "Winnipeg", score: 1, accounts: 0, servers: 0)
    item.friendicaPosts = 2
    #expect(CloudSpeech().summary(item) == "2 Friendica headlines" && item.weight == 2)
}
