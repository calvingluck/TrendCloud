import Foundation
import TrendsKit

/// Headline words, for tuning the word rules: `--headlines <file.json>` fetches today's trending
/// links (and Lemmy's top posts) and saves them; `--headlines-from <file.json>` replays a saved file.
/// Both print the words the cloud would get from headlines.
struct HeadlineSample: Codable {
    struct Link: Codable { var title: String; var provider: String?; var accounts: Int }
    var servers: [String: [Link]]
    var lemmy: [Link]   // accounts = votes

    func trendLinks(now: Date) -> [String: [TrendLink]] {
        servers.mapValues { links in
            links.map { TrendLink(url: "https://example.com/\(abs($0.title.hashValue))", title: $0.title, providerName: $0.provider,
                                  history: [TrendDay(day: now, uses: $0.accounts, accounts: $0.accounts)]) }
        }
    }

    func lemmyLinks(now: Date) -> [TrendLink] {
        lemmy.map { TrendLink(url: "https://lemmy.example/\(abs($0.title.hashValue))", title: $0.title,
                              history: [TrendDay(day: now, uses: 0, accounts: max($0.accounts, 1))]) }
    }
}

func fetchHeadlines(_ servers: [String]) async -> HeadlineSample {
    var sample = HeadlineSample(servers: [:], lemmy: [])
    let now = Date.now
    for host in servers {
        do {
            let links = try await MastodonClient(host: host).trendLinks()
            sample.servers[host] = links.map {
                .init(title: $0.title, provider: $0.providerName, accounts: Int(Blend.accounts($0.history, now: now).rounded()))
            }
        } catch { print("! \(host): \(error)") }
    }
    do {
        let posts = LemmyClient.usable(try await LemmyClient().topPosts())
        sample.lemmy = posts.map { .init(title: $0.post.name, provider: nil, accounts: $0.counts.score) }
    } catch { print("! lemmy: \(error)") }
    return sample
}

func printHeadlineWords(_ sample: HeadlineSample, counter: WordCounter, top: Int) {
    let now = Date.now
    let lexicon = SpellCheckerLexicon(languages: Array(counter.languages))
    let items = TrendMerger().mergeLinkWords(sample.trendLinks(now: now), lemmyLinks: sample.lemmyLinks(now: now),
                                             counter: counter, lexicon: lexicon, now: now)
    if let filter = ProcessInfo.processInfo.environment["HEADLINE_DEBUG"] {
        let titles = (sample.servers.values.flatMap { $0 } + sample.lemmy).map(\.title)
        let capitalized = TrendMerger.capitalizedMidSentence(titles)
        for title in Set(titles) where title.localizedCaseInsensitiveContains(filter) {
            let text = TrendMerger.sentenceCase(title, language: "en", lexicon: lexicon, capitalized: capitalized)
            let words = counter.words(in: text, language: "en")
            print("» \(text)")
            print("  " + (words + Phrases.pairs(words)).map { "\($0.display)\($0.isName ? "*" : "")\($0.isNoun ? "n" : "")\($0.isAdjective ? "a" : "")" }.joined(separator: " "))
        }
    }
    let total = sample.servers.values.map(\.count).reduce(0, +)
    print("\(total) headlines from \(sample.servers.count) servers, \(sample.lemmy.count) Lemmy posts → \(items.count) words")
    func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
    for (i, w) in items.prefix(top).enumerated() {
        let lemmy = w.lemmyPosts > 0 ? " +\(w.lemmyPosts) Lemmy" : ""
        let example = w.linkTitles.first.map { "  “\($0.prefix(55))”" } ?? ""
        print("  \(pad("\(i + 1).", 4)) \(pad(w.display, 22)) \(String(format: "%5.2f", w.score))  \(pad("\(w.accounts) acc", 8)) \(w.linkTitles.count) title(s)\(lemmy)\(example)")
    }
}
