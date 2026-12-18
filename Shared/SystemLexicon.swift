#if !os(watchOS)   // no spell checker on the Watch (it gets its words from the iPhone)
import Foundation
import NaturalLanguage
import TrendsKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The system spell checker as a dictionary for hashtag-capital guesses (decision AC), with
/// word-embedding vocabularies as the "common word" lists. Spell checkers are used on the
/// main thread only.
nonisolated final class SystemLexicon: Lexicon, @unchecked Sendable {
    private let lock = NSLock()
    private var cache: [String: Bool] = [:]
    private var embeddings: [String: NLEmbedding?] = [:]

    /// Spell-checker dictionaries load lazily: early checks can say "misspelled", and a guess
    /// is kept once made. Waits (up to 2 s per language) until a known word passes.
    func warmUp(_ languages: [String]) async {
        let samples = ["en": "the", "de": "und", "fr": "les", "es": "los", "it": "che", "pt": "que", "fi": "ja"]
        for language in Set(languages) {
            let sample = samples[language] ?? "a"
            for _ in 0..<20 {
                if await MainActor.run(body: { Self.check(sample, language) }) { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func isWord(_ word: String, language: String) -> Bool {
        let key = language + "|" + word
        lock.lock(); let hit = cache[key]; lock.unlock()
        if let hit { return hit }
        let ok = Thread.isMainThread ? MainActor.assumeIsolated { Self.check(word, language) }
                                      : DispatchQueue.main.sync { Self.check(word, language) }
        lock.lock(); cache[key] = ok; lock.unlock()
        return ok
    }

    func isCommon(_ word: String, language: String) -> Bool? {
        lock.lock(); defer { lock.unlock() }
        if embeddings[language] == nil { embeddings[language] = NLEmbedding.wordEmbedding(for: NLLanguage(language)) }
        guard let embedding = embeddings[language] ?? nil else { return nil }
        return embedding.contains(word) || embedding.contains(word.prefix(1).uppercased() + word.dropFirst())
    }

    @MainActor private static func check(_ word: String, _ language: String) -> Bool {
        #if canImport(UIKit)
        // UITextChecker wants a full language code ("en_US"); take the first one for the language.
        guard let code = UITextChecker.availableLanguages.first(where: { $0 == language || $0.hasPrefix(language + "_") })
        else { return false }
        let range = NSRange(location: 0, length: (word as NSString).length)
        return UITextChecker().rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false,
                                                     language: code).location == NSNotFound
        #else
        return NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: language, wrap: false,
                                                   inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        #endif
    }
}
#endif
