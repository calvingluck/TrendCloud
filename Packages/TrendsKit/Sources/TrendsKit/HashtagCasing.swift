import Foundation

/// How people capitalize each hashtag, so the cloud can show "#SilentSunday" instead of
/// "#silentsunday" (an accessibility rule: VoiceOver reads mixed case as separate words).
///
/// Ranking ignores case; display uses the majority rule (user, 2026-12-06): the mixed-case
/// spelling used in the most posts wins ("#VolunteerATVShow" over "#VolunteerATvShow" and
/// "#volunteeratvshow"). With no mixed case, a spelling with capitals ("#NFL") beats all
/// lowercase; lowercase is used only when nobody capitalizes the tag.
///
/// Trend lists and a post's `tags` field give the server's stored spelling, so variants are
/// read from the post text itself, where the author's own capitals survive.
public struct HashtagCasing: Codable, Sendable, Equatable {
    /// lowercased tag → spelling → posts using it
    public private(set) var counts: [String: [String: Int]] = [:]
    /// When each tag was last looked up with its own tag feed (cached 30 days).
    public private(set) var lookedUp: [String: Date] = [:]
    /// Languages of the posts using each tag, for dictionary guesses.
    public private(set) var languages: [String: [String: Int]] = [:]
    /// Dictionary guesses (decision AC) for tags nobody capitalizes. Used only while no post
    /// shows capitals; marked so the app can tell them apart.
    public private(set) var guesses: [String: String] = [:]
    /// Settings switch: show guessed capitals (on by default).
    public var useGuesses = true

    public init() {}

    public mutating func add(_ spelling: String, posts: Int = 1) {
        counts[spelling.lowercased(), default: [:]][spelling, default: 0] += posts
    }

    /// Counts each spelling once per post.
    public mutating func add(_ statuses: [Status]) {
        for status in statuses {
            for spelling in Set(Self.spellings(in: status.content)) {
                add(spelling)
                if let language = status.language?.prefix(2) {
                    languages[spelling.lowercased(), default: [:]][String(language), default: 0] += 1
                }
            }
        }
    }

    /// The tag's post languages, most used first, then English (for guessing). With no posts
    /// seen, the most common languages on the servers so far.
    public func guessLanguages(_ key: String, unknown: [String] = ["en", "de", "fr", "es"]) -> [String] {
        var out = (languages[key.lowercased()] ?? [:]).sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(2).map(\.key)
        if out.isEmpty { return unknown }
        if !out.contains("en") { out.append("en") }
        return out
    }

    /// Guesses capitals for tags still without them (call after looking tags up).
    public mutating func guessMissing(_ keys: [String], with guesser: HashtagGuesser) {
        for key in keys.map({ $0.lowercased() }) where !hasCapitals(key) && guesses[key] == nil {
            let guess = guesser.guess(key, languages: guessLanguages(key))
            if guess.spelling != key { guesses[key] = guess.spelling }
        }
    }

    /// Whether the shown spelling is a guess rather than what people wrote.
    public func isGuessed(_ key: String) -> Bool {
        useGuesses && !hasCapitals(key.lowercased()) && guesses[key.lowercased()] != nil
    }

    func hasCapitals(_ key: String) -> Bool {
        counts[key]?.keys.contains { $0 != $0.lowercased() } ?? false
    }

    public mutating func markLookedUp(_ key: String, at date: Date = .now) {
        lookedUp[key.lowercased()] = date
    }

    /// Tags worth a lookup: no capitals seen yet and not looked up in the last 30 days.
    public func needsLookup(_ key: String, now: Date = .now) -> Bool {
        let key = key.lowercased()
        if let last = lookedUp[key], now.timeIntervalSince(last) < 30 * 86_400 { return false }
        return !(counts[key]?.keys.contains { $0 != $0.lowercased() } ?? false)
    }

    /// The spelling to show for a tag; `fallback` (e.g. the trend list's name) counts as one use.
    public func display(_ key: String, fallback: String? = nil) -> String {
        var variants = counts[key.lowercased()] ?? [:]
        if let fallback { variants[fallback, default: 0] += 0 }   // known, but no posts behind it
        // Nobody writes it with capitals: a dictionary guess, if any. A server's own "RiverWalk" shows someone does;
        // a first capital alone doesn't.
        let known = fallback.map { $0.dropFirst().contains(where: \.isUppercase) && $0.contains(where: \.isLowercase) } ?? false
        if useGuesses, !known, !hasCapitals(key.lowercased()), let guess = guesses[key.lowercased()] { return guess }
        guard !variants.isEmpty else { return fallback ?? key }
        func tier(_ s: String) -> Int {
            let upper = s.contains(where: \.isUppercase), lower = s.contains(where: \.isLowercase)
            return upper && lower ? 0 : upper ? 1 : 2
        }
        return variants.min { a, b in
            if tier(a.key) != tier(b.key) { return tier(a.key) < tier(b.key) }
            if a.value != b.value { return a.value > b.value }
            return a.key < b.key
        }!.key
    }

    /// Hashtags as the author wrote them, from post HTML:
    /// `<a href="…/tags/silentsunday" class="mention hashtag" rel="tag">#<span>SilentSunday</span></a>`.
    public static func spellings(in html: String) -> [String] {
        let pattern = #"<a\b[^>]*class="[^"]*\bhashtag\b[^"]*"[^>]*>#<span>([^<]+)</span></a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        return regex.matches(in: html, range: range).compactMap { match in
            Range(match.range(at: 1), in: html).map { String(html[$0]) }
        }
    }
}
