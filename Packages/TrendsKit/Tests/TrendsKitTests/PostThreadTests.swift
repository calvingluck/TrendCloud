import Testing
@testable import TrendsKit

private func limits(_ n: Int) -> PostLimits { var l = PostLimits(); l.characters = n; return l }
private let story = (1...12).map { "This is sentence number \($0) of a long story." }.joined(separator: " ")

@Test func threadPostsEndWithWholeSentences() {
    let parts = PostThread.split(story, limits: limits(150))
    #expect(parts.count == 4)
    #expect(parts.allSatisfy { $0.hasSuffix("story.") && $0.hasPrefix("This") && $0.count <= 150 })
    #expect(parts.joined(separator: " ") == story)
    #expect(PostThread.split("Short.", limits: limits(150)) == ["Short."])
    // The content warning counts in every post, and paragraphs stay apart.
    #expect(PostThread.split(story, warning: String(repeating: "w", count: 50), limits: limits(150)).allSatisfy { $0.count <= 100 })
    #expect(PostThread.split(story, warning: String(repeating: "w", count: 140), limits: limits(150)).isEmpty)
    #expect(PostThread.split("One.\n\nTwo.\n\n" + story, limits: limits(150))[0].hasPrefix("One.\n\nTwo.\n\nThis"))
}

@Test func threadHasItsFirstLinkInTheFirstPost() {
    let link = "https://example.com/a.b?c=d."
    // Inside a sentence: repeated under the first post, and the sentence stays whole.
    let inside = PostThread.split(story + " Read \(link) It's good. " + story, limits: limits(150))
    #expect(inside[0].hasSuffix("story.\n\nhttps://example.com/a.b?c=d"))
    #expect(inside.dropFirst().contains { $0.contains("Read \(link)") })
    #expect(inside.allSatisfy { ReplyText.length($0, limits: limits(150)) <= 150 })
    // On its own line: moved.
    let own = PostThread.split(story + "\n\nhttps://example.com/x\n\n" + story, limits: limits(150))
    #expect(own.count { $0.contains("https://example.com/x") } == 1 && own[0].hasSuffix("\n\nhttps://example.com/x"))
    // There already, or the rest of a thread that was interrupted: left alone.
    #expect(PostThread.split("See https://example.com/x first. " + story, limits: limits(150)).count { $0.contains("https") } == 1)
    #expect(!PostThread.split(story + " Read \(link)", limits: limits(150), firstLink: false)[0].contains("https"))
}

@Test func threadHandlesLongSentencesAndNames() {
    let words = Array(repeating: "word", count: 100).joined(separator: " ")
    let parts = PostThread.split(words, limits: limits(100))
    #expect(parts.allSatisfy { $0.count <= 100 && $0.hasSuffix("word") } && parts.joined(separator: " ") == words)
    #expect(PostThread.split(String(repeating: "x", count: 250), limits: limits(100)).joined() == String(repeating: "x", count: 250))
    let secret = PostThread.split("@ben @dana@far.example " + story, limits: limits(150), namesInEach: true)
    #expect(secret.count > 1 && secret.allSatisfy { $0.hasPrefix("@ben @dana@far.example This") && ReplyText.length($0) <= 150 })
    #expect(PostThread.sentences(in: "\"Really?\" she asked. Yes.") == ["\"Really?\" she asked. ", "Yes."])
    #expect(PostVisibility.everyone.continued == .quiet && PostVisibility.followers.continued == .followers && PostVisibility.mentioned.continued == .mentioned)
}
