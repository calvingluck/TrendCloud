import Foundation

/// Tells whether a piece of text is a word in a language. The app uses the system spell
/// checker (UITextChecker / NSSpellChecker); tests use a word list.
public protocol Lexicon: Sendable {
    /// A dictionary word (in any capitalization the language allows, e.g. German nouns).
    func isWord(_ word: String, language: String) -> Bool
    /// A common word; nil when the lexicon has no frequency data for the language.
    func isCommon(_ word: String, language: String) -> Bool?
}

/// Guesses capitals for an all-lowercase hashtag from dictionary words (decision AC, 2026-12-06):
/// a fallback used only when no post shows capitals. "sachsenanhalt" → "SachsenAnhalt",
/// "canada" → "Canada". Never changes letters (no accents added), only their case.
public struct HashtagGuesser: Sendable {
    /// Where words start in a capitalized tag: "AIArt" → [0, 2], "VolunteerATVShow" → [0, 9, 12].
    public static func wordStarts(_ spelling: String) -> Set<Int> {
        let c = Array(spelling)
        var starts: Set<Int> = [0]
        for i in 1..<max(1, c.count) {
            let prevLower = c[i - 1].isLowercase || c[i - 1].isNumber
            let nextLower = i + 1 < c.count && c[i + 1].isLowercase
            if c[i].isUppercase && (prevLower || (c[i - 1].isUppercase && nextLower)) { starts.insert(i) }
            if c[i].isNumber != c[i - 1].isNumber && c[i].isLetter == c[i - 1].isNumber && c[i].isUppercase { starts.insert(i) }
        }
        return starts
    }

    public struct Guess: Sendable, Equatable {
        public var spelling: String
        public var pieces: [String]
        public var language: String
        public var cost: Double
        /// Why no split was made, if any ("ambiguous", "unknown words", "blocked").
        public var note: String?
    }

    public let lexicon: Lexicon
    /// Pieces a guess may never produce (the "TheRapist" problem). Kept short on purpose.
    public static let blocked: Set<String> = [
        "rapist", "rape", "penis", "anal", "anus", "cum", "cunt", "fuck", "shit", "nazi", "slut", "whore",
        "porn", "dick", "cock", "tit", "tits", "ass", "sex", "pee", "poo", "nig",
    ]

    /// Short pieces written in capitals ("aiart" → "AIArt").
    public static let acronyms: Set<String> = [
        "ai", "us", "uk", "eu", "un", "usa", "nyc", "la", "dc", "nfl", "nba", "nhl", "mlb", "tv", "lgbt", "lgbtq",
        "nasa", "fbi", "cia", "nsa", "ice", "gop", "bbc", "cbc", "abc", "cbs", "nbc", "cnn", "npr", "pbs", "uss",
        "2d", "3d", "4k", "vr", "ar", "ux", "ui", "pc", "os", "ios", "api", "llm", "gpu", "cpu", "diy", "nsfw",
        "afd", "spd", "cdu", "fdp", "bsw", "ndr", "wdr", "zdf", "ard", "rki", "nhs", "ndp",
    ]

    public init(lexicon: Lexicon) { self.lexicon = lexicon }

    /// The best guess over the given languages (the tag's post languages first, then English).
    public func guess(_ tag: String, languages: [String]) -> Guess {
        let lower = tag.lowercased()
        guard lower == tag, lower.count >= 2 else { return Guess(spelling: tag, pieces: [tag], language: "", cost: 0) }
        var best: Guess? = nil
        for language in languages {
            let g = segment(lower, language: language)
            if best == nil || g.cost < best!.cost { best = g }
        }
        return best ?? Guess(spelling: tag, pieces: [tag], language: "", cost: 0)
    }

    // Costs: fewer and more common words win. Unknown stretches cost a lot, so a split is only
    // made where real words cover the tag.
    static let wordCost = 1.0, uncommonCost = 0.6, shortCost = 0.5, unknownCost = 3.0, unknownPerLetter = 0.6
    static let digitsCost = 0.5

    func segment(_ s: String, language: String) -> Guess {
        let chars = Array(s)
        let n = chars.count
        var cache: [String: Double?] = [:]
        func pieceCost(_ piece: String) -> Double? {
            if let c = cache[piece] { return c }
            var c: Double? = nil
            if piece.allSatisfy(\.isNumber) {
                c = Self.digitsCost
            } else if Self.blocked.contains(piece) {
                c = nil
            } else if Self.acronyms.contains(piece) {
                c = Self.wordCost
            } else if piece.count >= 2, piece.allSatisfy(\.isLetter), isWord(piece, language) {
                let common = lexicon.isCommon(piece, language: language)
                // Short pieces only when known to be common ("of", "the", "dog"): spell checkers
                // accept many two-letter abbreviations, which produced "AgeNzIanOva".
                if piece.count <= 3 && common != true { c = nil }
                else { c = Self.wordCost + (common == false ? Self.uncommonCost : 0) + (piece.count == 2 ? Self.shortCost : 0) }
            }
            cache[piece] = c
            return c
        }
        // top[i] = the two cheapest splits of chars[i...] (cost, cut positions); the runner-up
        // tells whether the guess is clear or a near tie.
        var top = [[(cost: Double, cuts: [Int])]](repeating: [], count: n + 1)
        top[n] = [(0, [])]
        for i in stride(from: n - 1, through: 0, by: -1) {
            var options: [(cost: Double, cuts: [Int])] = []
            func add(_ j: Int, _ c: Double) {
                for rest in top[j] { options.append((c + rest.cost, [j] + rest.cuts)) }
            }
            for j in (i + 1)...min(n, i + 24) {
                if let c = pieceCost(String(chars[i..<j])) { add(j, c) }
            }
            // An unknown stretch (e.g. "fedi"), so one odd word doesn't block the rest.
            if i + 3 <= n {
                for j in (i + 3)...min(n, i + 12) {
                    let piece = String(chars[i..<j])
                    guard piece.allSatisfy(\.isLetter), !Self.blocked.contains(piece) else { continue }
                    add(j, Self.unknownCost + Self.unknownPerLetter * Double(j - i))
                }
            }
            options.sort { $0.cost < $1.cost }
            top[i] = Array(options.prefix(2))
        }
        guard let result = top[0].first else {
            return Guess(spelling: s, pieces: [s], language: language, cost: .infinity, note: "no split")
        }
        let runnerUp = top[0].count > 1 ? top[0][1].cost : .infinity
        var pieces: [String] = []
        var start = 0
        for cut in result.cuts { pieces.append(String(chars[start..<cut])); start = cut }

        let unknown = pieces.filter { pieceCost($0) == nil }
        var note: String? = nil
        if Self.blocked.contains(where: { s.contains($0) }) { note = "blocked word inside" }
        else if unknown.count > 1 || unknown.contains(where: { $0.count < 4 }) || unknown.count == pieces.count {
            note = "unknown words"
        }
        else if runnerUp - result.cost < 0.3, pieces.count > 1 { note = "ambiguous" }

        if note != nil {
            // Not sure where the words break: only the first letter, which is always safe.
            return Guess(spelling: s.prefix(1).uppercased() + s.dropFirst(), pieces: [s], language: language,
                         cost: result.cost, note: note)
        }
        let spelling = pieces.map { Self.acronyms.contains($0) ? $0.uppercased() : $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        return Guess(spelling: spelling, pieces: pieces, language: language, cost: result.cost)
    }

    /// A word as written, capitalized, or with umlauts restored (tags often drop them:
    /// "paiva" for "päivä"). Only used to find word boundaries; letters aren't changed.
    func isWord(_ piece: String, _ language: String) -> Bool {
        if lexicon.isWord(piece, language: language) { return true }
        let capitalized = piece.prefix(1).uppercased() + piece.dropFirst()
        if lexicon.isWord(capitalized, language: language) { return true }
        guard ["fi", "de", "sv", "et", "hu", "tr", "nb", "da", "is"].contains(language) else { return false }
        let swaps: [Character: Character] = ["a": "ä", "o": "ö", "u": "ü"]
        let positions = piece.enumerated().filter { swaps[$0.element] != nil }.map(\.offset)
        guard !positions.isEmpty, positions.count <= 6 else { return false }
        let chars = Array(piece)
        for mask in 1..<(1 << positions.count) {
            var variant = chars
            for (bit, position) in positions.enumerated() where mask & (1 << bit) != 0 {
                variant[position] = swaps[chars[position]]!
            }
            let word = String(variant)
            if lexicon.isWord(word, language: language) { return true }
            if lexicon.isWord(word.prefix(1).uppercased() + word.dropFirst(), language: language) { return true }
        }
        return false
    }
}
