import Testing
@testable import TrendsKit

private func item(_ key: String, _ kind: CloudItem.Kind = .word, accounts: Int, score: Double = 1, posts: Int = 0, _ titles: [String] = []) -> CloudItem {
    var i = CloudItem(key: key, display: key, kind: kind, score: score, accounts: accounts, servers: ["a"], direction: .steady, linkTitles: titles)
    i.postAccounts = posts
    return i
}

@Test func headlineIsUnderItsMostCommonWordOnly() {
    let ban = "Sale of Meta smart glasses banned in Netherlands", other = "Dutch vote"
    let out = HeadlineOwner.assign([
        item("meta", .hashtag, accounts: 150, [ban]), item("glasses", accounts: 13, posts: 3, [ban]),
        item("netherlands", accounts: 20, [ban, other]), item("santa", accounts: 0, posts: 16), item("cats", .hashtag, accounts: 2, [ban]),
    ], keep: 40)
    // "glasses" goes although posts use it; a word from posts alone and a hashtag stay.
    #expect(out.map(\.key) == ["meta", "netherlands", "santa", "cats"])
    #expect(out.map(\.linkTitles) == [[ban], [other], [], []])
}

@Test func equallyCommonWordsGoByTheLastDaysUses() {
    let t = "A New York Times Story About AI"
    let words = [item("times story", accounts: 4, [t]), item("new york", accounts: 4, [t])]
    #expect(HeadlineOwner.assign(words, keep: 40, uses: ["new": 90, "york": 4, "times": 30, "story": 2]).map(\.key) == ["new york"])
    #expect(HeadlineOwner.assign(words + [item("ai", .hashtag, accounts: 4, [t])], keep: 40, uses: ["york": 4]).map(\.key) == ["ai"])
}

@Test func headlinesStayWithShownWordsAndOthersMoveUp() {
    // "big" is cut by its score, so the headline isn't lost with it; "b" loses its headline and "c" moves up.
    let out = HeadlineOwner.assign([item("a", accounts: 9, score: 5, ["x"]), item("b", accounts: 3, score: 4, ["x"]),
                                    item("c", accounts: 2, score: 3, ["y"]), item("big", accounts: 99, score: 1, ["x", "y"])], keep: 2)
    #expect(out.map(\.key) == ["a", "c"])
    #expect(out.map(\.linkTitles) == [["x"], ["y"]])
}

@Test func namesComeBeforeOrdinaryWords() {
    let t = "Retired Winnipeg couple 'cried all night'"
    var winnipeg = item("winnipeg", accounts: 7, [t]), trump = item("trump", accounts: 66, ["b"]), rubio = item("marco rubio", accounts: 10, ["b"])
    winnipeg.isName = true; trump.isName = true; rubio.isName = true
    let out = HeadlineOwner.assign([item("night", accounts: 26, [t, "The night sky"]), winnipeg, trump, rubio], keep: 40)
    #expect(out.map(\.key) == ["night", "winnipeg", "trump"])   // between names, the more common one
    #expect(out.map(\.linkTitles) == [["The night sky"], [t], ["b"]])
    #expect(HeadlineOwner.assign([winnipeg, item("canada", .hashtag, accounts: 9, [t])], keep: 40).map(\.key) == ["canada"])
}
