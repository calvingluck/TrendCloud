import Foundation
import Testing
@testable import TrendsKit

private func poll(_ json: String) throws -> Poll {
    let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(Poll.self, from: Data(json.utf8))
}

@Test func pollShares() throws {
    let one = try poll(#"{"id":"5","expires_at":"2026-12-26T10:00:00Z","expired":false,"multiple":false,"votes_count":4,"voters_count":4,"voted":true,"own_votes":[1],"options":[{"title":"Tea","votes_count":1},{"title":"Coffee","votes_count":3}]}"#)
    #expect(one.id == "5" && one.share(0) == 0.25 && one.share(1) == 0.75 && one.voted == true && one.ownVotes == [1] && !one.hidesResults)
    let end = try Date("2026-12-26T10:00:00Z", strategy: .iso8601)
    #expect(!one.ended(at: end - 1) && one.ended(at: end))
    // Several choices each: parts of the people, not of the votes.
    let many = try poll(#"{"id":"6","expires_at":null,"expired":false,"multiple":true,"votes_count":6,"voters_count":4,"options":[{"title":"A","votes_count":4},{"title":"B","votes_count":2}]}"#)
    #expect(many.share(0) == 1 && many.share(1) == 0.5 && many.voted == nil && !many.ended())
    let hidden = try poll(#"{"id":"7","expired":false,"multiple":false,"votes_count":2,"options":[{"title":"A","votes_count":null},{"title":"B","votes_count":null}]}"#)
    #expect(hidden.hidesResults && hidden.share(0) == nil)
    #expect(try poll(#"{"expired":true,"votes_count":0,"options":[{"title":"A","votes_count":0}]}"#).share(0) == 0)
}

@Test func pollChoicesAreChecked() {
    let limits = PostLimits()
    #expect(NewPoll.problem(["Tea", " "], limits: limits) == "A poll needs at least 2 choices.")
    #expect(NewPoll.problem(["Tea", "Coffee", ""], limits: limits) == nil)
    #expect(NewPoll.problem(["Tea", " Tea "], limits: limits) == "Two choices are the same.")
    #expect(NewPoll.problem(["Tea", String(repeating: "👩‍👩‍👧", count: 50)], limits: limits) == nil)
    #expect(NewPoll.problem(["Tea", String(repeating: "x", count: 51)], limits: limits) == "A choice can have up to 50 characters.")
    #expect(NewPoll.problem(["1", "2", "3", "4", "5"], limits: limits) == "A poll can have up to 4 choices.")
    #expect(NewPoll.lengths(limits).first == 300 && NewPoll.lengths(limits).last == 30 * 86400)
}

@Test func pollsAreSentAndKept() throws {
    let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
    let new = NewPoll(options: ["Tea", "Coffee"], seconds: 86400, multiple: true, hidesResults: true)
    #expect(String(decoding: try encoder.encode(NewPost(text: "?", visibility: .everyone, poll: new)), as: UTF8.self)
            == #"{"media_ids":[],"poll":{"expires_in":86400,"hide_totals":true,"multiple":true,"options":["Tea","Coffee"]},"status":"?","visibility":"public"}"#)
    let old = try poll(#"{"id":"5","expired":false,"multiple":true,"votes_count":4,"options":[{"title":"Tea","votes_count":1},{"title":"Coffee","votes_count":3}]}"#)
    #expect(!new.erasesVotes(of: old))
    #expect(NewPoll(options: ["Tea", "Milk"], seconds: 1, multiple: true).erasesVotes(of: old) && NewPoll(options: ["Tea", "Coffee"], seconds: 1).erasesVotes(of: old))
    // Drafts from before polls still open.
    var draft = Draft(account: "a", text: "t", visibility: .everyone, language: "en")
    #expect(!String(decoding: try encoder.encode(draft), as: UTF8.self).contains("poll"))
    draft.poll = new
    #expect(try JSONDecoder().decode(Draft.self, from: encoder.encode(draft)).poll == new)
}

@Test func pollLimitsComeFromTheServer() throws {
    let info = try JSONDecoder().decode(InstanceInfo.self, from: Data(#"{"configuration":{"polls":{"max_options":8,"max_characters_per_option":100,"min_expiration":600,"max_expiration":604800}}}"#.utf8))
    let limits = PostLimits(info)
    #expect(limits.pollOptions == 8 && limits.pollCharacters == 100 && NewPoll.lengths(limits).first == 1800 && NewPoll.lengths(limits).last == 604800)
}
