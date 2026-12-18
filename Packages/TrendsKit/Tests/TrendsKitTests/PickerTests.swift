import Foundation
import Testing
@testable import TrendsKit

private let midnight = Date(timeIntervalSince1970: 1_797_033_600)   // a UTC midnight

private func days(_ accounts: [Int]) -> [TrendDay] {
    accounts.enumerated().map { i, n in TrendDay(day: midnight.addingTimeInterval(-86_400 * Double(i)), uses: n, accounts: n) }
}

@Test func sevenDaysAddsTheWholeHistory() {
    let history = days([10, 20, 5, 5, 5, 5, 5])
    #expect(Blend.accounts(history, now: midnight.addingTimeInterval(43_200), hours: 168) == 55)
    #expect(Blend.accounts(history, now: midnight.addingTimeInterval(43_200)) == 20)   // 10 + half of 20
}

@Test func sevenDaysCanReorderTheCloud() {
    let now = midnight.addingTimeInterval(43_200)
    let tags = ["s": [TrendTag(name: "New", url: "", history: days([30, 0, 0, 0, 0, 0, 0])),
                      TrendTag(name: "Steady", url: "", history: days([10, 20, 20, 20, 20, 20, 20]))]]
    let day = TrendMerger().mergeTags(tags, now: now).map(\.key)
    let week = TrendMerger().mergeTags(tags, windowHours: 168, now: now).map(\.key)
    #expect(day == ["new", "steady"])
    #expect(week == ["steady", "new"])
}

@Test func snapshotKeepsUpToFortyOfEachKind() {
    let tags = (0..<50).map { CloudItem(key: "t\($0)", display: "t", kind: .hashtag, score: 100 - Double($0), accounts: 1,
                                         servers: [], direction: .steady, linkTitles: []) }
    let words = (0..<10).map { CloudItem(key: "w\($0)", display: "w", kind: .word, score: 10 - Double($0), accounts: 1,
                                          servers: [], direction: .steady, linkTitles: []) }
    let kept = TrendRefresher.select(tags + words, keep: 40)
    #expect(kept.filter { $0.kind == .hashtag }.count == 40)
    #expect(kept.filter { $0.kind == .word }.count == 10)
}

@Test func showingPicksWindowAndKinds() {
    func item(_ key: String, _ kind: CloudItem.Kind) -> TrendSnapshot.Item {
        .init(key: key, kind: kind, name: key, score: 1, accounts: 1, servers: 1)
    }
    let snapshot = TrendSnapshot(date: midnight, servers: ["s"], items: [item("a", .hashtag), item("b", .word)],
                                 week: [item("c", .hashtag)])
    #expect(snapshot.showing(windowHours: 24, kinds: .words).items.map(\.key) == ["b"])
    let week = snapshot.showing(windowHours: 168)
    #expect(week.items.map(\.key) == ["c"] && week.windowHours == 168)
    // An older save without the week falls back to the 24 hours it has.
    var old = snapshot; old.week = nil
    #expect(old.showing(windowHours: 168).windowHours == 24)
    #expect(snapshot.visible(hiding: ["c"]).week?.isEmpty == true)
}

@Test func introAndThinDataNameTheKind() {
    let speech = CloudSpeech()
    #expect(speech.intro(windowHours: 168, asOf: midnight, kinds: .hashtags, now: midnight)
        .hasPrefix("Trending hashtags over the last 7 days, as of "))
    #expect(speech.onlyFew(3, windowHours: 24, kinds: .hashtags) == "Only 3 trending hashtags over the last 24 hours.")
}

@Test func lemmyPostsCountAsAccountsForOrder() {
    typealias Item = TrendSnapshot.Item
    let items = [
        Item(key: "a", kind: .hashtag, name: "a", score: 3, accounts: 2, servers: 1),
        Item(key: "veto", kind: .word, name: "veto", score: 1, accounts: 0, servers: 0, lemmyPosts: 5),
        Item(key: "b", kind: .hashtag, name: "b", score: 2, accounts: 1, servers: 1),
    ]
    let top = TrendSnapshot(date: Date(), servers: ["s"], items: items).top(3)
    #expect(top.map(\.key) == ["veto", "a", "b"])
    #expect(top[0].weight == 5)
}
