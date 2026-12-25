import Foundation

/// One refresh: trends from each server, merged into one ranked list with hashtag capitals
/// (majority rule, then dictionary guesses). The app runs it and saves the snapshot; widgets
/// and the Watch only read.
public struct TrendRefresher: Sendable {
    public var servers: [String]
    public var counter: WordCounter
    /// Tag-feed lookups per refresh for tags nobody has capitalized yet (cached 30 days).
    public var lookupLimit = 15
    /// How many hashtags and how many words the snapshot keeps (the large cloud shows up to 40,
    /// also with only hashtags or only words picked).
    public var keep = 40
    /// Dictionary for capital guesses (when `showGuesses` and `makeGuesses`) and for reading Title Case
    /// headlines (app and widgets, AY); nil = neither (the Watch).
    public var lexicon: (any Lexicon)?
    /// Read one page of each local feed for the authors' capitals. Off in widgets, which fetch
    /// trend lists only (decision AJ) and reuse the capitals the app saved.
    public var readPosts = true
    /// Show dictionary guesses for hashtag capitals (Settings, decision AC). Off: the server's spelling.
    public var showGuesses = true
    /// Make new capital guesses. Off in widgets (AJ): they show the guesses the app saved.
    public var makeGuesses = true
    /// What each server runs; missing = Mastodon (decision AT).
    public var platforms: [String: ServerPlatform] = [:]
    /// Tags left out of Misskey-family trends (the block list when it's on, AU).
    public var blockedTags: Set<String> = MisskeyClient.alwaysLeftOut
    /// The Lemmy server to read top posts from (AV); nil = Lemmy off. Not in widgets (~5 KB a post).
    public var lemmyServer: String?
    /// Sample each federated feed (up to 400 posts / 3 h) for words from posts (AZ). The Mac only
    /// for now (BA, ~6 MB for 4 servers); the iPhone waits for the feed-rate measurement.
    public var samplePosts = false
    /// Names seen over the last 8 days (BD), for reading Title Case headlines. The app saves the
    /// updated evidence `refreshWithPosts` returns; widgets read the saved one and keep no changes.
    public var nameEvidence = NameEvidence()
    /// Today's counts from recent refreshes, for the 6-hour window (AX). App and widgets both add to it.
    public var countHistory = CountHistory()

    /// One refresh's results: the snapshot, and what to save for the next refresh.
    public struct Result: Sendable {
        public var snapshot: TrendSnapshot
        public var casing: HashtagCasing
        /// The sampled posts behind each word, by match key (empty unless `samplePosts`).
        public var wordPosts: [String: [ListedPost]]
        /// Name evidence with this refresh's headlines and posts added (BD).
        public var names: NameEvidence
        /// The count history with this refresh's counts added (AX).
        public var counts: CountHistory
    }

    public static let startingServers = ["gluck.cc", "journa.host", "fediscience.org", "mastodon.art"]

    public init(servers: [String] = TrendRefresher.startingServers, counter: WordCounter = WordCounter(),
                lexicon: (any Lexicon)? = nil, readPosts: Bool = true) {
        self.servers = servers; self.counter = counter; self.lexicon = lexicon; self.readPosts = readPosts
    }

    struct ServerResult: Sendable {
        var tags: [TrendTag]?
        var misskeyTags: [MisskeyTrendTag]?
        var links: [TrendLink] = []
        /// Kept apart from `links`: other numbers (CJ).
        var friendicaLinks: [TrendLink] = []
        /// Friendica's hashtags before any are left out, with their accounts.
        var unreviewed: [(String, Int)] = []
        var posts: [Status] = []
        var federated: [Status] = []
    }

    public func refresh(casing: HashtagCasing, now: Date = .now) async -> (TrendSnapshot, HashtagCasing) {
        let result = await refreshAll(casing: casing, now: now)
        return (result.snapshot, result.casing)
    }

    public func refreshAll(casing: HashtagCasing, now: Date = .now) async -> Result {
        async let lemmyPosts: [LemmyPost] = {
            guard let lemmyServer else { return [] }
            return LemmyClient.usable((try? await LemmyClient(host: lemmyServer).topPosts()) ?? [])
        }()
        let results: [String: ServerResult] = await withTaskGroup(of: (String, ServerResult).self) { group in
            for host in servers {
                let platform = platforms[host] ?? .mastodon
                group.addTask {
                    if platform == .misskey {
                        var r = ServerResult()
                        r.misskeyTags = try? await MisskeyClient(host: host).trendingTags()
                        return (host, r)
                    }
                    if platform == .friendica {
                        // Slower than Mastodon. Its posts aren't read: 45 KB each, only for hashtag capitals.
                        let client = MastodonClient(host: host, timeout: 15)
                        var r = ServerResult()
                        let tags = try? await client.trendTags()
                        r.tags = tags?.filter { !blockedTags.contains($0.name.lowercased()) }
                        r.unreviewed = (tags ?? []).map { ($0.name, Int(Blend.accounts($0.history, now: now, hours: 24).rounded())) }
                        r.friendicaLinks = (try? await client.trendLinks()) ?? []
                        return (host, r)
                    }
                    let client = MastodonClient(host: host)
                    var r = ServerResult()
                    r.tags = try? await client.trendTags()
                    r.links = (try? await client.trendLinks()) ?? []
                    // One page of the local feed, only for the authors' hashtag capitals.
                    if readPosts { r.posts = (try? await client.publicTimeline(local: true)) ?? [] }
                    if samplePosts { r.federated = await Self.sample(client, now: now) }
                    return (host, r)
                }
            }
            var all: [String: ServerResult] = [:]
            for await (host, r) in group { all[host] = r }
            return all
        }
        let answered = servers.filter { results[$0]?.tags != nil || results[$0]?.misskeyTags != nil }
        let failed = servers.filter { !answered.contains($0) }

        let merger = TrendMerger()
        let lemmy = await lemmyPosts
        // Words from sampled posts (AZ): names, and words already trending as a hashtag or headline word.
        var postsByWord: [String: [ListedPost]] = [:]
        var seenPosts: Set<String> = []
        let posts = servers.flatMap { host in
            ((results[host]?.posts ?? []) + (results[host]?.federated ?? [])).map { ListedPost(status: $0, server: host) }
        }.filter { seenPosts.insert($0.status.url ?? $0.id).inserted }
        var postCounter = counter
        postCounter.knownNames = self.nameEvidence.names()
        let postResult = postCounter.count(posts.map(\.status))
        // Names (BD): this refresh's headlines, Lemmy titles and posts, added to the last 8 days.
        var nameEvidence = nameEvidence
        let friendica = Friendica.headlines(results.mapValues(\.friendicaLinks), known: Set(results.values.flatMap { $0.links.map(\.title) }))
        let titles = servers.flatMap { (results[$0]?.links ?? []).map(TrendMerger.headline) } + friendica.map(TrendMerger.headline) + lemmy.map(\.post.name)
        nameEvidence.record(NameEvidence.merged(NameEvidence.uses(titles: titles), NameEvidence.uses(posts: postResult)), now: now)
        let names = nameEvidence.names(), uses = nameEvidence.totals()
        // 6 hours (AX): today's counts minus those of a refresh 6–9 hours ago; nil without one.
        let tagLists = results.compactMapValues(\.tags), linkLists = results.mapValues(\.links)
        // Friendica's counts are the last 24 hours at any moment, not a day's so far: no 6 hours from those (CJ).
        let dayTags = tagLists.filter { platforms[$0.key] != .friendica }
        let six = countHistory.sixHours(tags: dayTags, links: linkLists, now: now)
        // All windows from the same answers: 24 hours, 7 days from the daily histories, 6 hours from the counts.
        func merged(_ hours: Int) -> [CloudItem] {
            let tags = merger.mergeTags(hours == 6 ? six?.tags ?? [:] : tagLists, misskey: results.compactMapValues(\.misskeyTags),
                                        blocked: blockedTags, windowHours: hours, now: now)
            // Lemmy's top posts of the day; for 6 hours only those posted since.
            let lemmyPosts = hours == 6 ? lemmy.filter { $0.post.published >= now.addingTimeInterval(-CountHistory.window) } : lemmy
            var words = merger.mergeLinkWords(hours == 6 ? six?.links ?? [:] : linkLists, lemmy: lemmyPosts, friendica: hours == 6 ? [] : friendica, counter: counter,
                                              lexicon: lexicon, names: names, windowHours: hours, now: now)
            if samplePosts && hours <= 24 {   // a 3-hour sample says nothing about 7 days
                let backed = Set((tags + words).map { TrendMerger.matchKey($0.key) })
                let result = postResult
                let found = PostWords.select(result, backed: backed)
                words += PostWords.items(found)
                postsByWord.merge(PostWords.postsByWord(result, found, posts: posts, counter: counter)) { a, _ in a }
            }
            return HeadlineOwner.assign(TrendMerger.foldNamesIntoWords(merger.combine(tags, words)), keep: keep, uses: uses)
        }
        let items = merged(24)
        let weekItems = merged(168)
        let recentItems = six == nil ? nil : merged(6)

        var casing = casing
        for host in servers { casing.add(results[host]?.posts ?? []) }
        var lookups = 0
        for item in items where readPosts && item.kind == .hashtag && lookups < lookupLimit && casing.needsLookup(item.key, now: now) {
            for host in answered where (platforms[host] ?? .mastodon) == .mastodon {
                guard let posts = try? await MastodonClient(host: host).tagTimeline(item.key) else { continue }
                casing.add(posts)
                casing.markLookedUp(item.key, at: now)
                lookups += 1
                break
            }
        }
        if let lexicon, showGuesses, makeGuesses {
            let tags = (items + weekItems + (recentItems ?? [])).filter { $0.kind == .hashtag }.map(\.key)
            casing.guessMissing(Array(NSOrderedSet(array: tags)) as! [String], with: HashtagGuesser(lexicon: lexicon))
        }

        var hours = 24
        /// The links as each window counts them (6 hours: the stand-in histories).
        func windowLinks(_ hours: Int) -> [String: [TrendLink]] { hours == 6 ? six?.links ?? [:] : linkLists }
        func linksByTitle(_ hours: Int) -> [String: TrendLink] {
            var out: [String: TrendLink] = [:]
            for host in servers { for link in windowLinks(hours)[host] ?? [] where out[link.title] == nil { out[link.title] = link } }
            return out
        }
        var links = linksByTitle(24)
        /// The servers each link trends on, most accounts first (BF).
        func linkServers(_ title: String) -> [String] {
            servers.compactMap { host -> (String, Double)? in
                guard let link = windowLinks(hours)[host]?.first(where: { $0.title == title }) else { return nil }
                return (host, Blend.accounts(link.history, now: now, hours: hours))
            }
            .sorted { $0.1 > $1.1 }.map(\.0)
        }
        var lemmyByTitle: [String: LemmyPost] = [:]
        for post in lemmy where lemmyByTitle[post.post.name] == nil { lemmyByTitle[post.post.name] = post }
        let friendicaByTitle = Dictionary(friendica.map { ($0.title, $0) }, uniquingKeysWith: { a, _ in a })
        /// A title can be both a trending link and a Lemmy post (same story, same title): list both,
        /// the Lemmy one only when the word counts Lemmy posts.
        func headlines(_ title: String, lemmyCounted: Bool) -> [TrendSnapshot.Headline] {
            var out: [TrendSnapshot.Headline] = []
            if let link = links[title] ?? friendicaByTitle[title] {
                let shared = links[title] != nil
                let site = URL(string: link.url)?.host()?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
                let source = (link.providerName?.isEmpty == false ? link.providerName : site) ?? ""
                out.append(TrendSnapshot.Headline(title: title, url: link.url, source: source, published: link.publishedAt,
                                                  accounts: shared ? Int(Blend.accounts(link.history, now: now, hours: hours).rounded()) : 0,
                                                  servers: linkServers(title)))
                if !shared { out[out.count - 1].onFriendica = true }
            }
            if let p = lemmyByTitle[title], lemmyCounted || out.isEmpty {
                out.append(TrendSnapshot.Headline(title: title, url: p.post.apId, source: "Lemmy", published: p.post.published,
                                                  community: p.community.handle, votes: p.counts.score, comments: p.counts.comments))
            }
            return out
        }
        func snapshotItems(_ items: [CloudItem]) -> [TrendSnapshot.Item] {
            let growthDirections = TrendMerger.directions(items.map(\.growth))
            return items.enumerated().map { i, item in
                let hashtag = item.kind == .hashtag
                let headlines = item.linkTitles.flatMap { headlines($0, lemmyCounted: item.lemmyPosts > 0) }
                let lemmyPosts = headlines.count(where: \.isLemmy)   // as many as its page lists (CD)
                let friendicaPosts = headlines.count { $0.onFriendica == true }
                var shown = TrendSnapshot.Item(
                    key: item.key, kind: item.kind,
                    name: !hashtag ? item.display
                        : !showGuesses && casing.isGuessed(item.key) ? item.display
                        : casing.display(item.key, fallback: item.display),
                    guessed: hashtag && showGuesses && casing.isGuessed(item.key), score: item.score, accounts: item.accounts,
                    servers: item.servers.count, direction: growthDirections[i], growth: item.growth,
                    headlines: headlines,
                    recentServers: item.recentServers.isEmpty ? nil : item.recentServers.count,
                    lemmyPosts: lemmyPosts == 0 ? nil : lemmyPosts,
                    postAccounts: item.postAccounts == 0 ? nil : item.postAccounts)
                shown.friendicaPosts = friendicaPosts == 0 ? nil : friendicaPosts
                return shown
            }
        }
        let day = snapshotItems(items)
        hours = 168
        let week = snapshotItems(weekItems)
        hours = 6
        links = linksByTitle(6)
        let recent = recentItems.map(snapshotItems)
        var counts = countHistory
        counts.record(tags: dayTags, links: linkLists, now: now)
        let shown = Set((day + (recent ?? [])).map { TrendMerger.matchKey($0.key) })
        var snapshot = TrendSnapshot(date: now, servers: answered, failed: failed, items: day, week: week)
        snapshot.recent = recent
        snapshot.adultOrOptOut = TrendSnapshot.LeftOutTag.find(results.mapValues { r in
            r.unreviewed + (r.misskeyTags ?? []).filter { $0.chart.contains { $0 > 0 } }.map { ($0.tag, $0.usersCount) }
        })
        snapshot.recentFrom = recent == nil ? counts.availableFrom() : nil
        return Result(snapshot: snapshot, casing: casing, wordPosts: postsByWord.filter { shown.contains($0.key) },
                      names: nameEvidence, counts: counts)
    }

    /// The federated feed, newest first, until `PostWords.samplePosts` posts or `sampleHours` back.
    static func sample(_ client: MastodonClient, now: Date) async -> [Status] {
        var out: [Status] = []
        var maxID: String? = nil
        let since = now.addingTimeInterval(-PostWords.sampleHours * 3600)
        while out.count < PostWords.samplePosts {
            guard let page = try? await client.publicTimeline(local: false, maxID: maxID), !page.isEmpty else { break }
            out += page.filter { $0.createdAt >= since }
            maxID = page.last?.id
            if let last = page.last, last.createdAt < since { break }
        }
        return out
    }

    /// The best `keep` hashtags and the best `keep` words, in score order.
    static func select(_ items: [CloudItem], keep: Int) -> [CloudItem] {
        var counts: [CloudItem.Kind: Int] = [:]
        return items.filter { item in
            counts[item.kind, default: 0] += 1
            return counts[item.kind]! <= keep
        }
    }
}
