import Foundation
import TrendsKit

// Prototype: fetch trends from the starting servers, merge them, count words from one page
// of each local feed, measure the feed rate, and print the results.
//
// Usage: trendcloud-cli [server …] [--lang en,de] [--top 25]
//        trendcloud-cli --measure <file.jsonl> [server …]   (appends one JSON line per server)
//        trendcloud-cli --check [--json] [server …]         (feasibility test)
//        trendcloud-cli --check [--json] bluesky             (Bluesky feasibility test, no login)
//        trendcloud-cli --render <dir> [server …]           (sample word clouds as PNGs)
//        trendcloud-cli --headlines <file.json> [server …]  (save today's headlines + Lemmy, print their words)
//        trendcloud-cli --headlines-from <file.json>        (replay a saved file)
//        trendcloud-cli --posts <file.json> [server …]      (save a post sample, print its words, AZ)
//        trendcloud-cli --posts-from <file.json>            (replay a saved post sample)

var servers: [String] = []
var languages: Set<String>? = nil
var top = 25
var measureFile: String? = nil
var check = false
var renderDir: String? = nil
var guessTrial = false
var json = false
var headlinesSave: String? = nil
var headlinesFrom: String? = nil
var postsSave: String? = nil
var postsFrom: String? = nil
var args = CommandLine.arguments.dropFirst()
while let arg = args.popFirst() {
    switch arg {
    case "--lang": languages = Set((args.popFirst() ?? "en").split(separator: ",").map(String.init))
    case "--top": top = Int(args.popFirst() ?? "") ?? top
    case "--measure": measureFile = args.popFirst()
    case "--check": check = true
    case "--render": renderDir = args.popFirst()
    case "--guess": guessTrial = true
    case "--json": json = true
    case "--headlines": headlinesSave = args.popFirst()
    case "--headlines-from": headlinesFrom = args.popFirst()
    case "--posts": postsSave = args.popFirst()
    case "--posts-from": postsFrom = args.popFirst()
    default: servers.append(arg)
    }
}
if servers.isEmpty { servers = ["gluck.cc", "journa.host", "fediscience.org", "mastodon.art"] }
let counter = languages.map { WordCounter(languages: $0) } ?? WordCounter()

if headlinesSave != nil || headlinesFrom != nil {
    let sample: HeadlineSample
    if let headlinesFrom {
        sample = try JSONDecoder().decode(HeadlineSample.self, from: Data(contentsOf: URL(fileURLWithPath: headlinesFrom)))
    } else {
        sample = await fetchHeadlines(servers)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(sample).write(to: URL(fileURLWithPath: headlinesSave!))
    }
    printHeadlineWords(sample, counter: counter, top: top)
    exit(0)
}

if postsSave != nil || postsFrom != nil {
    let sample: PostSample
    let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
    if let postsFrom {
        sample = try decoder.decode(PostSample.self, from: Data(contentsOf: URL(fileURLWithPath: postsFrom)))
    } else {
        sample = await fetchPosts(servers)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(sample).write(to: URL(fileURLWithPath: postsSave!))
    }
    printPostWords(sample, counter: counter, top: top)
    exit(0)
}

func measure(_ host: String) async -> FeedMeasurement {
    let client = MastodonClient(host: host)
    let start = ContinuousClock.now
    func rate(local: Bool) async -> FeedRate {
        do { return FeedRate(posts: try await client.publicTimeline(local: local), counter: counter) }
        catch { return FeedRate(error: "\(error)") }
    }
    let local = await rate(local: true)
    // The federated feed includes local posts too; that is what a user picking it would see.
    let federated = await rate(local: false)
    var tags: [TrendTag]? = nil
    var trendError: String? = nil
    do { tags = try await client.trendTags(limit: 10) } catch { trendError = "\(error)" }
    let d = ContinuousClock.now - start
    return FeedMeasurement(time: .now, host: host, local: local, federated: federated, trendTags: tags?.count,
                           topTags: (tags ?? []).prefix(5).map(\.name), trendError: trendError,
                           seconds: Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18)
}

if guessTrial {
    await GuessTrial.run(servers: servers)
    exit(0)
}

if check, servers.contains(where: { ["bluesky", "bsky.app"].contains($0) }) {
    let r = await BlueskyTester().check()
    if json {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        print(String(decoding: try encoder.encode(r), as: UTF8.self))
        exit(0)
    }
    func pct(_ n: Int, _ of: Int) -> String { of == 0 ? "\(n)" : "\(n) (\(n * 100 / of)%)" }
    print("\(r.badge.rawValue) Bluesky: \(r.badge.label)")
    print("   trends \(r.trends.rawValue): \(r.trendCount) topics")
    for t in r.topTrends { print("     · \(t)") }
    print("   topic feed \(r.topicFeed.rawValue)\(r.sampledTopic.map { " (sampled \"\($0)\")" } ?? "")")
    if let s = r.sample {
        print("     \(s.posts) posts over \(s.spanHours.map { String(format: "%.1f h", $0) } ?? "?"); listed with today's defaults: \(r.listedByDefault.map { pct($0, s.posts) } ?? "?")")
        print("     replies \(pct(s.replies, s.posts)), quote posts \(pct(s.quotes, s.posts)), labeled \(pct(s.labeled, s.posts)), opted-out authors \(pct(s.optedOut, s.posts))")
        print("     posts with images \(pct(s.withImages, s.posts)); images with alt text \(pct(s.imagesWithAlt, s.images))")
        print("     hashtags \(s.hashtags), written with capitals \(pct(s.capitalizedHashtags, s.hashtags))")
        print("     languages \(s.languages.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
    }
    print("   hashtag search \(r.hashtagSearch.rawValue); link search (headline sharers) \(r.linkSearch.rawValue)")
    print("   cost \(r.bytes / 1024) KB")
    for p in r.problems { print("   ! \(p)") }
    exit(0)
}

// Misskey family (decision AT): picked from NodeInfo; the other servers get the Mastodon test.
if check {
    var misskey: [MisskeyReport] = []
    var rest: [String] = []
    for host in servers {
        if let node = try? await MastodonClient(host: host).nodeInfo(), MisskeyClient.family.contains(node.software.name.lowercased()) {
            let registrations = node.openRegistrations.map { $0 ? "open" : "closed" } ?? "unknown"
            misskey.append(await MisskeyTester().check(host, software: node.software.name, version: node.software.version,
                                                       registrations: registrations))
        } else {
            rest.append(host)
        }
    }
    func pct(_ n: Int, _ of: Int) -> String { of == 0 ? "\(n)" : "\(n) (\(n * 100 / of)%)" }
    func show(_ name: String, _ access: FeedAccess, _ s: MisskeySample?) {
        guard let s else { print("   \(name) \(access.rawValue)"); return }
        let pace = s.perHour.map { String(format: "%.0f notes/h", $0) } ?? "?"
        print("   \(name) public: \(s.notes) notes over \(s.spanHours.map { String(format: "%.1f h", $0) } ?? "?") (\(pace) without boosts)")
        print("     boosts \(pct(s.boosts, s.notes)), quotes \(pct(s.quotes, s.notes)), replies \(pct(s.replies, s.notes)), CW \(pct(s.contentWarnings, s.notes)), bots \(pct(s.bots, s.notes)), remote \(pct(s.remote, s.notes))")
        print("     notes with files \(pct(s.withFiles, s.notes)); images with alt text \(pct(s.imagesWithAlt, s.images)); sensitive files \(s.sensitiveFiles)")
        print("     hashtags \(s.hashtags), written with capitals \(pct(s.capitalizedHashtags, s.hashtags))")
    }
    if json, !misskey.isEmpty {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        print(String(decoding: try encoder.encode(misskey), as: UTF8.self))
    } else {
        for r in misskey {
            print("\(r.badge.rawValue) \(r.host): \(r.badge.label)")
            print("   \(r.software) \(r.version ?? "?"), registrations \(r.registrations)")
            print("   trends \(r.trends.rawValue): \(r.topTags.count) tags (peak = most accounts in one 10-minute bucket)")
            for t in r.topTags { print("     · \(t)") }
            show("local timeline", r.local, r.localSample)
            show("global timeline", r.global, r.globalSample)
            print("   cost \(r.bytes / 1024) KB")
            for p in r.problems { print("   ! \(p)") }
        }
    }
    servers = rest
    if servers.isEmpty { exit(0) }
}

if check {
    let tester = FeasibilityTester(counter: counter)
    let reports: [FeasibilityReport] = await withTaskGroup(of: FeasibilityReport.self) { group in
        for host in servers { group.addTask { await tester.check(host) } }
        var all: [FeasibilityReport] = []
        for await r in group { all.append(r) }
        return all.sorted { $0.host < $1.host }
    }
    if json {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        print(String(decoding: try encoder.encode(reports), as: UTF8.self))
        exit(0)
    }
    func feed(_ f: FeedReport) -> String {
        let pace = f.rate?.postsPerHour.map { String(format: "%.0f/h", $0) } ?? f.rate?.error ?? f.access.rawValue
        return "\(f.badge.rawValue) \(f.badge.label) (\(pace))"
    }
    func on(_ b: Bool?) -> String { b.map { $0 ? "yes" : "none (off or empty)" } ?? "?" }
    for r in reports {
        print("\(r.badge.rawValue) \(r.host): \(r.badge.label)")
        print("   \(r.software) \(r.version ?? "?"), \(r.monthlyActive.map { "\($0) monthly active" } ?? "users ?"), registrations \(r.registrations)")
        print("   local feed \(feed(r.local)); federated \(feed(r.federated))")
        print("   trends: tags \(on(r.tagTrends)), links \(on(r.linkTrends)); hashtag feeds \(r.hashtagFeeds.rawValue), link feeds \(r.linkFeeds.rawValue)")
        print("   cost \(r.bytes / 1024) KB")
        for p in r.problems { print("   ! \(p)") }
    }
    exit(0)
}

if let measureFile {
    let lines: [FeedMeasurement] = await withTaskGroup(of: FeedMeasurement.self) { group in
        for host in servers { group.addTask { await measure(host) } }
        var all: [FeedMeasurement] = []
        for await m in group { all.append(m) }
        return all.sorted { $0.host < $1.host }
    }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    var text = ""
    for m in lines { text += String(decoding: try encoder.encode(m), as: UTF8.self) + "\n" }
    let url = URL(fileURLWithPath: measureFile)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let handle = try? FileHandle(forWritingTo: url) {
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    } else {
        try Data(text.utf8).write(to: url)
    }
    for m in lines {
        func f(_ r: FeedRate) -> String { r.error ?? r.postsPerHour.map { String(format: "%.0f/h", $0) } ?? "—" }
        print("\(m.host): local \(f(m.local)), federated \(f(m.federated)), tags \(m.trendTags.map(String.init) ?? m.trendError ?? "—")")
    }
    exit(0)
}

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

if let renderDir {
    // Today's merged hashtags and headline words, one list by score (decisions C, D, R).
    let items = merger.combine(tags, linkWords)

    // Capitals from posts (majority rule): the local-feed posts we already have, then one page of
    // a tag's own feed for each cloud hashtag still without capitals (up to 15 lookups).
    var casing = HashtagCasing()
    for host in servers { casing.add(results[host]!.posts) }
    let clients = Dictionary(uniqueKeysWithValues: servers.map { ($0, MastodonClient(host: $0)) })
    var lookups = 0
    for item in items.prefix(40) where item.kind == .hashtag && casing.needsLookup(item.key) && lookups < 15 {
        for host in servers {
            guard let posts = try? await clients[host]!.tagTimeline(item.key) else { continue }
            casing.add(posts)
            casing.markLookedUp(item.key)
            lookups += 1
            break
        }
    }
    // Dictionary guesses for cloud hashtags nobody capitalizes (decision AC).
    let cloudTags = items.prefix(40).filter { $0.kind == .hashtag }.map(\.key)
    let guessLanguages = Set(cloudTags.flatMap { casing.guessLanguages($0) })
    casing.guessMissing(cloudTags, with: HashtagGuesser(lexicon: SpellCheckerLexicon(languages: Array(guessLanguages))))
    let guessed = cloudTags.filter { casing.isGuessed($0) }.map { "#" + casing.display($0) }
    print("casing: \(lookups) tag lookups; guessed: \(guessed.joined(separator: " "))")

    var directions: [String: TrendDirection] = [:]
    func cloudWords(_ n: Int) -> [CloudWord] {
        var cloud = Array(items.prefix(n))
        TrendMerger.assignDirections(&cloud)   // arrows compared with this cloud (decision AB)
        return cloud.map { item in
            let arrow = item.direction == .rising ? " ↑" : item.direction == .falling ? " ↓" : ""
            let shown = item.kind == .hashtag ? "#" + casing.display(item.key, fallback: item.display) : item.display
            let text = shown + arrow
            directions[item.key] = item.direction
            return CloudWord(key: item.key, text: text, weight: item.score)
        }
    }
    let dir = URL(fileURLWithPath: renderDir)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    // iPhone 15 Pro Max widget sizes (pt), with a 12 pt margin; plus an app-screen cloud.
    let sizes: [(name: String, size: CGSize, words: Int, min: CGFloat, max: CGFloat)] = [
        ("small", CGSize(width: 170, height: 170), 7, 11, 22),
        ("medium", CGSize(width: 364, height: 170), 14, 11, 26),
        ("large", CGSize(width: 364, height: 382), 28, 11, 32),
        ("app", CGSize(width: 390, height: 480), 40, 12, 36),
    ]
    var largeLayout: CloudLayout? = nil
    for spec in sizes {
        let engine = CloudLayoutEngine(minFont: spec.min, maxFont: spec.max, measure: CloudRenderer.measure)
        let inner = CGSize(width: spec.size.width - 24, height: spec.size.height - 24)
        let layout = engine.layout(cloudWords(spec.words), in: inner)
        if spec.name == "large" { largeLayout = layout }
        var rankedEngine = engine
        rankedEngine.style = .ranked
        let ranked = rankedEngine.layout(cloudWords(spec.words), in: inner)
        for theme in [CloudRenderer.light, CloudRenderer.dark] {
            try CloudRenderer.png(ranked, directions: directions, theme: theme, margin: 12, title: nil,
                                  to: dir.appendingPathComponent("\(spec.name)-ranked-\(theme.name).png"))
        }
        for theme in [CloudRenderer.light, CloudRenderer.dark] {
            try CloudRenderer.png(layout, directions: directions, theme: theme, margin: 12, title: nil,
                                  to: dir.appendingPathComponent("\(spec.name)-\(theme.name).png"))
        }
        print("\(spec.name): \(layout.words.count) words, scale \(String(format: "%.2f", layout.scale)), dropped \(layout.dropped)")
    }
    // Stability: an hour later, three words changed size, one left and one arrived.
    let before = cloudWords(28)
    var after = before
    after[2].weight *= 0.6; after[9].weight *= 1.8; after[15].weight *= 1.5
    after.remove(at: 20)
    after.append(CloudWord(key: "newcomer", text: "#Newcomer ↑", weight: after[12].weight))
    directions["newcomer"] = .rising
    let engine = CloudLayoutEngine(minFont: 11, maxFont: 32, measure: CloudRenderer.measure)
    let inner = CGSize(width: 340, height: 358)
    let first = engine.layout(before, in: inner, previous: largeLayout)
    let second = engine.layout(after, in: inner, previous: first)
    try CloudRenderer.png(first, directions: directions, theme: CloudRenderer.light, margin: 12, title: "Before",
                          to: dir.appendingPathComponent("stable-1-before.png"))
    try CloudRenderer.png(second, directions: directions, theme: CloudRenderer.light, margin: 12,
                          title: "1 hour later: \(second.kept) of \(second.words.count) words kept their place",
                          to: dir.appendingPathComponent("stable-2-after.png"))
    print("stability: kept \(second.kept) of \(second.words.count)")
}
