import Foundation
import Testing
@testable import TrendsKit

private func post(_ id: Int, replyTo: Int? = nil) -> Status {
    Status(id: "\(id)", createdAt: Date(timeIntervalSince1970: Double(id)), language: "en", content: "<p>\(id)</p>",
           account: Account(id: "a", acct: "anna"), inReplyToAccountID: replyTo == nil ? nil : "a",
           inReplyToID: replyTo.map(String.init))
}

@Test func repliesSitDirectlyBelowThePostTheyAnswer() {
    // 1 ← 2 ← 5, 1 ← 3; given out of order, with a copy and the post itself.
    let nested = FeedThreads.nested([post(5, replyTo: 2), post(3, replyTo: 1), post(2, replyTo: 1), post(2, replyTo: 1), post(1)], under: "1")
    #expect(nested.map(\.id) == ["2", "5", "3"])
    #expect(nested.map(\.depth) == [1, 2, 1])
}

@Test func aReplyLoopEnds() {
    #expect(FeedThreads.nested([post(2, replyTo: 3), post(3, replyTo: 2)], under: "1").isEmpty)
    #expect(FeedThreads.nested([post(1, replyTo: 2), post(2, replyTo: 1)], under: "1").map(\.id) == ["2"])
}

@Test func aReplyShownUnderItsPostIsNotRepeated() {
    let page = [post(9), post(8, replyTo: 4), post(7, replyTo: 100), post(4)]
    let newest = FeedThreads.entries(page, loaded: ["4": [post(6, replyTo: 4)]], order: .newestFirst)
    #expect(newest.map(\.id) == ["9", "7", "4"])            // 7 answers a post outside the feed, so it stays
    #expect(newest.last?.replies.map(\.id) == ["6", "8"])   // oldest reply first in either order
    let oldest = FeedThreads.entries(page, loaded: [:], order: .oldestFirst)
    #expect(oldest.map(\.id) == ["4", "7", "9"])
    #expect(oldest.first?.replies.map(\.id) == ["8"])
}

@Test func loadedRepliesJoinAThreadAcrossAMissingPost() {
    // 6 answers 5, which only the thread has; both end up under 4 once it's loaded.
    let page = [post(6, replyTo: 5), post(4)]
    #expect(FeedThreads.entries(page, loaded: [:], order: .newestFirst).map(\.id) == ["6", "4"])
    let entries = FeedThreads.entries(page, loaded: ["4": [post(5, replyTo: 4), post(6, replyTo: 5)]], order: .newestFirst)
    #expect(entries.map(\.id) == ["4"])
    #expect(entries[0].replies.map(\.depth) == [1, 2])
}

@Test func postIDsForTimes() {
    let id = FeedThreads.id(at: Date(timeIntervalSince1970: 1_700_000_000))
    #expect(UInt64(id)! >> 16 == 1_700_000_000_000)
    #expect(FeedThreads.id(before: "10") == "9")
    #expect(FeedThreads.id(before: "abc") == "abc")
}

@Test func readsThePostPagesDetails() throws {
    let json = #"""
    {"id":"1","created_at":"2026-12-24T10:00:00.000Z","edited_at":"2026-12-24T11:00:00.000Z","content":"<p>See <a href=\"https://a.example/?x=1&amp;y=2\" rel=\"nofollow\"><span class=\"invisible\">https://</span>a.example</a> &amp;lt; ok</p><p>Bye</p>",
     "spoiler_text":"","sensitive":false,"visibility":"unlisted","in_reply_to_id":"9","in_reply_to_account_id":"a",
     "replies_count":3,"reblogs_count":4,"favourites_count":5,"application":{"name":"Mona"},
     "account":{"id":"a","acct":"anna@b.example","display_name":"Anna :verified:","avatar_static":"https://b.example/a.png"},
     "card":{"url":"https://a.example","title":"A page","provider_name":""},
     "poll":{"options":[{"title":"Yes","votes_count":2},{"title":"No","votes_count":null}],"votes_count":2,"expired":true},
     "quote":{"state":"accepted","quoted_status":{"id":"77","content":"<p>Quoted</p>","spoiler_text":"","account":{"acct":"dana"}}}}
    """#
    let s = try MastodonJSON.decoder().decode(Status.self, from: Data(json.utf8))
    #expect(s.replies == 3 && s.boosts == 4 && s.favorites == 5)
    #expect(s.inReplyToID == "9" && s.editedAt != nil && s.visibility == "unlisted" && s.application?.name == "Mona")
    #expect(s.account.name == "Anna")
    #expect(Account(id: "b", acct: "ben@c.example", displayName: ":blob:").name == "ben")
    #expect(s.card?.title == "A page" && s.poll?.options.map(\.votes) == [2, nil])
    #expect(s.quote?.quotedID == "77" && s.quote?.quotedText == "Quoted")
    #expect(s.previewText == "See a.example &lt; ok\n\nBye")
    #expect(String(s.richText.characters) == s.previewText)
    #expect(s.richText.runs.compactMap(\.link).map(\.absoluteString) == ["https://a.example/?x=1&y=2"])
}

@Test func aPostsOwnServerComesFromItsLink() {
    func origin(_ url: String) -> String? {
        let status = Status(id: "abc", createdAt: .now, language: nil, content: "", url: url, account: Account(id: "a", acct: "a"))
        return ListedPost(status: status, server: "blahaj.zone").origin.map { "\($0.host) \($0.id)" }
    }
    #expect(origin("https://flipboard.social/@TechDesk/117841926277728955") == "flipboard.social 117841926277728955")
    #expect(origin("https://blahaj.zone/notes/abc123") == nil)
    #expect(origin("https://pixelfed.example/p/user/123") == nil)
    #expect(origin("http://a.example/@b/1") == nil)
}

@Test func hashtagsInPostsOpenInTheApp() {
    let html = #"<p><a href="https://hachyderm.io/tags/Frauen" class="mention hashtag" rel="tag">#<span>Frauen</span></a> <a href="https://b.example/tags/caf%C3%A9">#café</a> <a href="https://b.example/@ben">@<span>ben</span></a> <a href="https://c.example/#top">c.example/#top</a></p>"#
    let status = Status(id: "1", createdAt: .now, language: nil, content: html, account: Account(id: "a", acct: "a"))
    let links = status.richText.runs.compactMap(\.link)
    #expect(links.map { Status.hashtag(in: $0) } == ["Frauen", "café", nil, nil])
    #expect(links[2].absoluteString == "https://b.example/@ben" && links[3].host() == "c.example")
    #expect(Status.hashtag(in: URL(string: "trendcloud://login?code=1")!) == nil)
}

@Test func plainHashtagsBecomeLinksToo() {
    let status = Status(id: "1", createdAt: .now, language: nil, content: "Morning #Photography, #1 fan of a.example/#top #日本 &#39;ok&#39; x#y",
                        account: Account(id: "a", acct: "a"))
    #expect(status.richText.runs.compactMap(\.link).map { Status.hashtag(in: $0) } == ["Photography", "日本"])
    #expect(String(status.richText.characters) == status.previewText)
}

@Test func widgetLinksFindTheirWord() {
    let item = TrendSnapshot.Item(key: "chuck schumer & co", kind: .word, name: "Chuck Schumer & Co", score: 3, accounts: 9, servers: 1)
    let back = TrendSnapshot.Item(link: item.link)
    #expect(back?.id == item.id && back?.name == item.name)
    #expect(TrendSnapshot.Item(link: URL(string: "trendcloud://cloud")!) == nil)
    #expect(TrendSnapshot.Item(link: URL(string: "trendcloud://word?id=junk")!) == nil)
}
