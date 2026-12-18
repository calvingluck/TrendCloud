import Foundation
import TrendsKit

/// Words from posts, for tuning the AZ rules: `--posts <file.json>` fetches a sample (2 pages of each
/// local feed, up to 400 posts / 3 h of each federated feed, plus the trending hashtags and headlines
/// at that moment) and saves it; `--posts-from <file.json>` replays a saved file.
struct PostSample: Codable {
    struct Post: Codable {
        var id: String, server: String, feed: String, created: Date, language: String?, content: String
        var url: String?, sensitive: Bool, cw: String, account: String, bot: Bool?, indexable: Bool?, note: String?
        var reply: Bool, quote: Bool

        var status: Status {
            Status(id: id, createdAt: created, language: language, content: content, url: url, sensitive: sensitive,
                   spoilerText: cw, account: Account(id: account, acct: account, bot: bot, indexable: indexable, note: note),
                   inReplyToAccountID: reply ? "reply" : nil, quote: quote ? QuoteInfo(quotedAcct: nil) : nil)
        }
    }
    var fetched: Date
    var hashtags: [String: [String]]   // server → trending tag names
    var headlines: HeadlineSample
    var posts: [Post]
}

func fetchPosts(_ servers: [String]) async -> PostSample {
    var sample = PostSample(fetched: .now, hashtags: [:], headlines: await fetchHeadlines(servers), posts: [])
    var seen: Set<String> = []
    for host in servers {
        let client = MastodonClient(host: host)
        if let tags = try? await client.trendTags() { sample.hashtags[host] = tags.map(\.name) }
        func add(_ statuses: [Status], _ feed: String) {
            for s in statuses where seen.insert(s.url ?? "\(host)/\(s.id)").inserted {
                sample.posts.append(.init(id: s.id, server: host, feed: feed, created: s.createdAt, language: s.language,
                                          content: s.content, url: s.url, sensitive: s.sensitive, cw: s.spoilerText,
                                          account: s.account.acct.contains("@") ? s.account.acct : s.account.acct + "@" + host,
                                          bot: s.account.bot, indexable: s.account.indexable, note: s.account.note,
                                          reply: s.isReply, quote: s.isQuote))
            }
        }
        var maxID: String? = nil
        for _ in 0..<2 {
            guard let page = try? await client.publicTimeline(local: true, maxID: maxID), !page.isEmpty else { break }
            add(page, "local"); maxID = page.last?.id
        }
        maxID = nil
        var count = 0
        let since = Date.now.addingTimeInterval(-3 * 3600)
        do {
            while count < 400 {
                let page = try await client.publicTimeline(local: false, maxID: maxID)
                guard !page.isEmpty else { break }
                add(page, "federated"); count += page.count; maxID = page.last?.id
                if let last = page.last, last.createdAt < since { break }
            }
        } catch { print("! \(host) federated: \(error)") }
        print("  \(host): \(sample.posts.filter { $0.server == host }.count) posts")
    }
    return sample
}

func printPostWords(_ sample: PostSample, counter: WordCounter, top: Int) {
    let now = sample.fetched
    let lexicon = SpellCheckerLexicon(languages: Array(counter.languages))
    // Names (BD) from this sample's headlines and posts, as one refresh of the app would see them.
    let feed = ProcessInfo.processInfo.environment["POSTS_FEED"]
    let result = counter.count(sample.posts.filter { feed == nil || $0.feed == feed }.map(\.status))
    let titles = (sample.headlines.trendLinks(now: now).values.flatMap { $0 } + sample.headlines.lemmyLinks(now: now)).map(TrendMerger.headline)
    var evidence = NameEvidence()
    evidence.record(NameEvidence.merged(NameEvidence.uses(titles: titles), NameEvidence.uses(posts: result)), now: now)
    let names = ProcessInfo.processInfo.environment["NO_NAMES"] == nil ? evidence.names() : []
    if ProcessInfo.processInfo.environment["NAME_DEBUG"] != nil {
        let t = NameEvidence.uses(titles: titles), p = NameEvidence.uses(posts: result)
        for name in names.sorted() where lexicon.isWord(name, language: "en") {
            print("  name \(name): headlines \(t[name].map { "\($0.capital)/\($0.lower)" } ?? "-"), posts \(p[name].map { "\($0.capital)/\($0.lower)" } ?? "-")")
        }
    }
    let headlineWords = TrendMerger().mergeLinkWords(sample.headlines.trendLinks(now: now),
                                                     lemmyLinks: sample.headlines.lemmyLinks(now: now),
                                                     counter: counter, lexicon: lexicon, names: names, now: now)
    print("headline words: " + headlineWords.prefix(30).map(\.display).joined(separator: ", "))
    let tags = Set(sample.hashtags.values.flatMap { $0 }.map { $0.lowercased() })
    let backed = tags.union(headlineWords.map { TrendMerger.matchKey($0.key) })
    // POSTS_FEED=local|federated replays one kind of feed only (above).
    let words = PostWords.select(result, backed: backed)
    let feeds = Dictionary(grouping: sample.posts, by: \.feed).mapValues(\.count)
    print("\(sample.posts.count) posts (\(feeds.map { "\($0.key) \($0.value)" }.sorted().joined(separator: ", "))); counted \(result.counted); skipped \(result.skipped.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
    print("backed by \(tags.count) hashtags and \(headlineWords.count) headline words → \(words.count) post words")
    func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
    for (i, w) in words.prefix(top).enumerated() {
        let why = w.backed ? (tags.contains(TrendMerger.matchKey(w.key)) ? "hashtag" : "headline") : "name"
        let absorbs = w.absorbs.isEmpty ? "" : "  (absorbs \(w.absorbs.joined(separator: ", ")))"
        print("  \(pad("\(i + 1).", 4)) \(pad(w.display, 24)) \(pad("\(w.accounts) acc", 8)) \(why)\(absorbs)")
    }
    let kept = Set(words.map(\.key))
    let left = result.ranked().filter { !kept.contains($0.key) }.prefix(20).map { "\($0.display) \($0.accounts)" }
    print("left out (top 20): " + left.joined(separator: ", "))
}
