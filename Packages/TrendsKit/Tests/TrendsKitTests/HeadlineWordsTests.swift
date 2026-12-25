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

private func words(_ titles: [String], lexicon: (any Lexicon)? = lexicon, names: Set<String> = []) -> [String: CloudItem] {
    let links = titles.enumerated().map { i, title in
        TrendLink(url: "\(i)", title: title, history: [TrendDay(day: now, uses: 10, accounts: 10)])
    }
    let items = TrendMerger().mergeLinkWords(["s": links], counter: WordCounter(languages: ["en"]), lexicon: lexicon,
                                             names: names, now: now)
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

// BD: names known from other days and from posts keep a dictionary word's capital in Title Case.
@Test func knownNamesKeepTheirCapitalInTitleCase() {
    let titles = ["Trump Announces Veto of Epstein Files Bill Minutes Before It Was to Become Law",
                  "European Union Hits Donald Trump Jr.’s Wedding Benefactor With Sanctions"]
    let without = words(titles)
    #expect(without["donald trump"] == nil)
    let with = words(titles, names: ["trump", "donald"])
    #expect(with["trump"]?.display == "Trump")
    #expect(with["donald trump"]?.display == "Donald Trump")
    #expect(with["donald"] == nil)   // folded into "Donald Trump"
}

@Test func nameEvidenceCountsMidSentenceCapitals() {
    let uses = NameEvidence.uses(titles: [
        "Congress overrides Trump’s veto of the Epstein files bill",
        "Bill Gates says the bill is bad for Trump",               // "Bill" starts the sentence: no evidence
        "House passes the bill. Trump vows another veto",          // "Trump" after ". " starts a sentence
        "Keep Praying",                                            // too short to tell
    ])
    #expect(uses["trump"] == NameEvidence.Uses(capital: 2, lower: 0))
    #expect(uses["bill"] == NameEvidence.Uses(capital: 0, lower: 3))
    #expect(uses["praying"] == nil)
}

@Test func nameEvidenceNeedsAMajorityAndTwoCapitals() {
    let day: TimeInterval = 86_400
    var evidence = NameEvidence()
    evidence.record(["trump": .init(capital: 1), "bill": .init(capital: 1, lower: 3), "noem": .init(capital: 1)], now: now)
    evidence.record(["trump": .init(capital: 1)], now: now)                 // same day: highest count, not the sum
    #expect(evidence.names().isEmpty)
    evidence.record(["trump": .init(capital: 1), "bill": .init(capital: 2)], now: now + day)
    #expect(evidence.names() == ["trump"])                                   // bill: 3 capitals, 3 lowercase
    evidence.record([:], now: now + 9 * day)                                 // older than 8 days: dropped
    #expect(evidence.days.count == 1 && evidence.names().isEmpty)
}

// BE: a full name whose headlines are all under one of its words is left out.
@Test func aFullNameFoldsIntoItsWordWhenItAddsNoHeadlines() {
    func item(_ key: String, _ display: String, _ titles: [String]) -> CloudItem {
        CloudItem(key: key, display: display, kind: .word, score: 1, accounts: 1, servers: [], direction: .steady, linkTitles: titles)
    }
    let items = [item("trump", "Trump", ["a", "b", "c"]),
                 item("donald trump", "Donald Trump", ["a", "b"]),
                 item("dan patrick", "Dan Patrick", ["d"]),
                 item("epstein", "Epstein", ["a", "e"]),
                 item("epstein files", "Epstein files", ["a"]),
                 item("stephen miller", "Stephen Miller", ["f", "g"]),
                 item("miller", "Miller", ["f"])]
    let keys = Set(TrendMerger.foldNamesIntoWords(items).map(\.key))
    #expect(!keys.contains("donald trump") && keys.contains("trump"))
    #expect(keys.contains("dan patrick"))       // its words don't trend apart
    #expect(keys.contains("epstein files"))     // not a name
    #expect(keys.contains("stephen miller"))    // has a headline "Miller" doesn't
}

// "Sky-High" is two dictionary words, not a name ("Sky" and "High" were names before).
@Test func compoundsOfDictionaryWordsAreNotNames() {
    let keys = Set(words(["How Arbitration Firms Are Setting Sky-High Prices for Medical Care",
                          "Long-Term Care Costs Keep Rising in Every State"]).keys)
    #expect(!keys.contains("sky") && !keys.contains("high") && !keys.contains("long"))
}

@Test func pluralAbbreviationsFromPostsAreNotNames() {
    var result = WordCounter.Result()
    for (key, display) in [("ceos", "CEOs"), ("nasa", "NASA")] {
        result.accounts[key] = ["a", "b", "c"]
        result.displays[key] = [display: 3]
        result.nameUses[key] = 3
        result.soloNameAccounts[key] = ["a", "b", "c"]
    }
    let keys = Set(PostWords.select(result, backed: []).map(\.key))
    #expect(keys == ["nasa"])
}

@Test func twoNamesShownApartJoinWhenWrittenTogether() {
    var result = WordCounter.Result()
    func add(_ key: String, _ display: String, _ users: [String], name: Bool = true) {
        result.accounts[key] = Set(users)
        result.displays[key] = [display: users.count]
        if name { result.nameUses[key] = users.count; result.soloNameAccounts[key] = Set(users) }
    }
    add("luigi", "Luigi", ["a", "b", "c", "d"])
    add("mangione", "Mangione", ["c", "d", "e", "f"])
    add("luigi mangione", "Luigi Mangione", ["c", "d", "g"])
    add("trump", "Trump", ["a", "b", "c", "d", "e"])
    add("donald trump", "Donald Trump", ["a", "b", "c"])
    add("department", "Department", ["a", "b", "c"])
    let words = PostWords.select(result, backed: [])
    let byKey = Dictionary(uniqueKeysWithValues: words.map { ($0.key, $0) })
    #expect(byKey["luigi mangione"]?.accounts == 7 && byKey["luigi"] == nil && byKey["mangione"] == nil)
    #expect(byKey["trump"] != nil && byKey["donald trump"] == nil)   // "Donald" isn't shown alone: Trump stays
    #expect(byKey["department"] == nil)            // a name part only
}

@Test func oneCapitalDoesNotMakeAName() {
    // "Night" is capitalized mid-sentence here, but it's a dictionary word and not known as a name.
    let titles = ["We had a silent and wholly Night here in Omaha", "The people at DHS met with Trump again today"]
    let found = words(titles, names: ["trump"])
    #expect(found["night"]?.isName == false)
    #expect(found["omaha"]?.isName == true)   // not a word in lowercase
    #expect(found["trump"]?.isName == true)   // usually written with a capital
    #expect(found["dhs"]?.isName == true)     // capitals inside
}

@Test func hyphenatedNamesAreOneWord() {
    func keys(_ text: String, _ language: String = "en", known: Set<String> = []) -> [String] {
        var counter = WordCounter(languages: [language])
        counter.knownNames = known
        return counter.words(in: text, language: language).map(\.key)
    }
    #expect(keys("I like Coca-Cola's new can").contains("coca-cola"))
    #expect(keys("Jean-Luc Picard left").contains("jean-luc"))
    #expect(keys("The Boycott of Chick\u{2011}Fil\u{2011}A continues").contains("chick-fil-a"))
    // Two names, a compound with a name in it, a prefix, and German compounds stay separate words.
    #expect(keys("The Trump-Putin meeting", known: ["trump", "putin"]).contains("putin"))
    #expect(keys("a Trump-Era rule", known: ["trump"]).contains("trump"))
    #expect(keys("a Brooklyn-based shop").contains("brooklyn"))
    #expect(!keys("the Anti-Smoker league").contains("anti-smoker"))
    #expect(keys("Der Iran-Krieg geht weiter", "de").contains("iran"))
    #expect(keys("Die Wahl in Sachsen-Anhalt", "de").contains("sachsen-anhalt"))
    // Positions stay adjacent, so a phrase can still start with it.
    let found = WordCounter(languages: ["en"]).words(in: "The Coca-Cola bottle was red and heavy", language: "en").prefix(2)
    #expect(found.map(\.key) == ["coca-cola", "bottle"] && found[1].index == found[0].index + 1)
}

@Test func hyphenatedNameTakesTheHeadline() {
    let found = words(["The Boycott of Chick-Fil-A continues across the whole country now", "A Sky-High Price for Medical Care"])
    #expect(found["chick-fil-a"]?.isName == true && found["chick-fil-a"]?.display == "Chick-Fil-A")
    #expect(found["fil"] == nil && found["chick"] == nil && found["sky-high"] == nil)
    #expect(TrendMerger.matchKey("chick-fil-a") == "chickfila")   // = #ChickFilA
}
