import Foundation
import TrendsKit

// Prototype: fetch trends from the starting servers, merge them, count words from one page
// of each local feed, measure the feed rate, and print the results.
//
// Usage: trendcloud-cli [server …] [--lang en,de] [--top 25]

var servers: [String] = []
var languages: Set<String>? = nil
var top = 25
var args = CommandLine.arguments.dropFirst()
while let arg = args.popFirst() {
    switch arg {
    case "--lang": languages = Set((args.popFirst() ?? "en").split(separator: ",").map(String.init))
    case "--top": top = Int(args.popFirst() ?? "") ?? top
    default: servers.append(arg)
    }
}
if servers.isEmpty { servers = ["gluck.cc", "journa.host", "fediscience.org", "mastodon.art"] }
let counter = languages.map { WordCounter(languages: $0) } ?? WordCounter()

struct ServerResult: Sendable {
    var tags: [TrendTag] = []
    var links: [TrendLink] = []
    var posts: [Status] = []
    var errors: [String] = []
    var seconds: Double = 0
}

func fetch(_ host: String) async -> ServerResult {
    let client = MastodonClient(host: host)
    var r = ServerResult()
    let start = ContinuousClock.now
    do { r.tags = try await client.trendTags() } catch { r.errors.append("tags: \(error)") }
    do { r.links = try await client.trendLinks() } catch { r.errors.append("links: \(error)") }
    do { r.posts = try await client.publicTimeline(local: true) } catch { r.errors.append("local feed: \(error)") }
    let d = ContinuousClock.now - start
    r.seconds = Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    return r
}

let results: [String: ServerResult] = await withTaskGroup(of: (String, ServerResult).self) { group in
    for host in servers { group.addTask { (host, await fetch(host)) } }
    var all: [String: ServerResult] = [:]
    for await (host, r) in group { all[host] = r }
    return all
}

func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }

print("Languages: \(counter.languages.sorted().joined(separator: ", "))\n")
print("SERVERS")
for host in servers {
    let r = results[host]!
    var rate = "—"
    if let newest = r.posts.first?.createdAt, let oldest = r.posts.last?.createdAt, r.posts.count > 1 {
        let hours = newest.timeIntervalSince(oldest) / 3600
        if hours > 0 { rate = String(format: "%.0f posts/h (%d posts over %.1f h)", Double(r.posts.count) / hours, r.posts.count, hours) }
    }
    print("  \(pad(host, 18)) tags \(pad("\(r.tags.count)", 3)) links \(pad("\(r.links.count)", 3)) local \(rate)  [\(String(format: "%.1f", r.seconds)) s]")
    for e in r.errors { print("      ! \(e)") }
}

let merger = TrendMerger()
let tags = merger.mergeTags(results.mapValues(\.tags))
print("\nMERGED HASHTAGS (score = servers + share of each server's top)")
for (i, t) in tags.prefix(top).enumerated() {
    print("  \(pad("\(i + 1).", 4)) \(t.direction.rawValue) \(pad("#" + t.display, 28)) \(String(format: "%5.2f", t.score))  \(pad("\(t.accounts) acc", 8)) \(t.servers.sorted().joined(separator: ", "))")
}

let linkWords = merger.mergeLinkWords(results.mapValues(\.links), counter: counter)
print("\nWORDS FROM LINK TITLES")
for (i, w) in linkWords.prefix(top).enumerated() {
    let example = w.linkTitles.first.map { "  e.g. “\($0.prefix(60))”" } ?? ""
    print("  \(pad("\(i + 1).", 4)) \(pad(w.display, 20)) \(String(format: "%5.2f", w.score))  \(pad("\(w.accounts) acc", 8)) \(w.linkTitles.count) link(s)\(example)")
}

print("\nWORDS FROM LOCAL FEEDS (one page each; once per account)")
var allPosts: [Status] = []
for host in servers { allPosts += results[host]!.posts }
let counted = counter.count(allPosts)
let skipped = counted.skipped.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
print("  counted \(counted.counted) of \(allPosts.count) posts (\(counted.notListed) not indexable: counted, not listed); skipped: \(skipped.isEmpty ? "none" : skipped)")
for (i, w) in counted.ranked().prefix(top).enumerated() {
    print("  \(pad("\(i + 1).", 4)) \(pad(w.display, 20)) \(w.accounts) acc")
}
