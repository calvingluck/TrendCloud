import AppKit
import Foundation
import NaturalLanguage
import TrendsKit

/// The Mac's spell checker as a Lexicon, with word-embedding vocabularies as "common word" lists.
final class SpellCheckerLexicon: Lexicon, @unchecked Sendable {
    private let checker = NSSpellChecker.shared
    private var embeddings: [String: NLEmbedding?] = [:]
    private var cache: [String: Bool] = [:]

    init(languages: [String]) {
        // Dictionaries load lazily: the first checks of a language can say "misspelled".
        for language in Set(languages) {
            for _ in 0..<50 where !check("the", "en") || !checker.availableLanguages.contains(language) { usleep(20_000) }
            _ = check("test", language)
            usleep(200_000)
        }
    }

    private func check(_ word: String, _ language: String) -> Bool {
        checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false,
                              inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
    }

    func isWord(_ word: String, language: String) -> Bool {
        let key = language + "|" + word
        if let hit = cache[key] { return hit }
        let ok = check(word, language)
        cache[key] = ok
        return ok
    }

    func isCommon(_ word: String, language: String) -> Bool? {
        if embeddings[language] == nil { embeddings[language] = NLEmbedding.wordEmbedding(for: NLLanguage(language)) }
        guard let embedding = embeddings[language] ?? nil else { return nil }   // no frequency data
        return embedding.contains(word) || embedding.contains(word.prefix(1).uppercased() + word.dropFirst())
    }
}

enum GuessTrial {
    static func run(servers: [String]) async {
        var casing = HashtagCasing()
        var tagLanguages: [String: [String: Int]] = [:]
        func note(_ posts: [Status]) {
            casing.add(posts)
            for post in posts {
                for spelling in Set(HashtagCasing.spellings(in: post.content)) {
                    tagLanguages[spelling.lowercased(), default: [:]][post.language ?? "en", default: 0] += 1
                }
            }
        }
        var trendTags: [String] = []
        for host in servers {
            let client = MastodonClient(host: host)
            if let tags = try? await client.trendTags() { trendTags += tags.map { $0.name.lowercased() } }
            if let posts = try? await client.publicTimeline(local: true) { note(posts) }
            if let posts = try? await client.publicTimeline(local: false) { note(posts) }
        }
        // Tag feeds for trend tags still without capitals (one server each, up to 30).
        var lookups = 0
        let firstClient = MastodonClient(host: servers.first { $0 != "mastodon.art" } ?? servers[0])
        for tag in Set(trendTags).sorted() where casing.needsLookup(tag) && lookups < 30 {
            if let posts = try? await firstClient.tagTimeline(tag) { note(posts); casing.markLookedUp(tag); lookups += 1 }
        }

        let languagesSeen = Set(tagLanguages.values.flatMap(\.keys)).union(["en"])
        let lexicon = SpellCheckerLexicon(languages: Array(languagesSeen))
        let guesser = HashtagGuesser(lexicon: lexicon)
        func languages(_ tag: String) -> [String] {
            let ranked = (tagLanguages[tag] ?? [:]).sorted { $0.value > $1.value }.map(\.key)
                .map { String($0.prefix(2)) }
            var out: [String] = []
            for l in ranked.prefix(2) + ["en"] where !out.contains(l) { out.append(l) }
            return out
        }

        // 1. Answer key: tags people capitalize. Lowercase them, guess, and compare where the
        // words start: same starts = right ("AiArt" for "AIArt" reads the same); a start in the
        // middle of a word = wrong split (bad); fewer starts = missed split (mild).
        var right = 0, bad = 0, missed = 0, total = 0
        var badLines: [String] = [], missedLines: [String] = []
        for tag in casing.counts.keys.sorted() {
            let truth = casing.display(tag)
            guard truth != truth.lowercased(), truth != truth.uppercased(), tag.count >= 4 else { continue }
            total += 1
            let g = guesser.guess(tag, languages: languages(tag))
            let t = HashtagGuesser.wordStarts(truth), q = HashtagGuesser.wordStarts(g.spelling)
            if t == q { right += 1 }
            else if !q.isSubset(of: t) { bad += 1; badLines.append("  ✗ \(truth)  guessed \(g.spelling)  [\(g.language)]") }
            else { missed += 1; missedLines.append("  · \(truth)  guessed \(g.spelling)\(g.note.map { " (\($0))" } ?? "")") }
        }
        print("ANSWER KEY: \(total) hashtags that people capitalize, guessed from lowercase")
        print("  right breaks \(right) (\(pct(right, total))), wrong split \(bad) (\(pct(bad, total))), missed split \(missed) (\(pct(missed, total)))")
        print("WRONG SPLITS (first 40):"); for line in badLines.prefix(40) { print(line) }
        print("MISSED SPLITS (first 25):"); for line in missedLines.prefix(25) { print(line) }

        // 2. Today's tags that nobody capitalized: what the guess would show.
        print("\nTODAY'S ALL-LOWERCASE TAGS")
        let lowercaseTags = casing.counts.keys.filter { casing.display($0) == $0 }.sorted()
        for tag in lowercaseTags {
            let g = guesser.guess(tag, languages: languages(tag))
            print("  #\(tag) → #\(g.spelling)\(g.note.map { "  (\($0))" } ?? "")  [\(g.language)]")
        }
    }

    static func pct(_ a: Int, _ b: Int) -> String { b == 0 ? "—" : "\(Int((Double(a) / Double(b) * 100).rounded()))%" }
}
