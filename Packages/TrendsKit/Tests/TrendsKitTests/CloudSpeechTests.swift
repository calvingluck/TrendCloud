import Foundation
import Testing
@testable import TrendsKit

// The user's approved wording (decisions AD–AG, 2026-12-06), word for word.

private let pacific = TimeZone(identifier: "America/Los_Angeles")!
private let speech = CloudSpeech(locale: Locale(identifier: "en_US"), timeZone: pacific)

private func at(_ s: String) -> Date { try! Date(s + "-08:00", strategy: .iso8601) }
private let now = at("2026-12-06T14:30:00")

private let silent = TrendSnapshot.Item(key: "silentsunday", kind: .hashtag, name: "SilentSunday", score: 3.9,
                                        accounts: 1366, servers: 4, direction: .rising,
                                        headlines: ["One", "Two"])
private let atv = TrendSnapshot.Item(key: "volunteeratvshow", kind: .hashtag, name: "VolunteerATVShow", score: 3,
                                     accounts: 85, servers: 3, direction: .rising)
private let schumer = TrendSnapshot.Item(key: "chuck schumer", kind: .word, name: "Chuck Schumer", score: 2,
                                         accounts: 34, servers: 1)
private let photo = TrendSnapshot.Item(key: "photography", kind: .hashtag, name: "Photography", score: 1.5,
                                       accounts: 412, servers: 2)

@Test func cloudIntroAndHint() {
    #expect(speech.intro(windowHours: 24, asOf: at("2026-12-06T14:10:00"), now: now)
            == "Trending words and hashtags over the last 24 hours, as of 2:10 PM, from most mentioned to least.")
    #expect(CloudSpeech.readAllHint == "Swipe down with two fingers to hear all.")
}

@Test func shortLabels() {
    #expect(speech.label(silent) == "Hashtag Silent Sunday")
    #expect(speech.label(atv) == "Hashtag Volunteer ATV Show")
    #expect(speech.label(schumer) == "Chuck Schumer")
}

@Test func detailsInThePostList() {
    #expect(speech.details(silent, posts: 50)
            == "Hashtag Silent Sunday, rising fast. 1,366 accounts on 4 servers. 2 headlines, 50 posts.")
    #expect(speech.details(photo) == "Hashtag Photography. 412 accounts on 2 servers.")
    var falling = photo
    falling.direction = .falling
    falling.accounts = 1
    falling.servers = 1
    #expect(speech.details(falling) == "Hashtag Photography, falling. 1 account on 1 server.")
}

@Test func widgetsSayHashtagEachTime() {
    #expect(speech.widget([silent, atv, schumer, photo], windowHours: 24)
            == "Trending over the last 24 hours: hashtag Silent Sunday, hashtag Volunteer ATV Show, Chuck Schumer, hashtag Photography.")
    #expect(speech.widget([silent, atv], windowHours: 24, more: 16)
            == "Trending over the last 24 hours: hashtag Silent Sunday, hashtag Volunteer ATV Show, and 16 more.")
    #expect(speech.glance([silent]) == "Trending: hashtag Silent Sunday.")
}

@Test func actions() {
    #expect(CloudSpeech.showPosts == "Show posts")
    #expect(CloudSpeech.openIn("Mona") == "Open in Mona")
    #expect(CloudSpeech.hide == "Hide this word")
    #expect(speech.hidden(silent) == "Hidden. Hashtag Silent Sunday won't appear again.")
}

@Test func thinOrOldData() {
    #expect(speech.onlyFew(5, windowHours: 24) == "Only 5 trending words over the last 24 hours.")
    #expect(CloudSpeech.showSevenDays == "Show the last 7 days")
    #expect(speech.stale(since: at("2026-12-05T18:40:00"), now: now) == "As of yesterday, 6:40 PM. Not updated since then.")
    #expect(speech.offline(asOf: at("2026-12-06T14:10:00"), now: now) == "Offline. Showing trends as of 2:10 PM.")
    #expect(speech.noTrends(servers: ["gluck.cc"]) == "No trends yet. gluck.cc has no trends today.")
    #expect(speech.window(168) == "the last 7 days")
    #expect(speech.window(6) == "the last 6 hours")
    #expect(CloudSpeech.isStale(at("2026-12-05T14:00:00"), now: now))
    #expect(!CloudSpeech.isStale(at("2026-12-05T15:00:00"), now: now))
}

@Test func storeSkipsUnchangedWrites() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = TrendStore(directory: dir)
    let snapshot = TrendSnapshot(date: now, servers: ["gluck.cc"], items: [silent, schumer])
    #expect(try store.save(snapshot))
    #expect(try !store.save(snapshot))
    #expect(store.snapshot() == snapshot)
}

@Test func widgetArrowsCompareWithinTheShownWords() {
    var items = (0..<8).map { i in
        TrendSnapshot.Item(key: "t\(i)", kind: .hashtag, name: "T\(i)", score: Double(8 - i), accounts: 10, servers: 1,
                           growth: [1.0, 1.1, 1.2, 1.0, 5.0, 6.0, 7.0, 8.0][i])
    }
    items[0].direction = .steady
    let snapshot = TrendSnapshot(date: now, servers: [], items: items)
    // Among the top 4 nobody grew 1.5×, so no arrows; the big growers are lower down.
    #expect(snapshot.top(4).allSatisfy { $0.direction == .steady })
    #expect(snapshot.top(8).filter { $0.direction == .rising }.map(\.key) == ["t6", "t7"])
}
