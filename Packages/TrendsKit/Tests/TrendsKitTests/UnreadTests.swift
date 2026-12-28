import Foundation
import Testing
@testable import TrendsKit

private func note(_ id: Int, _ type: String) throws -> ServerNotification {
    try MastodonJSON.decoder().decode(ServerNotification.self, from: Data(#"{"id":"\#(id)","type":"\#(type)","created_at":"2026-12-28T10:00:00.000Z"}"#.utf8))
}

@Test func bookmarkNeverPassesWhatWasNotSeen() throws {
    var all = UnreadNotifications()
    all.move(to: "96")
    all.note([try note(100, "mention"), try note(99, "reblog"), try note(98, "mention"), try note(97, "favourite"), try note(96, "mention")], end: false)
    #expect(all.complete && all.count() == 4 && all.count([.mention]) == 2 && all.count([.boost]) == 1)
    all.see(["100", "98"])
    #expect(all.count([.mention]) == 0 && all.count() == 2 && all.next == nil)   // the older favorite is unread
    all.see(["97"])
    #expect(all.next == "98" && all.isUnread("99"))
    all.see(["99"])
    #expect(all.next == "100")
    all.move(to: "100")
    #expect(all.next == nil && all.count() == 0)
    all.move(to: "50")
    #expect(all.bookmark == 100)
}

@Test func bookmarkWaitsUntilAllUnreadAreKnown() throws {
    var all = UnreadNotifications()
    all.move(to: "10")
    all.note([try note(1000, "mention"), try note(999, "mention")], end: false)
    all.see(["1000", "999"])
    #expect(!all.complete && all.next == nil)
    all.note([try note(1000, "mention"), try note(999, "mention"), try note(20, "follow")], end: true)
    #expect(all.complete && all.count() == 1 && all.next == nil)
    // A shorter look at the newest ones keeps what's known further down.
    all.note([try note(1001, "poll"), try note(1000, "mention")], end: false)
    #expect(all.complete && all.count() == 2 && all.count([.follow]) == 1)
    all.see(["20"])
    #expect(all.next == "1000")
}

@Test func aGapIsNotComplete() throws {
    var all = UnreadNotifications()
    all.move(to: "10")
    all.note([try note(12, "mention"), try note(10, "mention")], end: false)
    all.note([try note(90, "mention"), try note(89, "mention")], end: false)
    all.see(["90", "89"])
    #expect(!all.complete && all.next == nil)
}

@Test func anEntryKnowsItsNotifications() throws {
    #expect(ActivityEntry.entries([try note(5, "follow"), try note(4, "mention"), try note(3, "follow")]).map(\.ids) == [["5", "3"], ["4"]])
}
