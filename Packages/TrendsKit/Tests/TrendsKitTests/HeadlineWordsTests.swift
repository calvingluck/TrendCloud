import Foundation
import Testing
@testable import TrendsKit

/// Every word is in the dictionary except these names (the spell checker says "noem" is no word).
private struct AllWordsBut: Lexicon {
    let names: Set<String>
    func isWord(_ word: String, language: String) -> Bool { !names.contains(word.lowercased()) }
    func isCommon(_ word: String, language: String) -> Bool? { nil }
}

private let now = Date(timeIntervalSince1970: 1_797_000_000)
private let lexicon = AllWordsBut(names: ["noem", "nvidia", "york", "epstein", "renee", "stephen", "omaha"])

private func words(_ titles: [String], lexicon: (any Lexicon)? = lexicon) -> [String: CloudItem] {
    let links = titles.enumerated().map { i, title in
        TrendLink(url: "\(i)", title: title, history: [TrendDay(day: now, uses: 10, accounts: 10)])
    }
    let items = TrendMerger().mergeLinkWords(["s": links], counter: WordCounter(languages: ["en"]), lexicon: lexicon, now: now)
    return Dictionary(uniqueKeysWithValues: items.map { ($0.key, $0) })
}

@Test func titleCaseHeadlinesAreReadInSentenceCase() {
    let titles = ["Prominent Scientists Urge U.N. to Confront Fossil Fuel Industry",
                  "Democrats Say Homeland Security Steered $1.4 Billion to Noem Supporter",
                  "New York’s Attorney General Opens Investigation Into Nvidia",
                  "The EPA Spent $273M on Lead Cleanup in Omaha. Our New Test Results Suggest More Work"]
    let keys = Set(words(titles).keys)
    #expect(!keys.contains("fossil") && !keys.contains("security"))   // dictionary words, no other evidence
    #expect(keys.contains("noem") && !keys.contains("noem supporter"))
    #expect(keys.contains("new york") && keys.contains("nvidia"))
    #expect(keys.contains("omaha") && keys.contains("epa"))
    // Without a dictionary (widgets) the tagger decides, as before.
    #expect(words(titles, lexicon: nil).keys.contains("fossil"))
}

@Test func aCapitalInAnotherHeadlineMakesADictionaryWordAName() {
    let titles = ["Senate Overrides Trump Veto of Epstein Bill",
                  "Congress overrides Trump’s veto of the Epstein files enforcement bill"]
    let items = words(titles)
    #expect(items["trump"]?.display == "Trump")
    #expect(items["congress"] != nil)
    #expect(TrendMerger.sentenceCase(titles[0], language: "en", lexicon: lexicon,
                                     capitalized: TrendMerger.capitalizedMidSentence(titles))
            == "senate overrides Trump veto of Epstein bill")   // a Title Case first word needs evidence too
}

@Test func phrasesNeedANounAfterANameNounOrAdjective() {
    let titles = ["Trump vetoes Epstein files enforcement bill before it can become law",
                  "Congress overrides Trump’s veto of the Epstein files enforcement bill, which becomes law"]
    let keys = Set(words(titles).keys)
    #expect(keys.contains("epstein file"))             // the run's opening pair
    #expect(!keys.contains("file enforcement") && !keys.contains("enforcement bill"))
    #expect(!keys.contains("become law") && !keys.contains("override trump"))
    #expect(words(titles)["epstein file"]?.display == "Epstein files")   // as written, not the base form
}

@Test func genericNounsAndNounsFromDifferentStoriesStayOut() {
    let titles = ["Microsoft: Users may need to reinstall Windows to fix update failures",
                  "Google is limiting search results for users who aren’t signed in",
                  "Birds Take Flight Over the River Delta",
                  "Volunteers count birds at the lake"]
    let keys = Set(words(titles).keys)
    #expect(!keys.contains("user") && !keys.contains("result"))   // generic
    #expect(!keys.contains("bird"))                                // 2 headlines, nothing else in common
    #expect(keys.contains("microsoft") && keys.contains("google"))
}

@Test func midSentenceCapitalsAreNames() {
    let keys = Set(words(["Stephen Miller served in Renee Good lawsuit for violating KKK act",
                          "American Cops", "Keep Praying"]).keys)
    #expect(keys.contains("stephen miller") && keys.contains("renee") && keys.contains("kkk"))
    #expect(!keys.contains("cop") && !keys.contains("praying") && !keys.contains("pray"))   // too short to tell
}
