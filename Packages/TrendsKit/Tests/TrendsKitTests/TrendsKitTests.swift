import Foundation
import Testing
@testable import TrendsKit

private let midnight = Date(timeIntervalSince1970: 1_796_515_200) // 2026-12-06 00:00 UTC

private func history(_ accounts: [Int]) -> [TrendDay] {
    accounts.enumerated().map { i, a in TrendDay(day: midnight.addingTimeInterval(-86_400 * Double(i)), uses: a, accounts: a) }
}

@Test func blendCountsPartOfYesterday() {
    let h = history([10, 20])
    #expect(Blend.accounts(h, now: midnight) == 30)                              // whole of yesterday
    #expect(Blend.accounts(h, now: midnight.addingTimeInterval(43_200)) == 20)   // half of yesterday
    #expect(Blend.accounts(h, now: midnight.addingTimeInterval(86_400)) == 10)
}

@Test func directionComparesWithEarlierDays() {
    let noon = midnight.addingTimeInterval(43_200)
    #expect(Blend.direction(history([20, 20, 2, 2, 2]), now: noon) == .rising)
    #expect(Blend.direction(history([1, 2, 20, 20, 20]), now: noon) == .falling)
    #expect(Blend.direction(history([5, 10, 10, 10]), now: noon) == .steady)
}

@Test func mergeScoresServersPlusShareAndIgnoresCase() {
    let now = midnight.addingTimeInterval(86_400)   // today only
    let a = [TrendTag(name: "Election", url: "", history: history([10])),
             TrendTag(name: "cats", url: "", history: history([5]))]
    let b = [TrendTag(name: "election", url: "", history: history([4])),
             TrendTag(name: "Election", url: "", history: history([0]))]
    let items = TrendMerger().mergeTags(["a": a, "b": b], now: now)
    #expect(items.map(\.key) == ["election", "cats"])
    #expect(items[0].score == 4)          // (1 + 10/10) + (1 + 4/4)
    #expect(items[0].servers == ["a", "b"])
    #expect(items[1].score == 1.5)        // 1 + 5/10
}

@Test func linkTitleWordsCollectBothSchumerHeadlines() {
    let now = midnight.addingTimeInterval(86_400)
    let links = [
        TrendLink(url: "1", title: "Chuck Schumer won't seek reelection in 2028", history: history([8])),
        TrendLink(url: "2", title: "New York Senator Chuck Schumer says he will retire in 2028", history: history([4])),
        TrendLink(url: "3", title: "Schumer allies react", history: history([2])),
    ]
    let items = TrendMerger().mergeLinkWords(["s": links], counter: WordCounter(languages: ["en"]), now: now)
    let phrase = items.first { $0.key == "chuck schumer" }
    #expect(phrase?.display == "Chuck Schumer")
    #expect(phrase?.linkTitles.count == 2)
    #expect(!items.contains { $0.key == "chuck" })          // folded into the phrase
    let schumer = items.first { $0.key == "schumer" }       // 1 of 3 uses outside the phrase: stays
    #expect(schumer?.linkTitles.count == 3)
    #expect(!items.contains { $0.key == "2028" || $0.key == "will" || $0.key == "in" })
}

@Test func phrasesFromPostsNeedThreeAccountsAndAbsorbWords() {
    func post(_ id: String, _ account: String, _ text: String) -> Status {
        Status(id: id, createdAt: midnight, language: "en", content: "<p>\(text)</p>", account: Account(id: account, acct: account))
    }
    let posts = [
        post("1", "a", "Climate change hits farms"), post("2", "b", "More climate change news"),
        post("3", "c", "Climate change again"), post("4", "d", "Change of plans"),
        post("5", "e", "Garden party, rain"),
    ]
    let ranked = WordCounter(languages: ["en"]).count(posts).ranked()
    let keys = ranked.map(\.key)
    #expect(keys.contains("climate change"))
    #expect(!keys.contains("climate"))                      // 3 of 3 inside the phrase
    #expect(keys.contains("change"))                        // 3 of 4: stays
    #expect(!keys.contains("party rain"))                   // the comma breaks the pair
    #expect(ranked.first { $0.key == "climate change" }?.absorbs == ["climate"])
}

@Test func plainTextDropsLinksMentionsAndHashtags() {
    let html = #"<p>Big <a href="https://x.y/tags/storm" class="mention hashtag">#<span>storm</span></a> &amp; waves <span class="h-card"><a href="https://x.y/@bob" class="u-url mention">@<span>bob</span></a></span><br>see <a href="https://news.example/a">news.example/a</a></p>"#
    let text = WordCounter.plainText(html)
    #expect(!text.contains("storm"))
    #expect(!text.contains("bob"))
    #expect(!text.contains("news"))
    #expect(text.contains("Big") && text.contains("& waves"))
}

@Test func countsEachWordOncePerAccountAndSkipsByRules() {
    let alice = Account(id: "1", acct: "alice")
    let posts = [
        Status(id: "1", createdAt: midnight, language: "en", content: "<p>Waves waves everywhere</p>", account: alice),
        Status(id: "2", createdAt: midnight, language: "en", content: "<p>More waves today</p>", account: alice),
        Status(id: "3", createdAt: midnight, language: "en", content: "<p>Big wave</p>", account: Account(id: "2", acct: "bob")),
        Status(id: "4", createdAt: midnight, language: "en", content: "<p>Hidden waves</p>", spoilerText: "cw", account: alice),
        Status(id: "5", createdAt: midnight, language: "de", content: "<p>Wellen</p>", account: alice),
        Status(id: "6", createdAt: midnight, language: "en", content: "<p>Bot waves</p>", account: Account(id: "3", acct: "b", bot: true)),
    ]
    let r = WordCounter(languages: ["en"]).count(posts)
    #expect(r.accounts["wave"]?.count == 2)
    #expect(r.skipped == ["content warning": 1, "other language": 1, "bot": 1])
}

@Test func decodesMastodonTrendJSON() throws {
    let json = #"[{"name":"Storm","url":"https://x/tags/storm","history":[{"day":"1796515200","uses":"12","accounts":"9"}]}]"#
    let tags = try MastodonJSON.decoder().decode([TrendTag].self, from: Data(json.utf8))
    #expect(tags[0].history[0].accounts == 9)
    #expect(tags[0].history[0].day == midnight)
}

@Test func notIndexableCountsButIsNotListedByDefault() {
    let quiet = Account(id: "9", acct: "q", indexable: false)
    let post = Status(id: "1", createdAt: midnight, language: "en", content: "<p>Storm surge</p>",
                      url: "https://x/@q/1", account: quiet)
    let hidden = WordCounter(languages: ["en"]).count([post])
    #expect(hidden.accounts["storm"]?.count == 1)
    #expect(hidden.statusesPerWord["storm"] == nil)
    #expect(hidden.notListed == 1)
    let listed = WordCounter(languages: ["en"], listNonIndexable: true).count([post])
    #expect(listed.statusesPerWord["storm"] == ["https://x/@q/1"])
}

@Test func headlineWordsKeepNamesAndRepeatedNounsOnly() {
    let now = midnight.addingTimeInterval(86_400)
    let links = [
        TrendLink(url: "1", title: "ANALYSIS | Allowing SpaceX to put 1 million satellites in orbit | CBC News", history: history([20])),
        TrendLink(url: "2", title: "Astronomers fear the SpaceX satellite plan", providerName: "Example Times", history: history([5])),
        TrendLink(url: "3", title: "Schumer will retire at the end of a half century", history: history([30])),
    ]
    let keys = Set(TrendMerger().mergeLinkWords(["s": links], counter: WordCounter(languages: ["en"]), now: now).map(\.key))
    #expect(keys.contains("satellite"))      // noun in 2 headlines of the same story (both name SpaceX)
    #expect(keys.contains("spacex") && keys.contains("schumer"))
    #expect(!keys.contains("century") && !keys.contains("retire") && !keys.contains("analysis"))
    #expect(!keys.contains("cbc") && !keys.contains("news"))
}

@Test func feedRateFromOnePage() {
    let a = Account(id: "1", acct: "a")
    let posts = (0..<5).map { i in
        Status(id: "\(i)", createdAt: midnight.addingTimeInterval(-900 * Double(i)), language: "en", content: "<p>x</p>", account: a)
    }
    let rate = FeedRate(posts: posts, now: midnight.addingTimeInterval(1800), counter: WordCounter(languages: ["en"]))
    #expect(rate.spanHours == 1)
    #expect(rate.postsPerHour == 4)          // 4 gaps of 15 min in 1 h
    #expect(rate.newestAgeHours == 0.5)
}

@Test func arrivalComesFromSnowflakeID() {
    let ms = UInt64(midnight.timeIntervalSince1970 * 1000)
    let late = Status(id: "\(ms << 16 | 7)", createdAt: midnight.addingTimeInterval(-86_400 * 4), language: "en",
                      content: "", account: Account(id: "1", acct: "a"))
    #expect(FeedRate.arrival(late) == midnight)
    let plain = Status(id: "42", createdAt: midnight, language: "en", content: "", account: Account(id: "1", acct: "a"))
    #expect(FeedRate.arrival(plain) == midnight)
}

@Test func hashtagAndMatchingWordBecomeOneEntry() {
    let tag = CloudItem(key: "netanyahu", display: "Netanyahu", kind: .hashtag, score: 2, accounts: 19,
                        servers: ["a"], direction: .rising, linkTitles: [])
    let word = CloudItem(key: "netanyahu", display: "Netanyahu", kind: .word, score: 1.2, accounts: 9,
                         servers: ["b"], direction: .steady, linkTitles: ["Eisenkot says…"])
    let merged = TrendMerger().combine([tag], [word])
    #expect(merged.count == 1)
    #expect(merged[0].kind == .hashtag && merged[0].score == 3.2 && merged[0].accounts == 28)
    #expect(merged[0].servers == ["a", "b"] && merged[0].linkTitles == ["Eisenkot says…"])
}

@Test func phraseMatchesHashtagWithoutSpace() {
    let tag = CloudItem(key: "chuckschumer", display: "ChuckSchumer", kind: .hashtag, score: 2, accounts: 27,
                        servers: ["a"], direction: .rising, linkTitles: [])
    let phrase = CloudItem(key: "chuck schumer", display: "Chuck Schumer", kind: .word, score: 1.8, accounts: 33,
                           servers: ["a"], direction: .steady, linkTitles: ["Chuck Schumer… Will Retire in 2028"])
    let merged = TrendMerger().combine([tag], [phrase])
    #expect(merged.count == 1 && merged[0].display == "ChuckSchumer" && merged[0].linkTitles.count == 1)
}

@Test func onlyTheFastestQuarterRises() {
    func item(_ key: String, _ growth: Double?) -> CloudItem {
        CloudItem(key: key, display: key, kind: .hashtag, score: 1, accounts: 1, servers: [], direction: .steady,
                  growth: growth, linkTitles: [])
    }
    var items = [item("a", 20), item("b", 9), item("c", 4), item("d", 3), item("e", 2.5), item("f", 2),
                 item("g", 1.2), item("h", 0.5), item("i", nil)]
    TrendMerger.assignDirections(&items)
    let rising = items.filter { $0.direction == .rising }.map(\.key)
    #expect(rising == ["a", "b"])                     // 9 items → top 2
    #expect(items.first { $0.key == "h" }?.direction == .falling)
    #expect(items.first { $0.key == "i" }?.direction == .steady)
    #expect(items.first { $0.key == "c" }?.direction == .steady)
}
