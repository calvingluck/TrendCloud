import Foundation
import Testing
@testable import TrendsKit

private func post(_ id: String, _ account: String, _ text: String) -> Status {
    Status(id: id, createdAt: Date(), language: "en", content: "<p>\(text)</p>", account: Account(id: account, acct: account))
}

@Test func postWordsKeepNamesAndBackedWordsOnly() {
    let counter = WordCounter(languages: ["en"])
    let posts = (1...3).map { post("\($0)", "a\($0)", "I posted a long read about the White House meeting with Chuck Schumer and the new bill.") }
        + [post("9", "b", "Officials met Schumer in Washington about the bill.")]
    let result = counter.count(posts)
    let words = PostWords.select(result, backed: ["bill"])
    let keys = Set(words.map(\.key))
    #expect(keys.contains("white house"))
    #expect(keys.contains("chuck schumer"))
    #expect(keys.contains("bill"))                 // backed by a headline word
    #expect(!keys.contains("white"))               // only inside "White House"
    #expect(!keys.contains("posted") && !keys.contains("read") && !keys.contains("meeting"))
}

@Test func aSingleNameNeedsThreeAccountsOnItsOwn() {
    let counter = WordCounter(languages: ["en"])
    let alone = (1...3).map { post("\($0)", "a\($0)", "Ukraine said the talks went well.") }
    #expect(PostWords.select(counter.count(alone), backed: []).map(\.key) == ["ukraine"])
    let two = (1...2).map { post("\($0)", "a\($0)", "Ukraine said the talks went well.") }
    #expect(PostWords.select(counter.count(two), backed: []).isEmpty)
}

@Test func postWordsJoinTheirHeadlineWordAndShowInTheDetailsLine() {
    let words = [PostWords.Word(display: "bill", key: "bill", accounts: 10, absorbs: [], isName: false, backed: true),
                 PostWords.Word(display: "House", key: "house", accounts: 8, absorbs: [], isName: true, backed: false)]
    var headline = CloudItem(key: "bill", display: "bill", kind: .word, score: 1.5, accounts: 11, servers: ["journa.host"],
                             direction: .steady, linkTitles: ["House passes bill"])
    headline.lemmyPosts = 0
    let combined = TrendMerger().combine([], [headline] + PostWords.items(words))
    let bill = combined.first { $0.key == "bill" }!
    #expect(bill.accounts == 11 && bill.postAccounts == 10)
    #expect(combined.first { $0.key == "house" }?.postAccounts == 8)

    let speech = CloudSpeech()
    let item = TrendSnapshot.Item(key: "bill", kind: .word, name: "bill", score: 2, accounts: 11, servers: 1, postAccounts: 10)
    #expect(speech.summary(item).hasPrefix("11 accounts on 1 server · 10 accounts in recent posts"))
    let only = TrendSnapshot.Item(key: "house", kind: .word, name: "House", score: 1, accounts: 0, servers: 0, postAccounts: 8)
    #expect(speech.summary(only).hasPrefix("8 accounts in recent posts"))
    #expect(only.weight == 8 && item.weight == 11)
}

@Test func savedPostsComeBackTheSame() throws {
    let status = Status(id: "1", createdAt: Date(timeIntervalSince1970: 1_800_000_000), language: "en", content: "<p>Hi</p>",
                        url: "https://a.example/@x/1", account: Account(id: "9", acct: "x@a.example", indexable: true),
                        media: [MediaAttachment(type: "image", description: "A cat", url: "https://a.example/1.jpg", aspect: 1.5)],
                        inReplyToAccountID: "7", mentions: [Mention(id: "7", acct: "ben@b.example")],
                        quote: QuoteInfo(quotedAcct: "dana@c.example"))
    let saved = try JSONDecoder().decode(SavedPost.self, from: JSONEncoder().encode(SavedPost(ListedPost(status: status, server: "a.example"))))
    let back = saved.listed
    #expect(back.status.url == status.url && back.status.content == status.content)
    #expect(back.repliedTo == "@ben@b.example" && back.quoted == "@dana@c.example")
    #expect(back.status.images.first?.altText == "A cat")
}
