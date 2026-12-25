import Foundation

/// Words seen written as names over the last 8 days (decision BD), so a Title Case headline
/// ("Trump Announces Veto…") keeps a name that is also a dictionary word ("trump", "donald")
/// even on a day when no other headline writes it mid-sentence. Evidence: mid-sentence words in
/// headlines that aren't Title Case (Lemmy titles included), and names in posts (the Mac's sample,
/// the iPhone's page of each local feed). A word is a name when more of its mid-sentence uses
/// have a capital than not, so "the bill passed" keeps "Bill" (Gates) from making "bill" a name.
/// The app records and saves it; widgets only read it.
public struct NameEvidence: Codable, Sendable, Equatable {
    public struct Uses: Codable, Sendable, Equatable {
        public var capital = 0
        public var lower = 0
        public init(capital: Int = 0, lower: Int = 0) { self.capital = capital; self.lower = lower }
    }

    /// UTC day ("2026-12-18") → word (lowercased) → its uses. Each refresh sees mostly the same
    /// headlines, so a day keeps the highest count per word rather than adding refreshes up.
    public var days: [String: [String: Uses]] = [:]
    public static let keepDays = 8

    public init() {}

    public mutating func record(_ uses: [String: Uses], now: Date = .now) {
        let today = Self.day(now)
        var day = days[today] ?? [:]
        for (word, u) in uses {
            var old = day[word] ?? Uses()
            old.capital = max(old.capital, u.capital)
            old.lower = max(old.lower, u.lower)
            day[word] = old
        }
        days[today] = day
        let oldest = Self.day(now.addingTimeInterval(-Double(Self.keepDays - 1) * 86_400))
        days = days.filter { $0.key >= oldest }
    }

    /// A name needs this many uses with a capital (one headline or one account isn't enough).
    public static let minimumCapitals = 2

    /// Words with a capital in more than half their mid-sentence uses over the kept days.
    public func names() -> Set<String> {
        var total: [String: Uses] = [:]
        for day in days.values {
            for (word, u) in day {
                total[word, default: Uses()].capital += u.capital
                total[word, default: Uses()].lower += u.lower
            }
        }
        return Set(total.filter { $0.value.capital >= Self.minimumCapitals && $0.value.capital > $0.value.lower }.keys)
    }

    /// How often each word was used over the kept days, with a capital or not.
    public func totals() -> [String: Int] {
        var out: [String: Int] = [:]
        for day in days.values { for (word, u) in day { out[word, default: 0] += u.capital + u.lower } }
        return out
    }

    /// Mid-sentence uses in headlines in sentence case (long enough to tell: not "Keep Praying"). The first word of each sentence says
    /// nothing (after ". ", "? ", ": ", quotes), nor do all-caps or mixed-case words ("NYC", "SpaceX").
    public static func uses(titles: [String]) -> [String: Uses] {
        var out: [String: Uses] = [:]
        for title in Set(titles) where TrendMerger.isSentenceCase(title) {
            var start = true
            for token in title.split(whereSeparator: \.isWhitespace) {
                let word = Self.bare(String(token))
                defer { start = token.last.map { ".!?:;\"“”—–|".contains($0) } ?? false }
                guard !start, word.count >= 2, word.allSatisfy(\.isLetter) else { continue }
                if word == word.lowercased() {
                    out[word, default: Uses()].lower += 1
                } else if word.first!.isUppercase && word.dropFirst() == word.dropFirst().lowercased() {
                    out[word.lowercased(), default: Uses()].capital += 1
                }
            }
        }
        return out
    }

    /// Single words from counted posts: accounts that used the word as a name on its own (not inside a
    /// longer name: "Agency" in "Central Intelligence Agency" doesn't count, as in AZ) are capital uses;
    /// uses not tagged as a name are lowercase ones.
    public static func uses(posts result: WordCounter.Result) -> [String: Uses] {
        var out: [String: Uses] = [:]
        for key in result.accounts.keys where !key.contains(" ") && key.allSatisfy(\.isLetter) {
            let solo = result.soloNameAccounts[key]?.count ?? 0
            let plain = (result.displays[key]?.values.reduce(0, +) ?? 0) - (result.nameUses[key] ?? 0)
            guard solo > 0 || plain > 0 else { continue }
            out[key] = Uses(capital: solo, lower: max(plain, 0))
        }
        return out
    }

    public static func merged(_ a: [String: Uses], _ b: [String: Uses]) -> [String: Uses] {
        a.merging(b) { Uses(capital: $0.capital + $1.capital, lower: $0.lower + $1.lower) }
    }

    static func bare(_ token: String) -> String {
        let t = token.trimmingCharacters(in: CharacterSet.letters.inverted)
        return t.range(of: "['’]s$", options: .regularExpression).map { String(t[..<$0.lowerBound]) } ?? t
    }

    static func day(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}
