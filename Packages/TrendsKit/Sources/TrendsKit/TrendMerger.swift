import Foundation
import NaturalLanguage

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
    /// Headlines from Friendica servers that contain it (one source like Lemmy, CJ).
    public var friendicaPosts = 0
    /// Accounts using it in the sampled posts (AZ; the Mac's federated sample, BA). Not in `accounts`:
    /// they may be the same people who shared a headline.
    public var postAccounts = 0
    /// A headline word that's a name rather than an ordinary word ("Winnipeg", not "Night" in "Wholly Night!").
    public var isName = false

    /// Order and size, as `TrendSnapshot.Item.weight`.
    public var weight: Int { max(accounts, postAccounts) + lemmyPosts + friendicaPosts }
}

public enum Blend {
    /// Accounts for "the last 24 hours" from UTC-day buckets: today's partial count plus the
    /// part of yesterday that the window still covers (design decision M).
    /// With `hours` of 7 days or more: the sum over the whole history (up to 7 UTC days; an account
    /// active on two days counts twice, as in Mastodon's own "people in the past days").
    public static func accounts(_ history: [TrendDay], now: Date = .now, hours: Int = 24) -> Double {
        if hours >= 168 { return history.prefix(7).map { Double($0.accounts) }.reduce(0, +) }
        // 6 hours (AX): the refresher passes stand-in histories whose first entry is the 6-hour count.
        if hours <= 6 { return Double(history.first?.accounts ?? 0) }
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
                          blocked: Set<String> = [], windowHours: Int = 24, now: Date = .now) -> [CloudItem] {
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
            let counts = tags.map { Blend.accounts($0.history, now: now, hours: windowHours) }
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
    public func mergeLinkWords(_ servers: [String: [TrendLink]], lemmy: [LemmyPost] = [], friendica: [TrendLink] = [], counter: WordCounter,
                               lexicon: (any Lexicon)? = nil, names: Set<String> = [], windowHours: Int = 24,
                               now: Date = .now) -> [CloudItem] {
        // Lemmy (decision AV): its top posts' titles are headlines from one more source, weighted by
        // votes relative to Lemmy's top post. Votes aren't accounts, so they don't add to `accounts`.
        let lemmyLinks = lemmy.map {
            TrendLink(url: $0.post.apId, title: $0.post.name, history: [TrendDay(day: now, uses: 0, accounts: max($0.counts.score, 1))])
        }
        return mergeLinkWords(servers, lemmyLinks: lemmyLinks, friendica: friendica, counter: counter, lexicon: lexicon, names: names,
                              windowHours: windowHours, now: now)
    }

    /// The same, with Lemmy posts given as links (accounts = votes).
    /// With a `lexicon`, Title Case headlines are read in sentence case (see `sentenceCase`);
    /// `names` are words known to be names from other days and from posts (`NameEvidence`, BD).
    public func mergeLinkWords(_ servers: [String: [TrendLink]], lemmyLinks: [TrendLink], friendica: [TrendLink] = [], counter: WordCounter,
                               lexicon: (any Lexicon)? = nil, names: Set<String> = [], windowHours: Int = 24,
                               now: Date = .now) -> [CloudItem] {
        var perServer = servers
        if !lemmyLinks.isEmpty { perServer[Self.lemmySource] = lemmyLinks }
        if !friendica.isEmpty { perServer[Self.friendicaSource] = friendica }
        let allTitles = perServer.values.flatMap { $0.map(Self.headline) }
        let capitalized = Self.capitalizedMidSentence(allTitles).union(names)
        var counter = counter
        counter.knownNames = capitalized
        var termCache: [String: [CountedWord]] = [:]
        // Which words and phrases qualify, judged over every server's headlines together.
        func terms(_ link: TrendLink) -> [CountedWord] {
            let title = Self.headline(link)
            if let cached = termCache[title] { return cached }
            let language = WordCounter.detectLanguage(title)
            let text = lexicon.map { Self.sentenceCase(title, language: language ?? "en", lexicon: $0, capitalized: capitalized) } ?? title
            var words = counter.words(in: text, language: language)
            // In sentence case, a capital inside a sentence is the writer's: a name ("Renee", "KKK").
            if Self.isSentenceCase(text) {
                for i in words.indices where !words[i].isName && !words[i].startsSentence && words[i].surface.first?.isUppercase == true {
                    words[i].isName = true
                    words[i].display = words[i].surface
                }
            }
            let found = (words + Phrases.pairs(words)).filter { !$0.parts.contains(where: Self.headlineLabels.contains) }
            termCache[title] = found
            return found
        }
        var titlesPerKey: [String: Set<String>] = [:]
        var nameKeys: Set<String> = []
        var languages: [String: String] = [:]
        var nounUses: [String: (noun: Int, all: Int)] = [:]
        for links in perServer.values {
            for link in links {
                for word in terms(link) {
                    titlesPerKey[word.key, default: []].insert(link.title)
                    if word.isName {
                        nameKeys.insert(word.key)
                        if languages[word.key] == nil { languages[word.key] = WordCounter.detectLanguage(Self.headline(link)) ?? "en" }
                    }
                    nounUses[word.key, default: (0, 0)].all += 1
                    if word.isNoun { nounUses[word.key, default: (0, 0)].noun += 1 }
                }
            }
        }
        // A noun in at least half its uses ("veto"; not "overrides", once read as a noun).
        let nounKeys = Set(nounUses.filter { 2 * $0.value.noun >= $0.value.all }.keys)
        // Other nouns need 2+ headlines that tell the same story: at least two of them share another
        // word ("veto" with "Epstein"), so "users" in a Microsoft and a Google headline stays out.
        let candidates = nameKeys.union(nounKeys)
        func sameStory(_ key: String) -> Bool {
            guard let titles = titlesPerKey[key], titles.count >= 2 else { return false }
            let parts = Set(key.split(separator: " ").map(String.init))
            return candidates.contains { other in
                other != key && parts.isDisjoint(with: other.split(separator: " ").map(String.init))
                    && (titlesPerKey[other]?.intersection(titles).count ?? 0) >= 2
            }
        }
        var keep = nameKeys.union(nounKeys.subtracting(nameKeys).filter(sameStory))
            .filter { !StopWords.namePartsOnly.contains($0) }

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

        // One headline may write any word with a capital. A real name is usually written with one, or isn't
        // a dictionary word without it ("kyiv"), or has capitals inside ("DHS"). For a phrase, one such word is enough.
        func isRealName(_ key: String, _ display: String) -> Bool {
            guard nameKeys.contains(key) else { return false }
            guard let lexicon else { return true }
            return display.split(separator: " ").contains { $0.dropFirst().contains(where: \.isUppercase) }
                || key.split(separator: " ").map(String.init).contains { names.contains($0) || !lexicon.isWord($0, language: languages[key] ?? "en") }
        }

        var items: [String: CloudItem] = [:]
        var casings: [String: [String: Int]] = [:]
        for (server, links) in perServer {
            var serverWords: [String: (count: Double, display: String, titles: [String])] = [:]
            for link in links {
                let count = Blend.accounts(link.history, now: now, hours: windowHours)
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
                } else if server == Self.friendicaSource {
                    item.friendicaPosts += entry.titles.count
                } else {
                    item.accounts += Int(entry.count.rounded())
                    item.servers.insert(server)
                }
                for t in entry.titles where !item.linkTitles.contains(t) { item.linkTitles.append(t) }
                items[key] = item
            }
        }
        // A name anywhere is shown with its capital ("Google", even where a headline began with it in lowercase).
        for key in nameKeys {
            guard let forms = casings[key], forms.keys.contains(where: { $0 != $0.lowercased() }) else { continue }
            casings[key] = forms.filter { $0.key != $0.key.lowercased() }
        }
        return finish(items, casings).map { item in
            var item = item
            item.isName = isRealName(item.key, item.display)
            return item
        }
    }

    /// The headline without the publisher's name ("… | CBC News", "… - The Guardian").
    public static func headline(_ link: TrendLink) -> String {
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

    /// Words written with a capital in the middle of a headline that isn't in Title Case
    /// ("Congress overrides Trump’s veto" → "trump"): evidence that the word is a name.
    public static func capitalizedMidSentence(_ titles: [String]) -> Set<String> {
        var found: Set<String> = []
        for title in titles where !isTitleCase(title) {
            for (i, word) in letterWords(title).enumerated() where i > 0 {
                if word.first?.isUppercase == true { found.insert(word.lowercased()) }
            }
        }
        return found
    }

    /// Most longer words after the first start with a capital ("Senate Overrides Trump Veto of Epstein Bill").
    static func isTitleCase(_ title: String) -> Bool {
        let longer = letterWords(title).dropFirst().filter { $0.count >= 4 }
        guard longer.count >= 2 else { return false }
        let capitals = longer.filter { $0.first?.isUppercase == true }.count
        return Double(capitals) >= 0.75 * Double(longer.count)
    }

    /// Long enough to tell, and not Title Case ("American Cops" or "Keep Praying" can't tell).
    static func isSentenceCase(_ title: String) -> Bool {
        letterWords(title).dropFirst().filter { $0.count >= 4 }.count >= 2 && !isTitleCase(title)
    }

    /// The words of a title: letters, with apostrophes inside ("Trump’s" → "Trump").
    static func letterWords(_ title: String) -> [String] {
        title.split(whereSeparator: { !($0.isLetter || $0 == "'" || $0 == "’" || $0 == "." || $0 == "-") })
            .map { word in
                let w = String(word).trimmingCharacters(in: CharacterSet(charactersIn: ".-'’"))
                return w.range(of: "['’]s$", options: .regularExpression).map { String(w[..<$0.lowerBound]) } ?? w
            }
            .filter { !$0.isEmpty }
    }

    /// A Title Case headline rewritten in sentence case so the name tagger isn't fooled into
    /// "Fossil" or "Security", and verbs aren't read as nouns ("Overrides"). A word keeps its capital
    /// when it is in capitals or mixed case ("NYC", "U.N.", "SpaceX"), isn't a lowercase dictionary
    /// word ("Noem", "Nvidia"), is capitalized mid-sentence in another headline ("Trump"), or is
    /// tagged as a name next to a non-dictionary name ("New York", "Stephen Miller"; not "Noem Supporter").
    /// In other headlines only the first word is checked ("Birds take flight" → "birds take flight").
    public static func sentenceCase(_ title: String, language: String, lexicon: any Lexicon, capitalized: Set<String>) -> String {
        let titleCase = isTitleCase(title)
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = title
        tagger.setLanguage(NLLanguage(rawValue: language), range: title.startIndex..<title.endIndex)
        let nameTags: Set<NLTag> = [.personalName, .placeName, .organizationName]
        let pattern = try! NSRegularExpression(pattern: "[\\p{L}][\\p{L}.'’-]*")
        let ns = title as NSString
        let matches = pattern.matches(in: title, range: NSRange(location: 0, length: ns.length))
        let words = matches.map { ns.substring(with: $0.range) }
        func bare(_ w: String) -> String {
            let t = w.trimmingCharacters(in: CharacterSet(charactersIn: ".-'’"))
            return t.range(of: "['’]s$", options: .regularExpression).map { String(t[..<$0.lowerBound]) } ?? t
        }
        func shaped(_ w: String) -> Bool {   // capitals after the first letter: "NYC", "U.N.", "SpaceX"
            // Each part of a compound on its own: "Sky-High" isn't shaped, "Sky-NYC" is.
            w.split(separator: "-").contains { $0.dropFirst().contains(where: \.isUppercase) }
        }
        func unknown(_ w: String) -> Bool {
            let b = bare(w)
            guard b.first?.isUppercase == true, !lexicon.isWord(b.lowercased(), language: language) else { return false }
            // A compound of dictionary words ("Sky-High", "Long-Term") isn't unknown; "Coca-Cola" is
            // still kept when the tagger calls it a name (below).
            let parts = b.split(separator: "-").map(String.init)
            return parts.count < 2 || parts.contains { $0.count >= 2 && !lexicon.isWord($0.lowercased(), language: language) }
        }
        func taggedName(_ i: Int) -> Bool {
            guard let range = Range(matches[i].range, in: title) else { return false }
            return tagger.tag(at: range.lowerBound, unit: .word, scheme: .nameType).0.map(nameTags.contains) ?? false
        }
        let sentenceStarts = Set(matches.indices.filter { i in
            i > 0 && ns.substring(with: NSRange(location: matches[i - 1].range.upperBound,
                                                 length: matches[i].range.location - matches[i - 1].range.upperBound))
                .contains(where: { WordCounter.sentenceBreaks.contains($0) })
        })
        var keep = words.enumerated().map { i, w in
            sentenceStarts.contains(i) || w.count < 2 || words[max(i - 1, 0)].hasSuffix(".") && i > 0
                || (!titleCase && (i > 0 || taggedName(i))) || w.first?.isUppercase != true || shaped(bare(w)) || unknown(w)
                || capitalized.contains(bare(w).lowercased())
                || (bare(w).contains("-") && taggedName(i))   // "Coca-Cola", "Rolls-Royce"
        }
        for (i, w) in words.enumerated() where !keep[i] && w.first?.isUppercase == true {
            // After a name only when that name never stands alone mid-sentence elsewhere: first names
            // don't ("Stephen Miller"), surnames do ("Epstein Bill" is about Epstein, not a Bill).
            let before = i > 0 && unknown(words[i - 1]) && !words[i - 1].contains(where: { "'’".contains($0) })
                && !capitalized.contains(bare(words[i - 1]).lowercased())
            let after = i + 1 < words.count && unknown(words[i + 1]) && !w.contains(where: { "'’".contains($0) })
            if (before || after) && taggedName(i) { keep[i] = true }
        }
        let out = NSMutableString(string: title)
        for (i, match) in matches.enumerated().reversed() where !keep[i] {
            out.replaceCharacters(in: match.range, with: words[i].lowercased())
        }
        return out as String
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
            existing.friendicaPosts += item.friendicaPosts
            existing.postAccounts += item.postAccounts
            existing.isName = existing.isName || item.isName
            for t in item.linkTitles where !existing.linkTitles.contains(t) { existing.linkTitles.append(t) }
            if let g = item.growth { existing.growth = max(existing.growth ?? 0, g) }
            byKey[match] = existing
        }
        return byKey.values.sorted { $0.score != $1.score ? $0.score > $1.score : $0.key < $1.key }
    }

    /// A full name whose headlines are all listed under one of its words is left out, so the cloud
    /// shows "Trump" once instead of "Trump" and "Donald Trump" with the same headlines (decision BE).
    /// A name stands on its own when its words don't trend apart ("Dan Patrick"), and only names
    /// (every word capitalized) fold: "Epstein files" stays. Run on `combine`'s list.
    public static func foldNamesIntoWords(_ items: [CloudItem]) -> [CloudItem] {
        let byKey = Dictionary(items.map { (matchKey($0.key), $0) }, uniquingKeysWith: { a, _ in a })
        return items.filter { item in
            guard item.kind == .word, item.key.contains(" "), !item.linkTitles.isEmpty else { return true }
            let words = item.display.split(separator: " ")
            guard words.count == item.key.split(separator: " ").count,
                  words.allSatisfy({ $0.first?.isUppercase == true }) else { return true }
            let titles = Set(item.linkTitles)
            return !item.key.split(separator: " ").contains { part in
                guard let other = byKey[String(part)] else { return false }
                return titles.isSubset(of: other.linkTitles)
            }
        }
    }

    static let lemmySource = "lemmy:"
    static let friendicaSource = "friendica:"

    /// The key used to match hashtags, words and phrases (also for hidden words): no spaces
    /// or hyphens ("Coca-Cola" = "#CocaCola").
    public static func matchKey(_ key: String) -> String { key.replacingOccurrences(of: "[ -]", with: "", options: .regularExpression) }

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
