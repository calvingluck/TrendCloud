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
                                        headlines: [.init(title: "One", url: "https://a.example/1", source: "a.example"),
                                                    .init(title: "Two", url: "https://b.example/2", source: "b.example")])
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

@Test func widgetRefreshesDontReplaceTheAppsSnapshot() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = TrendStore(directory: dir)
    let app = TrendSnapshot(date: now, servers: ["gluck.cc"], items: [silent, schumer])
    let widget = TrendSnapshot(date: now.addingTimeInterval(1800), servers: ["gluck.cc"], items: [silent])
    try store.save(app)
    #expect(store.newestSnapshot() == app)
    try store.saveWidgetSnapshot(widget)
    #expect(store.snapshot() == app)            // the app keeps its own (Lemmy, posts)
    #expect(store.newestSnapshot() == widget)   // widgets show the newer one
    let later = TrendSnapshot(date: now.addingTimeInterval(3600), servers: ["gluck.cc"], items: [schumer])
    try store.save(later)
    #expect(store.newestSnapshot() == later)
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

@Test func hiddenWordsAreLeftOut() {
    let snapshot = TrendSnapshot(date: now, servers: [], items: [silent, schumer, photo])
    // "Chuck Schumer" hides "#ChuckSchumer" too: one match key, no spaces.
    #expect(snapshot.visible(hiding: ["chuckschumer", "photography"]).items.map(\.key) == ["silentsunday"])
}

@Test func postPreviewKeepsHashtagsAndLineBreaks() {
    let html = #"<p>Tea and quiet.<br>Back tomorrow.</p><p><a href="https://x/tags/silentsunday" class="mention hashtag" rel="tag">#<span>SilentSunday</span></a> &amp; <a href="https://example.com/very/long"><span class="invisible">https://</span><span class="ellipsis">example.com/very</span><span class="invisible">/long</span></a></p>"#
    let post = Status(id: "1", createdAt: now, language: "en", content: html, account: Account(id: "1", acct: "anna"))
    #expect(post.previewText == "Tea and quiet.\nBack tomorrow.\n\n#SilentSunday & example.com/very")
}

@Test func mediaNote() {
    func post(_ types: [String]) -> Status {
        Status(id: "1", createdAt: now, language: nil, content: "", account: Account(id: "1", acct: "a"),
               media: types.map { MediaAttachment(type: $0) })
    }
    #expect(post([]).mediaNote == nil)
    #expect(post(["image", "image"]).mediaNote == "2 photos")
    #expect(post(["image", "gifv"]).mediaNote == "1 photo, 1 video")
}

@Test func postImages() throws {
    let json = #"""
    [{"id":"1","created_at":"2026-12-06T20:00:00Z","content":"","account":{"id":"7","acct":"anna"},"media_attachments":[
      {"type":"image","url":"https://x/full.jpg","preview_url":"https://x/small.jpg","description":"A cat","meta":{"small":{"aspect":1.5}}},
      {"type":"image","url":"https://x/b.jpg","preview_url":null,"description":" ","meta":[]},
      {"type":"image","url":"http://x/c.jpg","preview_url":null,"description":null,"meta":null},
      {"type":"video","url":"https://x/d.mp4","preview_url":"https://x/d.jpg","meta":{"original":{"duration":3}}}]}]
    """#
    let post = try #require(try MastodonJSON.decoder().decode([Status].self, from: Data(json.utf8)).first)
    #expect(post.media.count == 4)
    #expect(post.images.map(\.url.absoluteString) == ["https://x/small.jpg", "https://x/b.jpg", "https://x/d.jpg"])
    #expect(post.images.map(\.aspect) == [1.5, nil, nil])
    #expect(post.images.map(\.altText) == ["A cat", nil, nil])
    #expect(post.images.map(\.spoken) == ["Photo: A cat", "Photo, no description", "Video, no description"])
    #expect(post.otherMediaNote == "1 photo")   // the one that isn't https
    #expect(post.images[2].full.absoluteString == "https://x/d.mp4" && post.images[2].length == "0:03" && !post.images[2].lacksPreview)
    #expect(PostImage.count(post.images) == "2 photos, 1 video")
}

@Test func videosAndGIFs() {
    func image(_ type: String, preview: String?, seconds: Double? = nil) -> PostImage? {
        MediaAttachment(type: type, description: "Waves", url: "https://x/a.mp4", previewURL: preview, seconds: seconds).image
    }
    #expect(image("video", preview: nil, seconds: 3725.4)?.length == "1:02:05")
    #expect(image("video", preview: nil)?.lacksPreview == true)
    let gif = image("gifv", preview: "https://x/a.png", seconds: 2)
    #expect(gif?.length == nil && gif?.spoken == "GIF: Waves" && gif?.video?.loops == true)
    #expect(image("audio", preview: nil) == nil)
    #expect(PostImage.count([gif!, gif!]) == "2 GIFs")
}

@Test func repliesAndQuotes() throws {
    let json = #"""
    [{"id":"1","created_at":"2026-12-06T20:00:00Z","content":"<p>Same here</p>","account":{"id":"7","acct":"anna"},
      "in_reply_to_account_id":"9","mentions":[{"id":"9","acct":"ben@mastodon.social"}]},
     {"id":"2","created_at":"2026-12-06T20:00:00Z","content":"<p>Look</p>","account":{"id":"8","acct":"carl"},
      "quote":{"state":"accepted","quoted_status":{"id":"5","account":{"id":"3","acct":"dana@mastodon.art"}}}},
     {"id":"3","created_at":"2026-12-06T20:00:00Z","content":"<p>Plain</p>","account":{"id":"8","acct":"carl"}}]
    """#
    let posts = try MastodonJSON.decoder().decode([Status].self, from: Data(json.utf8)).map { ListedPost(status: $0, server: "journa.host") }
    #expect(posts[0].repliedTo == "@ben@mastodon.social" && posts[0].quoted == nil)
    #expect(posts[1].quoted == "@dana@mastodon.art" && !posts[1].status.isReply)
    #expect(CloudSpeech.replyLine(posts[0].repliedTo) == "Reply to @ben@mastodon.social")
    #expect(CloudSpeech.spokenReplyLine(posts[0].repliedTo) == "Reply to ben at mastodon.social")
    #expect(CloudSpeech.spokenQuoteLine(posts[1].quoted) == "Quoting dana at mastodon.art")
    // Off by default: only the plain post is listed; switched on, all three.
    var counter = WordCounter(languages: ["en"])
    let english = posts.map { p in ListedPost(status: Status(id: p.status.id, createdAt: p.status.createdAt, language: "en",
        content: p.status.content, account: p.status.account, inReplyToAccountID: p.status.inReplyToAccountID,
        mentions: p.status.mentions, quote: p.status.quote), server: p.server) }
    #expect(WordPosts.filter(english, counter: counter).map(\.status.id) == ["3"])
    counter.includeReplies = true
    counter.includeQuotes = true
    #expect(WordPosts.filter(english, counter: counter).count == 3)
    #expect(speech.sharedBy(42) == "Shared by 42 accounts")
}

@Test func listWording() {
    #expect(speech.summary(silent) == "1,366 accounts on 4 servers · rising fast")
    #expect(speech.summary(schumer) == "34 accounts on 1 server")
    #expect(speech.listValue(silent) == "rising fast, 1,366 accounts on 4 servers")
    #expect(speech.listValue(photo) == "412 accounts on 2 servers")
    #expect(speech.listHeading(windowHours: 24) == "Last 24 hours, most mentioned first")
    #expect(speech.listHeading(windowHours: 168) == "Last 7 days, most mentioned first")
}

@Test func topPicksByScoreThenOrdersByAccounts() {
    // Like #Veto (114 accounts, higher score) and #EpsteinFiles (176 accounts).
    let items = [
        TrendSnapshot.Item(key: "veto", kind: .hashtag, name: "Veto", score: 3.9, accounts: 114, servers: 3),
        TrendSnapshot.Item(key: "epsteinfiles", kind: .hashtag, name: "EpsteinFiles", score: 3.5, accounts: 176, servers: 3),
        TrendSnapshot.Item(key: "big", kind: .hashtag, name: "Big", score: 1.0, accounts: 900, servers: 1),
    ]
    let snapshot = TrendSnapshot(date: now, servers: [], items: items)
    // The third word isn't picked (low score) even with the most accounts; the two picked are ordered by accounts.
    #expect(snapshot.top(2).map(\.key) == ["epsteinfiles", "veto"])
    #expect(snapshot.top(3).map(\.key) == ["big", "epsteinfiles", "veto"])
}

@Test func misskeyServersAreMarkedAsRecent() {
    var both = silent; both.servers = 3; both.recentServers = 1; both.direction = .steady
    #expect(speech.summary(both) == "1,366 accounts on 2 servers · 1 Misskey server (last 3 hours)")
    #expect(speech.listValue(both) == "1,366 accounts on 2 servers and 1 Misskey server in the last 3 hours")
    var only = photo; only.servers = 2; only.recentServers = 2
    #expect(speech.summary(only) == "412 accounts on 2 Misskey servers (last 3 hours)")
    #expect(speech.details(only) == "Hashtag Photography. 412 accounts on 2 Misskey servers in the last 3 hours.")
}

@Test func misskeyTrendsMergeWithMastodon() {
    let mastodon = ["a.example": [TrendTag(name: "Photography", url: "", history: [TrendDay(day: Date(timeIntervalSince1970: 0), uses: 50, accounts: 40)])]]
    let misskey = ["m.example": [MisskeyTrendTag(tag: "photography", chart: [7, 2, 5, 3], usersCount: 7),
                                 MisskeyTrendTag(tag: "nsfw", chart: [2, 2], usersCount: 2),
                                 MisskeyTrendTag(tag: "linux", chart: [5, 0, 0], usersCount: 5)]]
    let merger = TrendMerger()
    let open = merger.mergeTags(mastodon, misskey: misskey, now: Date(timeIntervalSince1970: 86_400))
    let photo = open.first { $0.key == "photography" }!
    #expect(photo.servers == ["a.example", "m.example"])
    #expect(photo.recentServers == ["m.example"])
    #expect(photo.accounts == 40 + 7)          // Misskey adds its peak bucket only
    #expect(photo.score == 2 + 1 + 1)          // top on both servers
    #expect(open.contains { $0.key == "nsfw" })   // block list off by default
    let blocked = merger.mergeTags(mastodon, misskey: misskey, blocked: MisskeyClient.blockList, now: Date(timeIntervalSince1970: 86_400))
    #expect(!blocked.contains { $0.key == "nsfw" })
    #expect(blocked.first { $0.key == "linux" }!.score == 1 + 5.0 / 17)
}

@Test func lemmyPostsInTheDetailsLine() {
    var both = schumer; both.lemmyPosts = 3
    #expect(speech.summary(both) == "34 accounts on 1 server · 3 Lemmy posts")
    #expect(speech.listValue(both) == "34 accounts on 1 server and 3 Lemmy posts")
    let only = TrendSnapshot.Item(key: "veto", kind: .word, name: "veto", score: 1.5, accounts: 0, servers: 0, lemmyPosts: 2)
    #expect(speech.summary(only) == "2 Lemmy posts")
    #expect(speech.details(only) == "veto. 2 Lemmy posts.")
}

@Test func lemmyTitlesBecomeHeadlineWords() throws {
    let json = """
    {"posts":[
     {"post":{"id":1,"name":"House votes to override Trump's veto","url":"https://news.example/a","ap_id":"https://lemmy.world/post/1","nsfw":false,"published":"2026-12-17T10:00:00.000000Z"},
      "creator":{"name":"ann","bot_account":false},"community":{"name":"politics","actor_id":"https://lemmy.world/c/politics","nsfw":false},"counts":{"score":800,"comments":120}},
     {"post":{"id":2,"name":"Trump signs the bill","url":null,"ap_id":"https://lemmy.world/post/2","nsfw":false,"published":"2026-12-17T11:00:00Z"},
      "creator":{"name":"bob","bot_account":false},"community":{"name":"news","actor_id":"https://lemmy.world/c/news","nsfw":false},"counts":{"score":400,"comments":50}},
     {"post":{"id":3,"name":"Bot post about Trump","url":null,"ap_id":"https://lemmy.world/post/3","nsfw":false,"published":"2026-12-17T11:00:00Z"},
      "creator":{"name":"bot","bot_account":true},"community":{"name":"news","actor_id":"https://lemmy.world/c/news","nsfw":false},"counts":{"score":900,"comments":0}},
     {"post":{"id":1,"name":"House votes to override Trump's veto","url":"https://news.example/a","ap_id":"https://lemmy.world/post/1","nsfw":false,"published":"2026-12-17T10:00:00Z"},
      "creator":{"name":"ann","bot_account":false},"community":{"name":"politics","actor_id":"https://lemmy.world/c/politics","nsfw":false},"counts":{"score":800,"comments":120}}
    ]}
    """
    let posts = LemmyClient.usable(try LemmyClient.decode(Data(json.utf8)))
    #expect(posts.count == 2)                         // no bot, no copy
    #expect(posts[0].community.handle == "politics@lemmy.world")
    let words = TrendMerger().mergeLinkWords([:], lemmy: posts, counter: WordCounter(languages: ["en"]))
    let trump = try #require(words.first { $0.key == "trump" })
    #expect(trump.lemmyPosts == 2)
    #expect(trump.accounts == 0 && trump.servers.isEmpty)   // votes aren't accounts
    #expect(trump.score == 1 + 1)                     // in both posts: 800 + 400 = Lemmy's top
}

@Test func unlistedPostsNote() {
    #expect(CloudSpeech.unlistedPostsNote(accounts: 2, listed: 0, capped: false, listingOptedOut: false)
            == "2 accounts used this word in recent posts but opted out of search, so their posts aren't listed.")
    #expect(CloudSpeech.unlistedPostsNote(accounts: 1, listed: 0, capped: false, listingOptedOut: false)
            == "1 account used this word in recent posts but opted out of search, so its posts aren't listed.")
    #expect(CloudSpeech.unlistedPostsNote(accounts: 18, listed: 15, capped: false, listingOptedOut: false)
            == "Posts from 3 more accounts aren't listed: they opted out of search.")
    #expect(CloudSpeech.unlistedPostsNote(accounts: 18, listed: 15, capped: true, listingOptedOut: false) == nil)
    #expect(CloudSpeech.unlistedPostsNote(accounts: 2, listed: 0, capped: false, listingOptedOut: true) == nil)
    #expect(CloudSpeech.unlistedPostsNote(accounts: 3, listed: 3, capped: false, listingOptedOut: false) == nil)
}

@Test func sharersProblems() {
    #expect(CloudSpeech.sharersProblem(.slow("journa.host")) == "journa.host didn't answer in time.")
    #expect(CloudSpeech.sharersProblem(.needsLogin("mastodon.art")) == "mastodon.art only shows who shared it to people who are logged in.")
    #expect(CloudSpeech.sharersProblem(.notListed) == "No server lists who shared it.")
}
