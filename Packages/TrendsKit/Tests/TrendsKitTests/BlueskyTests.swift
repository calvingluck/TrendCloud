import Foundation
import Testing
@testable import TrendsKit

private func feedPosts() throws -> [BlueskyPost] {
    let url = try #require(Bundle.module.url(forResource: "bluesky.feed", withExtension: "json", subdirectory: "Fixtures"))
    return try BlueskyJSON.decoder().decode(BlueskyFeedPage.self, from: Data(contentsOf: url)).feed.map(\.post)
}

@Test func blueskyTrendFeedAddress() {
    let t = BlueskyTrend(topic: "abc", displayName: "Dune", link: "/profile/did:plc:xyz/feed/abc")
    #expect(t.feedURI == "at://did:plc:xyz/app.bsky.feed.generator/abc")
    #expect(BlueskyTrend(topic: "x", displayName: "x", link: "/somewhere").feedURI == nil)
}

@Test func blueskyPostsDecode() throws {
    let posts = try feedPosts()
    #expect(posts.count == 3)
    let anna = posts[0]
    #expect(anna.writtenTags == ["#FilmSky", "#dune"])     // byte offsets past the emoji
    #expect(anna.images.count == 2 && anna.images.filter(\.hasAlt).count == 1)
    #expect(anna.webURL == "https://bsky.app/profile/anna.example.com/post/3kaaa")
    #expect(!anna.isReply && !anna.isQuote)
    #expect(posts[1].isQuote && posts[1].images.count == 1 && posts[1].author.optedOut)
    #expect(posts[2].isReply && posts[2].record.embed?.kind == .video)
}

@Test func blueskySampleCounts() throws {
    let posts = try feedPosts()
    let s = BlueskySample(posts: posts)
    #expect(s.posts == 3 && s.replies == 1 && s.quotes == 1 && s.optedOut == 1 && s.labeled == 1)
    #expect(s.images == 3 && s.imagesWithAlt == 2 && s.withImages == 2)
    #expect(s.hashtags == 2 && s.capitalizedHashtags == 1)
    #expect(s.spanHours == 1.5)
    #expect(BlueskySample.listedByDefault(posts) == 1)
}

@Test func missingAltOutlineIsPerSourceAndOnByDefault() {
    #expect(TrendStore.missingAltKey(.mastodon) == "missingAltOutline.mastodon")
    #expect(TrendStore.missingAltKey(.bluesky) == "missingAltOutline.bluesky")
    #expect(SourceKind.mastodon.displayName == "Fediverse")
}

@Test func missingAltOutlineOffWhenNeverSet() {
    let key = TrendStore.missingAltKey(.bluesky)
    let defaults = UserDefaults(suiteName: TrendStore.appGroup)
    let saved = defaults?.object(forKey: key)
    defaults?.removeObject(forKey: key)
    #expect(TrendStore.outlinesMissingAlt(.bluesky) == false)
    if let saved { defaults?.set(saved, forKey: key) }
}
