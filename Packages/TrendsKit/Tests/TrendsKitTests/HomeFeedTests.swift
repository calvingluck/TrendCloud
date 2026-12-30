import Foundation
import Testing
@testable import TrendsKit

private func post(_ id: String, by author: String = "x", _ content: String = "", tags: [String] = [], extra: String = "") throws -> Status {
    let html = content.replacing(/#(\w+)/) { #"<a href=\"https://h.example/tags/\#($0.output.1)\" class=\"mention hashtag\">#<span>\#($0.output.1)</span></a>"# }
    return try MastodonJSON.decoder().decode(Status.self, from: Data(#"""
    {"id":"\#(id)","created_at":"2026-12-24T12:00:00.000Z","content":"<p>\#(html)</p>","account":{"id":"\#(author)","acct":"\#(author)"},
     "tags":[\#(tags.map { #"{"name":"\#($0)"}"# }.joined(separator: ","))]\#(extra)}
    """#.utf8))
}

@Test func followedHashtagsAreNamedAsWritten() throws {
    let followed = FollowedTags(["satellites", "iss", "cafe"])
    #expect(followed.names(in: try post("1", "The #ISS over Oregon #Space #Satellites", tags: ["iss", "space", "satellites"])) == ["ISS", "Satellites"])
    #expect(followed.names(in: try post("2", "No link", tags: ["iss"])) == ["iss"])   // only in the data
    #expect(followed.names(in: try post("3", "#Café", tags: ["cafe"])) == ["Café"])
    #expect(followed.names(in: try post("4", "#Satellite", tags: ["satellite"])).isEmpty)   // another hashtag
    let boost = try post("5", extra: #","reblog":{"id":"1","created_at":"2026-12-24T12:00:00.000Z","content":"","account":{"id":"y","acct":"y"},"tags":[{"name":"iss"}]}"#)
    #expect(followed.names(in: boost).isEmpty)
    #expect(FollowedTags([]).names(in: try post("6", "#ISS")).isEmpty)
}

@Test func onlyAuthorsThatMatterAreAskedAbout() throws {
    let posts = try [post("1", by: "a", "#ISS"), post("2", by: "b", "hello"), post("3", by: "me", "#ISS"), post("4", by: "a", "#ISS"), post("5", by: "c", "#ISS"), post("6", by: "d", "#ISS")]
    #expect(FollowedTags(["iss"]).authorsToCheck(posts, reader: "me", known: ["c"]) == ["a", "d"])
}

@Test func followedHashtagLine() {
    #expect(String(FollowedTags.line(["ISS", "Satellites"]).characters) == "Followed Hashtags: #ISS #Satellites")
    let one = FollowedTags.line(["ISS"])
    #expect(String(one.characters) == "Followed Hashtag: #ISS")
    #expect(one.runs.compactMap(\.link).compactMap(Status.hashtag) == ["ISS"])
}

@Test func feedFilters() throws {
    let plain = try post("1"), reply = try post("2", extra: #","in_reply_to_id":"1","in_reply_to_account_id":"y""#)
    let quote = try post("3", extra: #","quote":{"state":"accepted","quoted_status":{"id":"5","account":{"id":"3","acct":"dana"}}}"#)
    let inner = #"{"id":"2","created_at":"2026-12-24T12:00:00.000Z","content":"","account":{"id":"y","acct":"y"},"in_reply_to_account_id":"z"}"#
    let boost = try post("4", extra: #","reblog":\#(inner)"#)
    func kept(_ f: FeedFilter) -> [String] { [plain, reply, quote, boost].filter(f.keeps).map(\.id) }
    #expect(kept(FeedFilter()) == ["1", "2", "3", "4"])
    #expect(kept(FeedFilter(replies: false)) == ["1", "3", "4"])
    #expect(kept(FeedFilter(quotes: false)) == ["1", "2", "4"])
    #expect(kept(FeedFilter(boosts: false)) == ["1", "2", "3"])
    let robot = #"{"id":"r","acct":"r","bot":true}"#, own = #"{"id":"8","created_at":"2026-12-24T12:00:00.000Z","content":"","account":\#(robot)"#
    let bot = try MastodonJSON.decoder().decode(Status.self, from: Data((own + "}").utf8)), picked = try post("7", extra: #","reblog":\#(own)}"#)
    #expect([bot, picked].filter(FeedFilter(bots: false).keeps).map(\.id) == ["7"] && FeedFilter().keeps(bot))
    // What's covered doesn't change what's listed.
    #expect(kept(.everything) == ["1", "2", "3", "4"] && !FeedFilter().reveals.muted && FeedFilter.everything.reveals.muted)
    let blurred = try post("5", extra: #","filtered":[{"filter":{"title":"Spiders","filter_action":"blur","context":["home"]}}]"#)
    #expect(blurred.blurs(in: "home") == ["Spiders"] && blurred.blurs(in: "public").isEmpty && blurred.warnings(in: "home").isEmpty)
}

@Test func feedLanguages() throws {
    let german = try post("1", extra: #","language":"de""#), brazilian = try post("2", extra: #","language":"pt-BR""#), unknown = try post("3")
    // A boost has the language of the post inside.
    let boost = try post("4", extra: #","language":"en","reblog":{"id":"9","created_at":"2026-12-24T12:00:00.000Z","content":"","language":"de","account":{"id":"y","acct":"y"}}"#)
    let answer = try post("5", extra: #","language":"de","in_reply_to_id":"2","in_reply_to_account_id":"x""#)
    let all = [german, brazilian, unknown, boost, answer]
    func kept(_ l: Set<String>) -> [String] { all.filter(FeedFilter(languages: l).speaks).map(\.id) }
    #expect(kept([]) == ["1", "2", "3", "4", "5"] && kept(["de"]) == ["1", "4", "5"])
    #expect(kept(["pt", "de"]) == ["1", "2", "4", "5"] && kept([""]) == ["3"] && kept(["cy"]).isEmpty)
    #expect(FeedFilter.everything.languages.isEmpty)
    // A German reply to a post in another language is listed by itself.
    #expect(FeedThreads.entries(all.filter(FeedFilter(languages: ["de"]).speaks), loaded: [:], order: .oldestFirst).map(\.id) == ["1", "4", "5"])
}

@Test func arrowsGoOnePostAtATime() {
    let rows: [ClosedRange<CGFloat>] = [0...30, 30...130, 130...1500, 1500...1600]
    #expect(PostSteps.next(rows, seen: 0...500, down: true) == 30)
    #expect(PostSteps.next(rows, seen: 30...530, down: true) == 130)
    // A tall post: by window.
    #expect(PostSteps.next(rows, seen: 130...630, down: true) == 580)
    #expect(PostSteps.next(rows, seen: 1500...2000, down: false) == 1050)
    #expect(PostSteps.next(rows, seen: 130...630, down: false) == 30)
    #expect(PostSteps.next(rows, seen: 0...500, down: false) == nil)
    #expect(PostSteps.next([0...900], seen: 0...500, down: true) == 450 && PostSteps.next([0...400], seen: 0...500, down: true) == nil)
}

@Test func draftsKeepTheirPhotosAndVideo() throws {
    let place = URL.temporaryDirectory.appending(path: "drafts-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: place) }
    let drafts = DraftFolder(place)
    #expect(drafts.all().isEmpty)
    let film = place.appending(path: "film.mp4")
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    try Data("film".utf8).write(to: film)
    var draft = Draft(saved: Date(timeIntervalSince1970: 1), account: "anna@demo.example", text: "Hm", warning: "w", visibility: .quiet, language: "en")
    try drafts.save(draft, media: [(.image(UploadImage(data: Data("a".utf8), type: "image/png", fileName: "photo.png")), "A cat")])
    let later = Draft(answers: "https://x/1", account: "anna@demo.example", text: "Later", visibility: .everyone, language: "de")
    try drafts.save(later, media: [(.video(UploadVideo(file: film, bytes: 4, seconds: 2)), "")])
    #expect(drafts.all().map(\.text) == ["Later", "Hm"])
    guard case .image(let image)? = drafts.media(of: drafts.all()[1]).first?.file else { Issue.record("no photo"); return }
    #expect(image.data == Data("a".utf8) && image.fileName == "photo.png" && drafts.media(of: drafts.all()[1])[0].alt == "A cat")
    guard case .video(let video)? = drafts.media(of: drafts.all()[0]).first?.file else { Issue.record("no video"); return }
    #expect(video.bytes == 4 && video.seconds == 2 && video.file != drafts.file(drafts.all()[0].media[0], of: drafts.all()[0]))
    try FileManager.default.removeItem(at: video.file)
    draft.text = "Changed"
    try drafts.save(draft, media: [])
    #expect(drafts.all().map(\.text) == ["Later", "Changed"] && drafts.all()[1].media.isEmpty)
    drafts.delete(later.id)
    #expect(drafts.all().map(\.id) == [draft.id])
}
