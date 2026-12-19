import Foundation
import Testing
@testable import TrendsKit

@Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE"] == "1"))
func liveSharers() async throws {
    let links = try await MastodonClient(host: "journa.host").trendLinks(limit: 2)
    let url = try #require(links.first?.url)
    let shared = await WordPosts.sharers(of: url, servers: ["gluck.cc", "journa.host"], counter: WordCounter(languages: ["en"]))
    print("shared", shared.posts.map(\.author), shared.problem as Any)
    #expect(!shared.posts.isEmpty || shared.problem != nil)
}
