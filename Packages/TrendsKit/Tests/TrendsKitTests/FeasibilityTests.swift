import Foundation
import Testing
@testable import TrendsKit

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private func rate(perHour: Double?, error: String? = nil) -> FeedRate {
    if let error { return FeedRate(error: error) }
    var r = FeedRate(posts: [], counter: WordCounter(languages: ["en"]))
    r.posts = 40
    r.postsPerHour = perHour
    return r
}

@Test func decodesJournaHostInstance() throws {
    let info = try MastodonJSON.decoder().decode(InstanceInfo.self, from: fixture("journa.host.instance"))
    #expect(info.usage?.users?.activeMonth == 183)
    #expect(FeasibilityTester.registrations(info.registrations) == "closed")
    #expect(info.configuration?.timelinesAccess?.liveFeeds?.remote == .everyone)
}

@Test func decodesMastodonArtAccess() throws {
    let info = try MastodonJSON.decoder().decode(InstanceInfo.self, from: fixture("mastodon.art.instance"))
    let live = try #require(info.configuration?.timelinesAccess?.liveFeeds)
    #expect(live.local == .everyone)
    #expect(live.remote == .authenticated)
    #expect(FeasibilityTester.combined(live.local, live.remote) == .authenticated)
    #expect(info.configuration?.timelinesAccess?.hashtagFeeds?.local == .authenticated)
    #expect(FeasibilityTester.registrations(info.registrations) == "approval")
}

@Test func decodesNodeInfoFallback() throws {
    let node = try JSONDecoder().decode(NodeInfo.self, from: fixture("nodeinfo-2.1"))
    #expect(node.software.name == "akkoma")
    #expect(node.usage?.users?.activeMonth == 41)
    #expect(node.openRegistrations == false)
}

@Test func feedBadges() {
    #expect(FeasibilityReport.feedBadge(access: .everyone, rate: rate(perHour: 14)) == .full)
    #expect(FeasibilityReport.feedBadge(access: .everyone, rate: rate(perHour: 1400)) == .sampled)
    #expect(FeasibilityReport.feedBadge(access: .authenticated, rate: nil) == .login)
    #expect(FeasibilityReport.feedBadge(access: .unknown, rate: rate(perHour: nil, error: "HTTP 422")) == .login)
    #expect(FeasibilityReport.feedBadge(access: .disabled, rate: nil) == .trendsOnly)
    #expect(FeasibilityReport.feedBadge(access: .everyone, rate: rate(perHour: nil, error: "HTTP 500")) == .trendsOnly)
}

@Test func serverBadgeIsTheBestFeed() {
    #expect(FeasibilityReport.serverBadge(local: .full, federated: .login) == .full)
    #expect(FeasibilityReport.serverBadge(local: .login, federated: .sampled) == .sampled)
    #expect(FeasibilityReport.serverBadge(local: .trendsOnly, federated: .trendsOnly) == .trendsOnly)
}
