import Foundation
import Testing
@testable import TrendsKit

@Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE"] == "1"))
func liveSharers() async throws {
    let links = try await MastodonClient(host: "journa.host").trendLinks(limit: 2)
    let url = try #require(links.first?.url)
    let raw = try await MastodonClient(host: "journa.host").linkTimeline(url)
    print("raw", raw.count, raw.map { "\($0.account.acct) idx=\(String(describing: $0.account.indexable)) lang=\($0.language ?? "-") reply=\($0.isReply)" }.prefix(8))
    let shared = await WordPosts.sharers(of: url, servers: ["gluck.cc", "journa.host"], counter: WordCounter(languages: ["en"]))
    print("shared", shared.map(\.author))
    #expect(!shared.isEmpty)
}
