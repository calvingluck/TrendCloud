import Testing
@testable import TrendsKit

private struct WordList: Lexicon {
    let words: [String: Set<String>]
    let common: [String: Set<String>]
    func isWord(_ word: String, language: String) -> Bool { words[language]?.contains(word) ?? false }
    func isCommon(_ word: String, language: String) -> Bool? {
        guard let list = common[language] else { return nil }
        return list.contains(word.lowercased())
    }
}

private let lexicon = WordList(
    words: ["en": ["listening", "club", "silent", "sunday", "for", "gaza", "Gaza", "the", "therapist", "rapist",
                   "art", "dog", "dogs", "of", "mastodon", "is", "in"],
            "de": ["Sachsen", "Anhalt"],
            "fi": ["itsenäisyyspäivä", "päivä"]],
    common: ["en": ["listening", "club", "silent", "sunday", "for", "the", "art", "dog", "dogs", "of", "is", "in"]])
private let guesser = HashtagGuesser(lexicon: lexicon)

@Test func splitsIntoDictionaryWords() {
    #expect(guesser.guess("listeningclub", languages: ["en"]).spelling == "ListeningClub")
    #expect(guesser.guess("silentsunday", languages: ["en"]).spelling == "SilentSunday")
    #expect(guesser.guess("dogsofmastodon", languages: ["en"]).spelling == "DogsOfMastodon")
}

@Test func usesThePostsLanguageAndCapitalizedNouns() {
    #expect(guesser.guess("sachsenanhalt", languages: ["de", "en"]).spelling == "SachsenAnhalt")
}

@Test func findsWordsWithoutTheirUmlauts() {
    // A Finnish compound is one word: only its first letter is capitalized, no letters change.
    #expect(guesser.guess("itsenaisyyspaiva", languages: ["fi", "en"]).spelling == "Itsenaisyyspaiva")
}

@Test func oneUnknownWordOfFourLettersIsAllowed() {
    #expect(guesser.guess("fediforgaza", languages: ["en"]).spelling == "FediForGaza")
}

@Test func acronymsAreWrittenInCapitals() {
    #expect(guesser.guess("aiart", languages: ["en"]).spelling == "AIArt")
}

@Test func neverProducesABlockedWord() {
    let g = guesser.guess("therapist", languages: ["en"])
    #expect(g.spelling == "Therapist")
    #expect(!g.spelling.contains("Rapist"))
}

@Test func unsureGuessesOnlyCapitalizeTheFirstLetter() {
    let g = guesser.guess("qzxvbrkl", languages: ["en"])
    #expect(g.spelling == "Qzxvbrkl" && g.note != nil)
}

@Test func wordStartsFromCapitals() {
    #expect(HashtagGuesser.wordStarts("AIArt") == [0, 2])
    #expect(HashtagGuesser.wordStarts("VolunteerATVShow") == [0, 9, 12])
    #expect(HashtagGuesser.wordStarts("SilentSunday") == [0, 6])
}
