import Foundation
import Testing
@testable import TrendsKit

private func decode<T: Decodable>(_ json: String) throws -> T { try MastodonJSON.decoder().decode(T.self, from: Data(json.utf8)) }

@Test func profileReadsBioLinksAndCounts() throws {
    let p: Profile = try decode(#"""
    {"id":"23","acct":"dana@far.example","display_name":"Dana :cat:","locked":true,"url":"https://far.example/@dana","avatar_description":"Dana by the sea",
     "note":"<p>Photos &amp; tea with <span class=\"h-card\"><a href=\"https://b.example/@ben\" class=\"u-url mention\">@<span>ben</span></a></span> <a href=\"https://b.example/tags/x\" class=\"mention hashtag\">#<span>Tea</span></a></p>",
     "fields":[{"name":"Web","value":"<a href=\"https://dana.example\"><span class=\"invisible\">https://</span>dana.example</a>","verified_at":"2026-12-23T07:52:19.496+00:00"},{"name":"Pronouns","value":"she/her","verified_at":null}],
     "statuses_count":1234,"followers_count":56,"following_count":7,"moved":{"id":"9","acct":"dana@new.example","url":"https://new.example/@dana"}}
    """#)
    #expect(p.account.name == "Dana" && p.locked && p.posts == 1234 && p.followers == 56 && p.following == 7)
    #expect(String(p.bio.characters) == "Photos & tea with @ben #Tea" && p.avatarAlt == "Dana by the sea")
    let links = p.bio.runs.compactMap(\.link)
    #expect(Status.mention(in: links[0]) == "https://b.example/@ben" && Status.hashtag(in: links[1]) == "Tea")
    #expect(p.fields.map(\.verified) == [true, false] && String(p.fields[0].value.characters) == "dana.example")
    #expect(p.fields[0].value.runs.compactMap(\.link).first?.absoluteString == "https://dana.example")
    #expect(p.moved?.acct == "dana@new.example")
    let there = p.person(on: Person(server: "a.example", handle: "@dana@far.example", account: "me@a.example"))
    #expect(there == Person(server: "a.example", id: "23", handle: "@dana@far.example", url: "https://far.example/@dana", account: "me@a.example"))
    #expect(!there.isLocal && there.name(on: "a.example") == "dana@far.example" && there.name(on: "far.example") == "dana")
}

@Test func mentionsNameTheirPerson() throws {
    let s: Status = try decode(#"""
    {"id":"1","created_at":"2026-12-24T10:00:00.000Z","account":{"id":"a","acct":"anna"},
     "content":"<p><a href=\"https://b.example/@ben?a=1&amp;b=2\" class=\"u-url mention\">@<span>ben</span></a> <a class=\"u-url mention\" href=\"https://c.example/users/carl\">@carl</a> <a href=\"https://video.example/@channel\">@channel</a></p>",
     "mentions":[{"id":"7","acct":"ben@b.example","url":"https://b.example/@ben?a=1&b=2"}]}
    """#)
    let post = ListedPost(status: s, server: "a.example", account: "me@a.example"), links = s.richText.runs.compactMap(\.link)
    #expect(post.person(in: links[0]) == Person(server: "a.example", id: "7", handle: "@ben@b.example", url: "https://b.example/@ben?a=1&b=2", account: "me@a.example"))
    #expect(post.person(in: links[1])?.handle == "@carl@c.example" && post.person(in: links[1])?.id == nil)
    #expect(links[2].absoluteString == "https://video.example/@channel" && post.person(in: links[2]) == nil)
    #expect(post.person.handle == "@anna@a.example" && post.person.isLocal)
}

@Test func peopleAreFoundOnTheirOwnServer() {
    let dana = Person(server: "a.example", id: "23", handle: "@dana@example.org", url: "https://social.example.org/@dana")
    #expect(dana.atHome == Person(server: "social.example.org", handle: "@dana@social.example.org", url: dana.url))
    #expect(Person(server: "a.example", handle: "@dana@far.example").atHome?.server == "far.example")
    #expect(Person(server: "a.example", id: "1", handle: "@anna@a.example", url: "https://a.example/@anna").atHome == nil)
    #expect(Person(link: "https://a.example/@dana@far.example", server: "a.example")?.handle == "@dana@far.example")
    #expect(Person(link: "https://a.example/", server: "a.example") == nil && Person(link: "http://a.example/@x", server: "a.example") == nil)
}
