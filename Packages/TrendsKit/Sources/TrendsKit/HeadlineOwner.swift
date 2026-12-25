import Foundation

/// Each headline is listed under one word only (decision CD): the most commonly used hashtag or name
/// in it, else the most commonly used ordinary word ("Winnipeg", not "night").
/// "Sale of Meta smart glasses banned in Netherlands" is under #Meta, not also under "glasses",
/// "smart", "banned" and "Netherlands".
public enum HeadlineOwner {
    /// The best `keep` hashtags and words with every headline under one of them. A word left without
    /// any headline is taken out, even when posts use it too, and the next one moves up; hashtags trend
    /// by themselves and stay, as do words that came from posts alone.
    /// `uses`: how often a word was used over the last 8 days, for words with equally many accounts.
    static func assign(_ items: [CloudItem], keep: Int, uses: [String: Int] = [:]) -> [CloudItem] {
        var pool = items
        while true {
            var shown = TrendRefresher.select(pool, keep: keep)
            // Only shown words can have headlines, so none ends up under a word that was cut.
            var owner: [String: Int] = [:]
            for (i, item) in shown.enumerated() {
                for title in item.linkTitles {
                    if let other = owner[title], !isMoreCommon(item, than: shown[other], uses) { continue }
                    owner[title] = i
                }
            }
            var emptied: Set<String> = []
            for i in shown.indices where !shown[i].linkTitles.isEmpty {
                shown[i].linkTitles.removeAll { owner[$0] != i }
                if shown[i].linkTitles.isEmpty, shown[i].kind == .word { emptied.insert(shown[i].key) }
            }
            if emptied.isEmpty { return shown }
            pool.removeAll { $0.kind == .word && emptied.contains($0.key) }
        }
    }

    /// Hashtags and names before ordinary words, then by the accounts that order the list (AR); then hashtags, the last 8 days' uses, score and key.
    private static func isMoreCommon(_ a: CloudItem, than b: CloudItem, _ uses: [String: Int]) -> Bool {
        let (first, second) = (a.kind == .hashtag || a.isName, b.kind == .hashtag || b.isName)
        if first != second { return first }
        if a.weight != b.weight { return a.weight > b.weight }
        if a.kind != b.kind { return a.kind == .hashtag }
        // A phrase is used at most as often as its rarest word.
        func used(_ item: CloudItem) -> Int { item.key.split(separator: " ").map { uses[String($0)] ?? 0 }.min() ?? 0 }
        let (x, y) = (used(a), used(b))
        if x != y { return x > y }
        return a.score != b.score ? a.score > b.score : a.key < b.key
    }
}
