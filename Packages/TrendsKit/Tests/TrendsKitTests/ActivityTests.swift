import Foundation
import Testing
@testable import TrendsKit

private func person(_ name: String) -> String { #"{"id":"\#(name)","acct":"\#(name)","display_name":"\#(name.capitalized)","url":"https://demo.example/@\#(name)"}"# }
private func post(_ id: String, by name: String = "me", boosts: Int = 0, favorites: Int = 0, mentions: String = "") -> String {
    #"{"id":"\#(id)","created_at":"2026-12-24T10:00:00.000Z","content":"","reblogs_count":\#(boosts),"favourites_count":\#(favorites),"mentions":[\#(mentions)],"account":\#(person(name))}"#
}
private func note(_ id: Int, _ type: String, _ who: String, _ more: String = "", day: Int = 24) throws -> ServerNotification {
    try MastodonJSON.decoder().decode(ServerNotification.self, from: Data(
        #"{"id":"\#(id)","type":"\#(type)","created_at":"2026-12-\#(day)T12:00:00.000Z","account":\#(person(who))\#(more.isEmpty ? "" : "," + more)}"#.utf8))
}
private func line(_ e: ActivityEntry) -> String { String(e.line(reader: "me").characters) }

@Test func boostsOfOnePostAreOneEntry() throws {
    let first = #""status":"# + post("1", boosts: 5), second = #""status":"# + post("2", boosts: 1)
    let entries = ActivityEntry.entries([try note(9, "reblog", "dana", first), try note(8, "favourite", "dana", first), try note(7, "reblog", "eva", second),
                                         try note(6, "reblog", "ben", first), try note(6, "reblog", "ben", first)])
    #expect(entries.map(line) == ["Dana, Ben and 3 others boosted", "Dana favorited", "Eva boosted"])
    #expect(entries.map(\.id) == ["reblog 1", "favourite 1", "reblog 2"])
    let links = entries[0].line(reader: "me").runs.compactMap(\.link)
    #expect(links.count == 3 && links.last == ActivityEntry.othersLink && Status.mention(in: links[0]) == "https://demo.example/@dana")
}

@Test func followersAreGroupedByDay() throws {
    var utc = Calendar(identifier: .gregorian); utc.timeZone = .gmt
    let entries = ActivityEntry.entries([try note(5, "follow", "a"), try note(4, "follow", "b"), try note(3, "follow", "c"), try note(2, "follow", "d", day: 20)], calendar: utc)
    #expect(entries.map(line) == ["A, B and 1 other followed you", "D followed you"])
    #expect(ActivityEntry.entries([try note(5, "follow", "a"), try note(4, "follow", "b")], calendar: utc).map(line) == ["A and B followed you"])
}

@Test func otherKindsHaveTheirWords() throws {
    func one(_ type: String, _ more: String = "") throws -> ActivityEntry { ActivityEntry.entries([try note(1, type, "dana", more)])[0] }
    #expect(line(try one("poll", #""status":"# + post("1"))) == "Your poll has ended")
    #expect(line(try one("poll", #""status":"# + post("1", by: "dana"))) == "A poll you voted in has ended")
    #expect(line(try one("follow_request")) == "Dana asked to follow you")
    let report = try one("admin.report", #""report":{"id":"12","target_account":\#(person("carl"))}"#)
    #expect(line(report) == "New report about Carl" && report.page(on: "demo.example")?.absoluteString == "https://demo.example/admin/reports/12")
    #expect(try one("moderation_warning", #""moderation_warning":{"id":"3","action":"none"}"#).page(on: "demo.example")?.path() == "/disputes/strikes/3")
    #expect(line(try one("severed_relationships", #""event":{"id":"4","type":"domain_block","target_name":"bad.example"}"#)).contains("bad.example"))
    let new = try one("added_to_collection", #""fallback":{"title":"<a href=\"https://demo.example/@dana\">Dana</a> added you","summary":""}"#)
    #expect(new.kind == .other && line(new) == "Dana added you")
    #expect(line(try one("something_new")) == "New kind of notification")
}

@Test func sentMentionsNameSomeoneElse() throws {
    func status(_ mentions: String) throws -> Status { try MastodonJSON.decoder().decode(Status.self, from: Data(post("1", mentions: mentions).utf8)) }
    #expect(try status(#"{"id":"dana","acct":"dana"}"#).namesOthers)
    #expect(try !status(#"{"id":"me","acct":"me"}"#).namesOthers && !status("").namesOthers)
}

@Test func nextPageComesFromTheLinkHeader() {
    let header = #"<https://demo.example/api/v1/favourites?limit=40&max_id=77>; rel="next", <https://demo.example/api/v1/favourites?min_id=99>; rel="prev""#
    #expect(Page<Int>.next(in: header) == "77")
    #expect(Page<Int>.next(in: #"<https://demo.example/x?min_id=99>; rel="prev""#) == nil && Page<Int>.next(in: nil) == nil)
}

@Test func loginAsksForNotificationsAndFavorites() {
    #expect(["read:notifications", "read:favourites"].allSatisfy(MastodonLogin.scopes.contains))
}

/// Mastodon gives "/media_proxy/" addresses for photos it no longer keeps, and only 30 of them in 10 minutes.
@Test func photosKnowTheirOriginalAddress() throws {
    func image(_ json: String) throws -> PostImage? { try JSONDecoder().decode(MediaAttachment.self, from: Data(json.utf8)).image }
    let photo = try image(#"{"type":"image","url":"https://a.example/media_proxy/1/original","preview_url":"https://a.example/media_proxy/1/small","remote_url":"https://b.example/1.jpg","preview_remote_url":null}"#)
    #expect(photo?.url.absoluteString == "https://a.example/media_proxy/1/small")
    #expect(photo?.source?.absoluteString == "https://b.example/1.jpg" && photo?.sourcePreview == photo?.source)
    // A video's still picture is never the whole video.
    let film = try image(#"{"type":"video","url":"https://a.example/media_proxy/2/original","preview_url":"https://a.example/media_proxy/2/small","remote_url":"https://b.example/2.mp4"}"#)
    #expect(film?.source?.absoluteString == "https://b.example/2.mp4" && film?.sourcePreview == nil)
    // Own photos have none, and only https counts.
    #expect(try image(#"{"type":"image","url":"https://a.example/3.jpg","remote_url":"http://b.example/3.jpg"}"#)?.source == nil)
}
