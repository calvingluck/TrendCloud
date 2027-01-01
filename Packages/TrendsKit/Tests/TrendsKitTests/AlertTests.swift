import Foundation
import Testing
@testable import TrendsKit

private func one(_ id: Int, _ type: String, by who: String = "dana", post: String? = nil, warning: String = "", visibility: String = "public") throws -> ServerNotification {
    let status = post.map { #","status":{"id":"\#($0)","created_at":"2026-12-30T10:00:00.000Z","content":"<p>Post \#($0)</p>","spoiler_text":"\#(warning)","visibility":"\#(visibility)","account":{"id":"me","acct":"me"}}"# } ?? ""
    return try MastodonJSON.decoder().decode(ServerNotification.self, from: Data(#"{"id":"\#(id)","type":"\#(type)","created_at":"2026-12-30T10:00:00.000Z","account":{"id":"\#(who)","acct":"\#(who)","display_name":"\#(who.capitalized)"}\#(status)}"#.utf8))
}
private let every = Set(AlertKind.allCases)

@Test func alertsNameWhatIsNew() throws {
    let all = try [one(9, "reblog", by: "ben", post: "1"), one(8, "mention", post: "2", warning: "Food"), one(7, "reblog", post: "1"), one(6, "favourite", post: "1"), one(5, "follow")]
    let alerts = ServerAlert.alerts(for: all, after: "5", kinds: every, reader: "me") { _ in true }
    // Oldest first; boosts of one post are one alert; a warning hides the text.
    #expect(alerts.map(\.title) == ["Dana favorited your post", "Dana mentioned you", "Ben and Dana boosted your post"])
    #expect(alerts.map(\.body) == ["Post 1", "Food", "Post 1"] && alerts.last?.ids == ["9", "7"])
    #expect(ServerAlert.newest(all) == "9" && ServerAlert.newest([]) == nil)
    #expect(ServerAlert.alerts(for: all, after: "9", kinds: every, reader: "me") { _ in true }.isEmpty)
}

/// The system cuts off the end of a long title, so "private" comes first (DI).
@Test func privateMentionsSayItFirst() throws {
    let all = try [one(3, "mention", post: "2"), one(2, "mention", post: "1", visibility: "direct")]
    #expect(ServerAlert.alerts(for: all, after: "1", kinds: every, reader: "me") { _ in true }.map(\.title) == ["Private mention from Dana", "Dana mentioned you"])
}

@Test func alertsLeaveOutReadAndSwitchedOff() throws {
    let all = try [one(9, "reblog", post: "1"), one(8, "mention", post: "2"), one(7, "something_new")]
    #expect(ServerAlert.alerts(for: all, after: "1", kinds: every, reader: "me") { $0 != "9" }.flatMap(\.ids) == ["7", "8"])
    #expect(ServerAlert.alerts(for: all, after: "1", kinds: [.boosts], reader: "me") { _ in true }.flatMap(\.ids) == ["9"])
    #expect(ServerAlert.alerts(for: all, after: "1", kinds: [], reader: "me") { _ in true }.isEmpty)
}

@Test func manyAtOnceAreOneAlert() throws {
    let all = try (1...8).reversed().map { try one($0 + 10, "mention", post: "\($0)") }
    let alerts = ServerAlert.alerts(for: all, after: "10", kinds: every, reader: "me") { _ in true }
    #expect(alerts.map(\.title) == ["8 new notifications"] && alerts[0].ids.count == 8)
}

@Test func lateAlertsSayWhenItHappened() throws {
    var utc = Calendar(identifier: .gregorian); utc.timeZone = .gmt
    let us = Locale(identifier: "en_US"), sent = try Date("2026-12-30T10:00:00Z", strategy: .iso8601)
    func time(_ n: Int, after seconds: Double) throws -> String? {
        let all = try (1...n).reversed().map { try one($0 + 10, "mention", post: "\($0)") }
        return ServerAlert.alerts(for: all, after: "10", kinds: every, reader: "me") { _ in true }[0]
            .time(now: sent + seconds, calendar: utc, locale: us)?.replacing("\u{202F}", with: " ")
    }
    #expect(try time(1, after: 60) == nil)
    #expect(try time(1, after: 3 * 3600) == "10:00 AM")
    #expect(try time(8, after: 3 * 3600) == "Since 10:00 AM")
    #expect(try time(1, after: 20 * 3600)?.hasPrefix("Dec 30") == true)
}

@Test func everyKindHasASwitch() {
    #expect(AlertKind.allCases.flatMap(\.notifications).count == ServerNotification.Kind.allCases.count)
}
