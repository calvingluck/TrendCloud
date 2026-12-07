import Foundation
import Testing
@testable import TrendsKit

private func tagHTML(_ spelling: String) -> String {
    #"<a href="https://x/tags/\#(spelling.lowercased())" class="mention hashtag" rel="tag">#<span>\#(spelling)</span></a>"#
}

private func post(_ id: String, _ spellings: [String]) -> Status {
    Status(id: id, createdAt: .now, language: "en", content: "<p>Hi " + spellings.map(tagHTML).joined(separator: " ") + "</p>",
           account: Account(id: id, acct: id))
}

@Test func readsTheAuthorsOwnCapitals() {
    #expect(HashtagCasing.spellings(in: "<p>" + tagHTML("SilentSunday") + " and " + tagHTML("nfl") + "</p>") == ["SilentSunday", "nfl"])
}

@Test func mixedCaseMajorityWins() {
    var casing = HashtagCasing()
    casing.add([post("1", ["VolunteerATVShow"]), post("2", ["VolunteerATVShow"]), post("3", ["VolunteerATvShow"]),
                post("4", ["volunteeratvshow"]), post("5", ["volunteeratvshow"]), post("6", ["volunteeratvshow"])])
    // Lowercase has the most posts, but mixed case always wins; among mixed, the majority.
    #expect(casing.display("volunteeratvshow") == "VolunteerATVShow")
}

@Test func capitalsBeatLowercaseAndFallbackIsUsedLast() {
    var casing = HashtagCasing()
    casing.add([post("1", ["nfl"]), post("2", ["nfl"]), post("3", ["NFL"])])
    #expect(casing.display("nfl") == "NFL")
    #expect(casing.display("silentsunday", fallback: "silentsunday") == "silentsunday")
    #expect(casing.needsLookup("silentsunday"))
    casing.add("SilentSunday")
    #expect(casing.display("silentsunday", fallback: "silentsunday") == "SilentSunday")
    #expect(!casing.needsLookup("silentsunday"))
}

@Test func onePostCountsOnce() {
    var casing = HashtagCasing()
    casing.add([post("1", ["Advent", "Advent", "Advent"]), post("2", ["ADVENT"]), post("3", ["ADVENT"])])
    #expect(casing.counts["advent"]?["Advent"] == 1)
    #expect(casing.display("advent") == "Advent")   // mixed case beats the all-caps majority
}

@Test func lookupsAreCachedFor30Days() {
    var casing = HashtagCasing()
    let now = Date(timeIntervalSince1970: 1_796_515_200)
    casing.markLookedUp("photography", at: now)
    #expect(!casing.needsLookup("photography", now: now.addingTimeInterval(29 * 86_400)))
    #expect(casing.needsLookup("photography", now: now.addingTimeInterval(31 * 86_400)))
}

private struct Words: Lexicon {
    func isWord(_ word: String, language: String) -> Bool { ["listening", "club"].contains(word) }
    func isCommon(_ word: String, language: String) -> Bool? { true }
}

@Test func guessIsAFallbackUntilPostsShowCapitals() {
    var casing = HashtagCasing()
    casing.add([post("1", ["listeningclub"])])
    casing.guessMissing(["listeningclub"], with: HashtagGuesser(lexicon: Words()))
    #expect(casing.display("listeningclub") == "ListeningClub")
    #expect(casing.isGuessed("listeningclub"))
    casing.useGuesses = false
    #expect(casing.display("listeningclub") == "listeningclub")
    casing.useGuesses = true
    casing.add([post("2", ["ListeningCLUB"])])               // a real spelling replaces the guess
    #expect(casing.display("listeningclub") == "ListeningCLUB")
    #expect(!casing.isGuessed("listeningclub"))
}
