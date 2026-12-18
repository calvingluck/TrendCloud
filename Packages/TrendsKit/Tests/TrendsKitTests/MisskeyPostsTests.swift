import Foundation
import Testing
@testable import TrendsKit

private let json = """
[
 {"id":"a1","createdAt":"2026-12-18T07:00:00.000Z","text":"Morning light $[x2 **over**] the bay #Photography\\nsecond line",
  "cw":null,"visibility":"public","replyId":null,"renoteId":null,"tags":["photography"],
  "uri":"https://mastodon.world/users/tri/statuses/1178","url":"https://mastodon.world/@tri/1178",
  "user":{"id":"u1","username":"tri","host":"mastodon.world","isBot":false},
  "files":[{"type":"image/jpeg","isSensitive":false,"comment":"A bay at dawn","url":"https://f.example/full.jpg",
            "thumbnailUrl":"https://f.example/thumb.webp","properties":{"width":1200,"height":800}}]},
 {"id":"a2","createdAt":"2026-12-18T06:00:00.000Z","text":"Local note","cw":null,"visibility":"public",
  "replyId":null,"renoteId":null,"user":{"id":"u2","username":"kit","host":null,"noindex":true}},
 {"id":"a3","createdAt":"2026-12-18T05:00:00.000Z","text":"Followers see this","cw":null,"visibility":"home",
  "replyId":null,"renoteId":null,"user":{"id":"u3","username":"sam","host":null}},
 {"id":"a4","createdAt":"2026-12-18T04:00:00.000Z","text":null,"cw":null,"visibility":"public",
  "replyId":null,"renoteId":"zz","user":{"id":"u4","username":"bo","host":null}},
 {"id":"a5","createdAt":"2026-12-18T03:00:00.000Z","text":"Spoiler","cw":"film ending","visibility":"public",
  "replyId":null,"renoteId":null,"user":{"id":"u5","username":"lu","host":null,"isBot":false}}
]
"""

private func notes() throws -> [MisskeyNote] {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { d in
        let s = try d.singleValueContainer().decode(String.self)
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)!
    }
    return try decoder.decode([MisskeyNote].self, from: Data(json.utf8))
}

@Test func misskeyNotesBecomePosts() throws {
    let statuses = try notes().compactMap { $0.status(server: "blahaj.zone") }
    #expect(statuses.map(\.id) == ["a1", "a2", "a5"])          // no "home" note, no plain renote
    let first = statuses[0]
    #expect(first.url == "https://mastodon.world/@tri/1178")   // the original's page
    #expect(first.content == "<p>Morning light **over** the bay #Photography<br>second line</p>")
    #expect(first.media.first?.image?.url.absoluteString == "https://f.example/thumb.webp")
    #expect(first.media.first?.image?.altText == "A bay at dawn")
    #expect(first.media.first?.aspect == 1.5)
    let local = ListedPost(status: statuses[1], server: "blahaj.zone")
    #expect(local.author == "@kit@blahaj.zone")
    #expect(local.status.url == "https://blahaj.zone/notes/a2")
    #expect(local.status.account.indexable == false)           // Sharkey noindex
    #expect(statuses[2].spoilerText == "film ending")
}

@Test func misskeyPostsAreFilteredLikeOthers() throws {
    let listed = try notes().compactMap { $0.status(server: "blahaj.zone") }.map { ListedPost(status: $0, server: "blahaj.zone") }
    let kept = WordPosts.filter(listed, counter: WordCounter(languages: ["en"]))
    #expect(kept.map(\.status.id) == ["a1"])   // noindex not listed, content warning left out
}

@Test func misskeyLinksShowTheirLabels() {
    let html = MisskeyNote.html("Fotos [#fotografía](https://mastodon.social/tags/fotograf%C3%ADa) and [#bw](<https://pixelfed.de/t?a=1&b=2>) see <https://example.com/x>")
    #expect(html == "<p>Fotos <a href=\"https://mastodon.social/tags/fotograf%C3%ADa\">#fotografía</a> and <a href=\"https://pixelfed.de/t?a=1&amp;b=2\">#bw</a> see https://example.com/x</p>")
    let status = Status(id: "1", createdAt: .now, language: nil, content: html, account: Account(id: "a", acct: "a"))
    #expect(status.previewText == "Fotos #fotografía and #bw see https://example.com/x")
}
