import Foundation

public enum TrendDirection: String, Codable, Sendable, Hashable {
    case rising = "↑"
    case steady = " "
    case falling = "↓"
}

/// A merged entry for the cloud.
public struct CloudItem: Sendable {
    public enum Kind: String, Codable, Sendable { case hashtag, word }

    public let key: String          // lowercased identity
    public var display: String      // most common casing seen
    public let kind: Kind
    public var score: Double        // size in the cloud
    public var accounts: Int        // blended accounts, summed over sources (may double count across servers)
    public var servers: Set<String>
    public var direction: TrendDirection
    /// The last 24 h compared with the earlier days of the week (highest over servers); nil without history.
    public var growth: Double? = nil
    public var linkTitles: [String] // titles of trending links that contained this word
    /// Misskey-family servers it trends on (their counts cover the last ~3 hours, decision AU).
    public var recentServers: Set<String> = []
    /// Lemmy posts whose titles contain it (Lemmy is one source, decision AV; not in `servers` or `accounts`).
    public var lemmyPosts = 0
}

public enum Blend {
    /// Accounts for "the last 24 hours" from UTC-day buckets: today's partial count plus the
    /// part of yesterday that the window still covers (design decision M).
    public static func accounts(_ history: [TrendDay], now: Date = .now) -> Double {
        guard let today = history.first else { return 0 }
        let elapsed = now.timeIntervalSince(today.day)
        let fraction = min(max(elapsed / 86_400, 0), 1)
        let yesterday = history.count > 1 ? Double(history[1].accounts) : 0
        return Double(today.accounts) + (1 - fraction) * yesterday
    }

    /// The last 24 h ÷ the average day earlier in the week (nil without earlier days; at least 1 account).
    public static func growth(_ history: [TrendDay], now: Date = .now) -> Double? {
        let earlier = history.dropFirst(2).map { Double($0.accounts) }
        guard !earlier.isEmpty else { return nil }
        return accounts(history, now: now) / max(1, earlier.reduce(0, +) / Double(earlier.count))
    }

    /// Rising or falling compared with the average of the earlier days in the 7-day history.
    public static func direction(_ history: [TrendDay], now: Date = .now) -> TrendDirection {
        let current = accounts(history, now: now)
        let earlier = history.dropFirst(2).map { Double($0.accounts) }
        guard !earlier.isEmpty else { return .rising }   // new this week
        let average = earlier.reduce(0, +) / Double(earlier.count)
        if current > max(average * 1.5, average + 2) { return .rising }
        if current < average * 0.67 { return .falling }
        return .steady
    }
}

/// Merges trends from several servers (decisions: score = number of servers it trends on +
/// its count on each server ÷ that server's top count; capitals ignored).
public struct TrendMerger {
    public init() {}

    public func mergeTags(_ perServer: [String: [TrendTag]], misskey: [String: [MisskeyTrendTag]] = [:],
                          blocked: Set<String> = [], now: Date = .now) -> [CloudItem] {
        var items: [String: CloudItem] = [:]
        var casings: [String: [String: Int]] = [:]
        // Misskey family (decision AU): one more server the tag trends on + its share of that server's
        // top tag over the ~3-hour chart; accounts add only the busiest 10-minute bucket (never too many).
        for (server, tags) in misskey {
            let kept = tags.filter { !blocked.contains($0.tag.lowercased()) }
            let sums = kept.map { Double($0.chart.reduce(0, +)) }
            let top = sums.max() ?? 0
            for (tag, sum) in zip(kept, sums) where sum > 0 {
                let key = tag.tag.lowercased()
                var item = items[key] ?? CloudItem(key: key, display: tag.tag, kind: .hashtag, score: 0, accounts: 0,
                                                   servers: [], direction: .steady, linkTitles: [])
                item.score += 1 + (top > 0 ? sum / top : 0)
                item.accounts += tag.usersCount
                item.servers.insert(server)
                item.recentServers.insert(server)
                items[key] = item
            }
        }
        for (server, tags) in perServer {
            let counts = tags.map { Blend.accounts($0.history, now: now) }
            let top = counts.max() ?? 0
            for (tag, count) in zip(tags, counts) where count > 0 {
                let key = tag.name.lowercased()
                casings[key, default: [:]][tag.name, default: 0] += 1
                let share = top > 0 ? count / top : 0
                var item = items[key] ?? CloudItem(key: key, display: tag.name, kind: .hashtag, score: 0, accounts: 0,
                                                   servers: [], direction: .steady, linkTitles: [])
                item.score += 1 + share
                item.accounts += Int(count.rounded())
                item.servers.insert(server)
                if let g = Blend.growth(tag.history, now: now) { item.growth = max(item.growth ?? 0, g) }
                items[key] = item
            }
        }
        return finish(items, casings)
    }

    /// Words and two-word phrases from trending link titles (decisions R and AA, phrases). Each word scores by the accounts
    /// sharing that link, summed over links, then normalized per server like tags. Only names
    /// ("Schumer", "SpaceX") and nouns found in 2 or more trending headlines are kept; verbs,
    /// adjectives and labels like "Opinion" or "ANALYSIS" are left out.
    public func mergeLinkWords(_ servers: [String: [TrendLink]], lemmy: [LemmyPost] = [], counter: WordCounter,
                               now: Date = .now) -> [CloudItem] {
        // Lemmy (decision AV): its top posts' titles are headlines from one more source, weighted by
        // votes relative to Lemmy's top post. Votes aren't accounts, so they don't add to `accounts`.
        var perServer = servers
        if !lemmy.isEmpty {
            perServer[Self.lemmySource] = lemmy.map {
                TrendLink(url: $0.post.apId, title: $0.post.name, history: [TrendDay(day: now, uses: 0, accounts: max($0.counts.score, 1))])
            }
        }
        // Which words and phrases qualify, judged over every server's headlines together.
        func terms(_ link: TrendLink) -> [CountedWord] {
            let words = counter.words(in: Self.headline(link), language: nil)
            return (words + Phrases.pairs(words)).filter { !$0.parts.contains(where: Self.headlineLabels.contains) }
        }
        var titlesPerKey: [String: Set<String>] = [:]
        var nameKeys: Set<String> = []
        var nounKeys: Set<String> = []
        for links in perServer.values {
            for link in links {
                for word in terms(link) {
                    titlesPerKey[word.key, default: []].insert(link.title)
                    if word.isName { nameKeys.insert(word.key) }
                    if word.isNoun { nounKeys.insert(word.key) }
                }
            }
        }
        var keep = nameKeys.union(nounKeys.filter { (titlesPerKey[$0]?.count ?? 0) >= 2 })

        // A single word used mostly inside a kept phrase folds into it ("Chuck" → "Chuck Schumer");
        // its headlines then count toward and are listed under the phrase.
        var absorbedInto: [String: String] = [:]
        for phrase in keep.filter({ $0.contains(" ") }).sorted() {
            let phraseTitles = titlesPerKey[phrase]?.count ?? 0
            for part in phrase.split(separator: " ").map(String.init) where keep.contains(part) {
                let total = titlesPerKey[part]?.count ?? 0
                guard total > 0, Double(phraseTitles) >= Phrases.absorbShare * Double(total) else { continue }
                if let current = absorbedInto[part], (titlesPerKey[current]?.count ?? 0) >= phraseTitles { continue }
                absorbedInto[part] = phrase
            }
        }
        keep.subtract(absorbedInto.keys)

        var items: [String: CloudItem] = [:]
        var casings: [String: [String: Int]] = [:]
        for (server, links) in perServer {
            var serverWords: [String: (count: Double, display: String, titles: [String])] = [:]
            for link in links {
                let count = Blend.accounts(link.history, now: now)
                guard count > 0 else { continue }
                var seen: Set<String> = []
                for word in terms(link) {
                    let key = absorbedInto[word.key] ?? word.key
                    guard keep.contains(key) else { continue }
                    if key == word.key { casings[key, default: [:]][word.display, default: 0] += 1 }
                    guard seen.insert(key).inserted else { continue }   // once per headline
                    var entry = serverWords[key] ?? (0, key == word.key ? word.display : key, [])
                    entry.count += count
                    if !entry.titles.contains(link.title) { entry.titles.append(link.title) }
                    serverWords[key] = entry
                }
            }
            let top = serverWords.values.map(\.count).max() ?? 0
            for (key, entry) in serverWords {
                var item = items[key] ?? CloudItem(key: key, display: entry.display, kind: .word, score: 0, accounts: 0,
                                                   servers: [], direction: .steady, linkTitles: [])
                item.score += 1 + (top > 0 ? entry.count / top : 0)
                if server == Self.lemmySource {
                    item.lemmyPosts += entry.titles.count
                } else {
                    item.accounts += Int(entry.count.rounded())
                    item.servers.insert(server)
                }
                for t in entry.titles where !item.linkTitles.contains(t) { item.linkTitles.append(t) }
                items[key] = item
            }
        }
        return finish(items, casings)
    }

    /// The headline without the publisher's name ("… | CBC News", "… - The Guardian").
    static func headline(_ link: TrendLink) -> String {
        var title = link.title
        for separator in [" | ", " - ", " — ", " – "] {
            if let r = title.range(of: separator, options: .backwards) {
                let tail = title[r.upperBound...]
                if tail.split(separator: " ").count <= 4 { title = String(title[..<r.lowerBound]) }
            }
        }
        if let provider = link.providerName, !provider.isEmpty {
            title = title.replacingOccurrences(of: provider, with: " ")
        }
        return title
    }

    /// Labels news sites put before a headline ("Opinion | …", "ANALYSIS | …").
    static let headlineLabels: Set<String> = ["opinion", "analysis", "editorial", "exclusive", "breaking", "live",
                                              "update", "updates", "explainer", "review", "podcast", "video", "watch",
                                              "commentary", "column", "letter", "letters", "interview", "photos"]

    /// Arrows and colors compared with the rest of the cloud (decision AB): trend lists only hold
    /// rising tags, so "up since last week" is true of almost all of them. ↑ = the top quarter of
    /// the cloud by growth (and at least 1.5×); ↓ = below 0.67×; everything else has no arrow.
    public static func assignDirections(_ items: inout [CloudItem]) {
        let directions = directions(items.map(\.growth))
        for i in items.indices { items[i].direction = directions[i] }
    }

    /// The same rule for a list of growths (nil = no history), in order.
    public static func directions(_ growth: [Double?]) -> [TrendDirection] {
        let growths = growth.compactMap { $0 }.sorted(by: >)
        let cutoffIndex = max(0, Int((Double(growth.count) / 4).rounded(.down)) - 1)
        let cutoff = growths.isEmpty ? .infinity : max(1.5, growths[min(cutoffIndex, growths.count - 1)])
        return growth.map { g in
            guard let g else { return .steady }
            return g >= cutoff ? .rising : g < 0.67 ? .falling : .steady
        }
    }

    /// One list for the cloud: a hashtag and a word that match ("#Netanyahu", "Netanyahu") are
    /// one entry, shown as the hashtag, with their scores, accounts and headlines added together.
    public func combine(_ tags: [CloudItem], _ words: [CloudItem]) -> [CloudItem] {
        // A phrase matches a hashtag without its space ("Chuck Schumer" = "#ChuckSchumer").
        var byKey: [String: CloudItem] = [:]
        for item in tags + words {
            let match = Self.matchKey(item.key)
            guard var existing = byKey[match] else { byKey[match] = item; continue }
            existing.score += item.score
            existing.accounts += item.accounts
            existing.servers.formUnion(item.servers)
            existing.recentServers.formUnion(item.recentServers)
            existing.lemmyPosts += item.lemmyPosts
            for t in item.linkTitles where !existing.linkTitles.contains(t) { existing.linkTitles.append(t) }
            if let g = item.growth { existing.growth = max(existing.growth ?? 0, g) }
            byKey[match] = existing
        }
        return byKey.values.sorted { $0.score != $1.score ? $0.score > $1.score : $0.key < $1.key }
    }

    static let lemmySource = "lemmy:"

    /// The key used to match hashtags, words and phrases (also for hidden words): no spaces.
    public static func matchKey(_ key: String) -> String { key.replacingOccurrences(of: " ", with: "") }

    private func finish(_ items: [String: CloudItem], _ casings: [String: [String: Int]]) -> [CloudItem] {
        items.values.map { item in
            var item = item
            if let best = casings[item.key]?.max(by: { a, b in
                a.value != b.value ? a.value < b.value : a.key > b.key
            }) { item.display = best.key }
            return item
        }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.key < $1.key }
    }
}
