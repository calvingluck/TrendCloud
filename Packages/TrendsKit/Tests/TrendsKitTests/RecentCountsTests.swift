import Foundation
import Testing
@testable import TrendsKit

private let hour: TimeInterval = 3600
private let today = Date(timeIntervalSince1970: 1_797_552_000)   // a UTC midnight
private let yesterday = today.addingTimeInterval(-24 * hour)

private func tag(_ name: String, _ todayAccounts: Int, _ yesterdayAccounts: Int = 0) -> TrendTag {
    TrendTag(name: name, url: "", history: [TrendDay(day: today, uses: 0, accounts: todayAccounts),
                                            TrendDay(day: yesterday, uses: 0, accounts: yesterdayAccounts),
                                            TrendDay(day: yesterday.addingTimeInterval(-24 * hour), uses: 0, accounts: 10)])
}

@Test func sixHourCountsAreTheDifferenceSinceABaseline() {
    let now = today.addingTimeInterval(14 * hour)
    let then = CountHistory.Count(day: today, accounts: 30)
    #expect(CountHistory.recent(tag("a", 50).history, then: then, now: now) == 20)
    // The baseline was yesterday (before midnight): today's count + yesterday's since then.
    let lastNight = CountHistory.Count(day: yesterday, accounts: 80)
    #expect(CountHistory.recent(tag("a", 15, 100).history, then: lastNight, now: today.addingTimeInterval(2 * hour)) == 35)
    // New to the trends since then: today's count (plus a share of yesterday when today is younger than 6 h).
    #expect(CountHistory.recent(tag("a", 12, 48).history, then: nil, now: now) == 12)
    #expect(CountHistory.recent(tag("a", 12, 48).history, then: nil, now: today.addingTimeInterval(3 * hour)) == 18)
}

@Test func sixHoursNeedABaseline6To9HoursOld() {
    var counts = CountHistory()
    let start = today.addingTimeInterval(8 * hour)
    counts.record(tags: ["s": [tag("a", 30)]], links: [:], now: start)
    #expect(counts.baseline(now: start.addingTimeInterval(5 * hour)) == nil)
    #expect(counts.availableFrom() == start.addingTimeInterval(6 * hour))
    counts.record(tags: ["s": [tag("a", 40)]], links: [:], now: start.addingTimeInterval(1 * hour))
    #expect(counts.baseline(now: start.addingTimeInterval(7.5 * hour))?.date == start.addingTimeInterval(1 * hour))
    #expect(counts.baseline(now: start.addingTimeInterval(12 * hour)) == nil)   // over 9 hours old
    counts.record(tags: ["s": [tag("a", 90)]], links: [:], now: start.addingTimeInterval(10 * hour))
    #expect(counts.samples.count == 2)   // the first is past 9 hours and dropped
}

@Test func sixHourItemsCountOnlyTheLastSixHours() {
    var counts = CountHistory()
    counts.record(tags: ["s": [tag("busy", 100), tag("quiet", 40)]], links: [:], now: today.addingTimeInterval(8 * hour))
    let now = today.addingTimeInterval(14 * hour)
    let six = try! #require(counts.sixHours(tags: ["s": [tag("busy", 110), tag("quiet", 70), tag("new", 25)]], links: [:], now: now))
    let items = TrendMerger().mergeTags(six.tags, windowHours: 6, now: now)
    let accounts = Dictionary(uniqueKeysWithValues: items.map { ($0.key, $0.accounts) })
    #expect(accounts == ["busy": 10, "quiet": 30, "new": 25])
    #expect(items.first?.key == "quiet")
    // The quiet tag's last 6 hours run ahead of its daily pace: growth above 1.
    #expect((items.first { $0.key == "quiet" }?.growth ?? 0) > 1)
}

@Test func showingSixHoursWithoutCountsIsEmpty() {
    let item = TrendSnapshot.Item(key: "a", kind: .hashtag, name: "a", guessed: false, score: 1, accounts: 1, servers: 1,
                                  direction: .steady, growth: nil, headlines: [])
    var snapshot = TrendSnapshot(date: today, servers: ["s"], items: [item])
    #expect(snapshot.showing(windowHours: 6).items.isEmpty)
    snapshot.recent = [item]
    #expect(snapshot.showing(windowHours: 6).items.count == 1 && snapshot.showing(windowHours: 6).windowHours == 6)
    #expect(CloudSpeech().sixHoursNotReady(from: nil) == "The last 6 hours need counts from 6 hours ago. They'll be ready 6 hours after this refresh.")
}
