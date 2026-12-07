import Foundation
import NaturalLanguage

public struct CountedWord: Sendable, Equatable {
    public let key: String      // lowercased base form
    public let display: String
    public var isName = false   // person, place or organization ("Schumer", "SpaceX")
    public var isNoun = false
    public var index = 0        // token position in the text; adjacent words differ by 1

    public var isPhrase: Bool { key.contains(" ") }
    /// The single-word keys of a phrase ("chuck schumer" → ["chuck", "schumer"]).
    public var parts: [String] { key.split(separator: " ").map(String.init) }
}

/// Two-word phrase rules (decided 2026-12-06).
public enum Phrases {
    /// Adjacent pairs that can be phrases: two names ("White House", "Chuck Schumer"),
    /// or two content words ending in a noun ("press secretary"). Stop words between two
    /// words break the pair, because they take a token position.
    public static func pairs(_ words: [CountedWord]) -> [CountedWord] {
        zip(words, words.dropFirst()).compactMap { a, b in
            guard b.index == a.index + 1, a.key != b.key else { return nil }
            let names = a.isName && b.isName
            guard names || b.isNoun else { return nil }
            return CountedWord(key: a.key + " " + b.key,
                               display: a.display + " " + b.display,   // names keep capitals ("TikTok settlement")
                               isName: names, isNoun: true, index: a.index)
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
        public var statusesPerWord: [String: [String]] = [:]   // newest post URLs (≤ 50)
        public var counted = 0
        public var notListed = 0                               // counted, but posts not listed (not indexable)
        public var skipped: [String: Int] = [:]                 // reason → posts

        /// Words and phrases by accounts. Phrases that pass the rules absorb single words
        /// used mostly inside them (`absorbs` lists those words; their posts belong to the phrase).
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
            for word in terms {
                result.displays[word.key, default: [:]][word.display, default: 0] += 1
            }
        }
        return result
    }

    public func words(in text: String, language: String?) -> [CountedWord] {
        let lang = language ?? Self.detectLanguage(text) ?? "en"
        let nlLanguage = NLLanguage(rawValue: lang)
        let stop = StopWords.list[lang] ?? []
        let tagger = NLTagger(tagSchemes: [.lemma, .nameType, .lexicalClass])
        tagger.string = text
        tagger.setLanguage(nlLanguage, range: text.startIndex..<text.endIndex)
        let names: Set<NLTag> = [.personalName, .placeName, .organizationName]
        var out: [CountedWord] = []
        var index = -1
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lemma,
                             options: [.omitWhitespace]) { tag, range in  // punctuation takes a position, so it breaks phrases
            let word = String(text[range])
            index += 1
            guard word.count >= 3, word.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }) else { return true }
            let lemma = tag?.rawValue ?? word
            let key = lemma.lowercased()
            guard key.count >= 3, !stop.contains(key), !stop.contains(word.lowercased()) else { return true }
            // Names keep their capitals ("Schumer", "SpaceX"); other words are shown in lowercase,
            // so Title Case headlines don't produce "Nearly" or "Retire".
            let (nameTag, _) = tagger.tag(at: range.lowerBound, unit: .word, scheme: .nameType)
            let isName = nameTag.map(names.contains) ?? false
                || (word.dropFirst().contains(where: \.isUppercase) && word.contains(where: \.isLowercase))
            let display = isName ? word : key
            let (lexical, _) = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lexicalClass)
            out.append(CountedWord(key: key, display: display, isName: isName, isNoun: lexical == .noun, index: index))
            return true
        }
        return out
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
}
