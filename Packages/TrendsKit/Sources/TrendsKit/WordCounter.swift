import Foundation
import NaturalLanguage

public struct CountedWord: Sendable, Equatable {
    public let key: String      // lowercased base form
    public var display: String
    public var isName = false   // person, place or organization ("Schumer", "SpaceX")
    public var isNoun = false
    public var isAdjective = false
    public var index = 0        // token position in the text; adjacent words differ by 1
    /// The word as written ("Files"); phrases show it, in lowercase unless a name ("Epstein files").
    public var surface = ""
    /// The first word of a sentence, where a capital says nothing about names.
    public var startsSentence = false

    public var isPhrase: Bool { key.contains(" ") }
    /// The single-word keys of a phrase ("chuck schumer" → ["chuck", "schumer"]).
    public var parts: [String] { key.split(separator: " ").map(String.init) }
}

/// Two-word phrase rules (decided 2026-12-06).
public enum Phrases {
    /// Adjacent pairs that can be phrases: two names ("White House", "Chuck Schumer"),
    /// or a noun after a name, noun or adjective ("press secretary"; not "become law" or
    /// "override Trump"). Stop words between two words break the pair, because they take a
    /// token position. Words in a row form runs, and a name after another word starts a new run
    /// ("Trump vetoes | Epstein files enforcement bill"); pairs stay inside a run. In a run of 3+
    /// only pairs of names and the run's opening pair ("Epstein files", "climate change") are
    /// taken, so it doesn't break into "files enforcement" and "enforcement bill".
    public static func pairs(_ words: [CountedWord]) -> [CountedWord] {
        var runs: [[CountedWord]] = []
        for w in words {
            if let last = runs.last?.last, w.index == last.index + 1, !(w.isName && !last.isName) {
                runs[runs.count - 1].append(w)
            } else {
                runs.append([w])
            }
        }
        func shown(_ w: CountedWord) -> String { w.isName ? w.display : (w.surface.isEmpty ? w.display : w.surface.lowercased()) }
        return runs.flatMap { run in
            zip(run, run.dropFirst()).enumerated().compactMap { i, pair -> CountedWord? in
                let (a, b) = pair
                guard a.key != b.key else { return nil }
                let names = a.isName && b.isName
                guard names || (b.isNoun && (a.isName || a.isNoun || a.isAdjective)) else { return nil }
                if !names, run.count >= 3, i > 0 { return nil }
                return CountedWord(key: a.key + " " + b.key,
                                   display: shown(a) + " " + shown(b),   // names keep capitals ("TikTok settlement")
                                   isName: names, isNoun: true, index: a.index)
            }
        }
    }

    /// A single word folds into a phrase when at least this share of its uses are inside it.
    public static let absorbShare = 0.8
    /// Posts: a phrase needs this many accounts, and must cover at least half the uses of its rarer word.
    public static let minimumAccounts = 3
    public static let minimumTogether = 0.5
}

/// Counts words in posts (design decision L): each word once per account per window,
/// base forms, no links, @mentions, hashtags, numbers, words under 3 letters or common words;
/// only the chosen languages (default: the device's own language).
public struct WordCounter: Sendable {
    public let languages: Set<String>
    /// List posts from `indexable: false` accounts under a word (off by default, decision Z).
    /// Their words are counted either way.
    public let listNonIndexable: Bool
    /// Count and list replies and quote posts (decision AL: both off by default).
    public var includeReplies = false
    public var includeQuotes = false
    /// Words known as names on their own (`NameEvidence`), so "Trump-Putin" stays two names.
    public var knownNames: Set<String> = []

    public init(languages: Set<String> = WordCounter.deviceLanguages(), listNonIndexable: Bool = false,
                includeReplies: Bool = false, includeQuotes: Bool = false) {
        self.languages = languages
        self.listNonIndexable = listNonIndexable
        self.includeReplies = includeReplies
        self.includeQuotes = includeQuotes
    }

    public static func deviceLanguages() -> Set<String> {
        let code = Locale.preferredLanguages.first.map { Locale(identifier: $0).language.languageCode?.identifier ?? "en" } ?? "en"
        return [code]
    }

    public struct Result: Sendable {
        /// word key → accounts that used it
        public var accounts: [String: Set<String>] = [:]
        public var displays: [String: [String: Int]] = [:]
        /// word key → uses tagged as a name (a word is a name when at least half its uses are, AZ)
        public var nameUses: [String: Int] = [:]
        /// word key → accounts that used it as a name on its own, not inside a longer name
        /// ("House" in "the House voted", not in "White House"; AZ)
        public var soloNameAccounts: [String: Set<String>] = [:]
        public var statusesPerWord: [String: [String]] = [:]   // newest post URLs (≤ 50)
        public var counted = 0
        public var notListed = 0                               // counted, but posts not listed (not indexable)
        public var skipped: [String: Int] = [:]                 // reason → posts

        /// Words and phrases by accounts. Phrases that pass the rules absorb single words
        /// used mostly inside them (`absorbs` lists those words; their posts belong to the phrase).
        /// Tagged as a name in at least half of its uses.
        public func isName(_ key: String) -> Bool {
            let uses = displays[key]?.values.reduce(0, +) ?? 0
            return uses > 0 && 2 * (nameUses[key] ?? 0) >= uses
        }

        public func ranked() -> [(display: String, key: String, accounts: Int, absorbs: [String])] {
            var phrases: [String: Set<String>] = [:]
            for (key, set) in accounts where key.contains(" ") {
                let parts = key.split(separator: " ").map(String.init)
                let rarer = parts.map { accounts[$0]?.count ?? 0 }.min() ?? 0
                if set.count >= Phrases.minimumAccounts, Double(set.count) >= Phrases.minimumTogether * Double(rarer) {
                    phrases[key] = set
                }
            }
            var absorbed: [String: [String]] = [:]   // phrase → words
            var gone: Set<String> = []
            for (phrase, set) in phrases {
                for part in phrase.split(separator: " ").map(String.init) {
                    let total = accounts[part]?.count ?? 0
                    if total > 0, Double(set.count) >= Phrases.absorbShare * Double(total) {
                        absorbed[phrase, default: []].append(part)
                        gone.insert(part)
                    }
                }
            }
            return accounts.compactMap { key, set in
                if key.contains(" ") ? phrases[key] == nil : gone.contains(key) { return nil }
                let display = displays[key]?.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? key
                return (display, key, set.count, absorbed[key] ?? [])
            }
            .sorted { $0.accounts != $1.accounts ? $0.accounts > $1.accounts : $0.key < $1.key }
        }
    }

    /// Why a post is left out, or nil to count it (decision F).
    public func skipReason(_ status: Status) -> String? {
        if !status.spoilerText.isEmpty { return "content warning" }
        if status.sensitive { return "sensitive" }
        if status.account.note?.lowercased().contains("#nobot") == true { return "#nobot" }
        if status.account.bot == true { return "bot" }
        if status.isReply && !includeReplies { return "reply" }
        if status.isQuote && !includeQuotes { return "quote" }
        let language = status.language ?? Self.detectLanguage(Self.plainText(status.content))
        guard let language, languages.contains(language) else { return "other language" }
        return nil
    }

    public func count(_ statuses: [Status]) -> Result {
        var result = Result()
        for status in statuses {
            if let reason = skipReason(status) { result.skipped[reason, default: 0] += 1; continue }
            result.counted += 1
            let listable = listNonIndexable || status.account.indexable != false
            if !listable { result.notListed += 1 }
            let text = Self.plainText(status.content)
            let language = status.language ?? Self.detectLanguage(text)
            let found = words(in: text, language: language)
            let terms = found + Phrases.pairs(found)
            for word in Set(terms.map(\.key)) {
                result.accounts[word, default: []].insert(status.account.id)
                if listable, let url = status.url, (result.statusesPerWord[word]?.count ?? 0) < 50 {
                    result.statusesPerWord[word, default: []].append(url)
                }
            }
            let nameIndexes = Set(found.filter(\.isName).map(\.index))
            for word in terms {
                result.displays[word.key, default: [:]][word.display, default: 0] += 1
                if word.isName { result.nameUses[word.key, default: 0] += 1 }
            }
            for word in found where word.isName
                && !nameIndexes.contains(word.index - 1) && !nameIndexes.contains(word.index + 1) {
                result.soloNameAccounts[word.key, default: []].insert(status.account.id)
            }
        }
        return result
    }

    public func words(in text: String, language: String?) -> [CountedWord] {
        let lang = language ?? Self.detectLanguage(text) ?? "en"
        let nlLanguage = NLLanguage(rawValue: lang)
        let stop = StopWords.list[lang] ?? []
        let generic = StopWords.genericNouns[lang] ?? []
        let tagger = NLTagger(tagSchemes: [.lemma, .nameType, .lexicalClass])
        tagger.string = text
        tagger.setLanguage(nlLanguage, range: text.startIndex..<text.endIndex)
        let names: Set<NLTag> = [.personalName, .placeName, .organizationName]
        var out: [CountedWord] = []
        var index = -1
        var sentenceStart = true
        var compounds = hyphenatedNames(in: text, language: lang, tagger: tagger)[...]
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lemma,
                             options: [.omitWhitespace]) { tag, range in  // punctuation takes a position, so it breaks phrases
            // A name with hyphens is one word at its first piece; its other pieces are skipped.
            while let first = compounds.first, first.range.upperBound <= range.lowerBound { compounds.removeFirst() }
            if let compound = compounds.first, compound.range.contains(range.lowerBound) {
                guard range.lowerBound == compound.range.lowerBound else { return true }
                index += 1
                let name = text[compound.range].replacingOccurrences(of: "\u{2011}", with: "-")
                out.append(CountedWord(key: name.lowercased(), display: name, isName: compound.isName, isNoun: true,
                                       index: index, surface: name, startsSentence: sentenceStart))
                sentenceStart = false
                return true
            }
            let word = String(text[range])
            index += 1
            let startsSentence = sentenceStart && word.contains(where: \.isLetter)
            if word.contains(where: { $0.isLetter || $0.isNumber }) { sentenceStart = false }
            if word.contains(where: { Self.sentenceBreaks.contains($0) }) { sentenceStart = true }
            guard word.count >= 3, word.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }) else { return true }
            let lemma = tag?.rawValue ?? word
            let key = lemma.lowercased()
            guard key.count >= 3 else { return true }
            // Names keep their capitals ("Schumer", "SpaceX"); other words are shown in lowercase,
            // so Title Case headlines don't produce "Nearly" or "Retire".
            let (nameTag, _) = tagger.tag(at: range.lowerBound, unit: .word, scheme: .nameType)
            let isName = nameTag.map(names.contains) ?? false
                || (word.dropFirst().contains(where: \.isUppercase) && word.contains(where: \.isLowercase))
            if stop.contains(key) || stop.contains(word.lowercased()) {
                // A capitalized stop word inside a name stays ("New York", "Renee Good").
                let previousIsName = out.last.map { $0.isName && $0.index == index - 1 } ?? false
                guard isName, word.first?.isUppercase == true,
                      previousIsName || Self.nextIsName(tagger, text, after: range) else { return true }
            }
            // Generic nouns ("user", "result", "minute") say nothing about a story.
            if !isName, generic.contains(key) { return true }
            // Other words show as written, in lowercase ("files"; the key is the base form "file").
            let display = isName ? word : word.lowercased()
            let (lexical, _) = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lexicalClass)
            out.append(CountedWord(key: key, display: display, isName: isName, isNoun: lexical == .noun,
                                   isAdjective: lexical == .adjective, index: index,
                                   surface: word, startsSentence: startsSentence))
            return true
        }
        return out
    }

    /// Names written with hyphens that are one word: "Coca-Cola", "Jean-Luc", "Chick-Fil-A". The tagger marks
    /// the hyphens of those it knows as part of the name (not in "Trump-Putin" or "Iran-Krieg"). Others need a capital in
    /// every piece, no piece that's a name by itself, and no "Anti-", "Non-" …; not in languages that
    /// join ordinary words this way. Anything else ("Brooklyn-based") stays separate words.
    private func hyphenatedNames(in text: String, language: String, tagger: NLTagger) -> [(range: Range<String.Index>, isName: Bool)] {
        guard text.contains(where: { $0 == "-" || $0 == "\u{2011}" }) else { return [] }
        let names: Set<NLTag> = [.personalName, .placeName, .organizationName]
        return text.ranges(of: Self.hyphenated).compactMap { range in
            // Not inside a handle, hashtag, address or longer mix of letters and numbers.
            if range.lowerBound > text.startIndex {
                let before = text[text.index(before: range.lowerBound)]
                if before.isLetter || before.isNumber || "@#_./-\u{2011}".contains(before) { return nil }
            }
            let pieces = text[range].split(whereSeparator: { $0 == "-" || $0 == "\u{2011}" }).map(String.init)
            guard pieces.first?.first?.isUppercase == true, pieces.last?.first?.isUppercase == true,
                  pieces.allSatisfy({ $0.first!.isUppercase || $0.count <= 3 }),   // "Mantes-la-Jolie"
                  !Self.prefixes.contains(pieces[0].lowercased()) else { return nil }
            let known = pieces.count { knownNames.contains($0.lowercased()) }
            let marked = text[range].indices.allSatisfy { i in
                text[i].isLetter || tagger.tag(at: i, unit: .word, scheme: .nameType).0.map(names.contains) == true
            }
            if marked { return known == pieces.count ? nil : (range, true) }
            guard known == 0, !Self.compounding.contains(language) else { return nil }
            return (range, false)   // a headline's capital inside a sentence still makes it a name
        }
    }

    nonisolated(unsafe) private static let hyphenated = /\p{L}+(?:[\-\u{2011}]\p{L}+)+(?![\p{L}\p{N}_\/\-])/
    private static let prefixes: Set<String> = ["anti", "pro", "non", "pre", "post", "ex", "co", "self", "semi", "mid", "all"]
    private static let compounding: Set<String> = ["de", "nl", "sv", "da", "nb", "nn", "no", "fi", "hu"]

    /// Characters after which a new sentence (or quote, or headline part) starts with a capital.
    static let sentenceBreaks: Set<Character> = [".", "!", "?", ":", "|", "—", "–", "“", "\"", "(", "["]

    private static func nextIsName(_ tagger: NLTagger, _ text: String, after range: Range<String.Index>) -> Bool {
        var i = range.upperBound
        while i < text.endIndex, text[i] == " " { i = text.index(after: i) }
        guard i < text.endIndex, text[i].isUppercase else { return false }
        let (tag, _) = tagger.tag(at: i, unit: .word, scheme: .nameType)
        return tag == .placeName || tag == .organizationName || tag == .personalName
    }

    public static func detectLanguage(_ text: String) -> String? {
        NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue
    }

    /// Post HTML → plain text, leaving out links, @mentions and #hashtags (all are <a> elements).
    public static func plainText(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "<a\\b[^>]*>.*?</a>", with: " ", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<br\\s*/?>|</p>", with: " ", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "https?://\\S+", with: " ", options: .regularExpression)
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " "]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        return s
    }
}

enum StopWords {
    static let list: [String: Set<String>] = [
        "en": Set("""
        a about above after again against all also am an and any are aren't as at be because been before being below \
        between both but by can can't cannot could couldn't did didn't do does doesn't doing don't down during each \
        even ever every few for from further get gets got had hadn't has hasn't have haven't having he he'd he'll he's \
        her here here's hers herself him himself his how how's however i i'd i'll i'm i've if in into is isn't it it's \
        its itself just know let's like make many may me might more most much must mustn't my myself need never new no \
        nor not now of off often on once one only or other ought our ours ourselves out over own really right said same \
        say says see seem shall shan't she she'd she'll she's should shouldn't since so some still such take than that \
        that's the their theirs them themselves then there there's these they they'd they'll they're they've thing \
        things think this those though through thus to too two under until up upon us use used very via want was \
        wasn't way we we'd we'll we're we've well were weren't what what's when when's where where's whether which \
        while who who's whom why why's will with without won't would wouldn't yes yet you you'd you'll you're you've \
        your yours yourself yourselves day days time today year years week back going good great people look lot \
        also anyone anything everyone everything someone something nothing actually already always around another \
        getting go goes gone come comes came first last next going gonna got let maybe pretty quite rather sure \
        thanks thank yeah okay
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)),
    ]

    /// Words that are names only inside a longer name ("Justice Department", "Foreign Ministry"):
    /// alone they say nothing, so they are no entry of their own (phrases with them still are).
    public static let namePartsOnly: Set<String> = [
        "department", "ministry", "agency", "committee", "institute", "university", "association",
        "office", "administration", "commission", "council", "bureau", "authority", "service", "foundation",
    ]

    /// Nouns too general to stand for a story ("users", "results", "minutes"), left out unless
    /// they are part of a name. Base forms.
    static let genericNouns: [String: Set<String>] = [
        "en": Set("""
        user result link woman man person minute hour second month number part kind type sort case point fact end \
        start side top bottom lot bit piece place area group member life world home family friend story news \
        report list set step move call push need use issue problem question answer reason idea plan \
        effort attempt chance level amount percent million billion thousand hundred dozen dollar version \
        update latest late early least best worst
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)),
    ]
}
