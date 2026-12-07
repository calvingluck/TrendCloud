import CoreGraphics
import Testing
@testable import TrendsKit

private let engine = CloudLayoutEngine(minFont: 11, maxFont: 30) { text, font in
    CGSize(width: CGFloat(text.count) * font * 0.55, height: font * 1.2)
}

private func words(_ n: Int, prefix: String = "word") -> [CloudWord] {
    (0..<n).map { CloudWord(key: "\(prefix)\($0)", text: "\(prefix)\($0)", weight: Double(n - $0)) }
}

private let large = CGSize(width: 338, height: 356)

@Test func wordsStayInsideAndNeverOverlap() {
    let result = engine.layout(words(28), in: large)
    #expect(result.dropped.isEmpty)
    for (i, a) in result.words.enumerated() {
        #expect(CGRect(origin: .zero, size: large).contains(a.frame))
        for b in result.words[(i + 1)...] { #expect(!a.frame.intersects(b.frame)) }
    }
}

@Test func biggestWordIsCentered() {
    let first = engine.layout(words(15), in: large).words[0]
    #expect(first.key == "word0")
    #expect(abs(first.frame.midX - large.width / 2) < 1 && abs(first.frame.midY - large.height / 2) < 1)
    #expect(first.fontSize == 30)
}

@Test func sameInputSameLayout() {
    let a = engine.layout(words(20), in: large), b = engine.layout(words(20), in: large)
    #expect(a.words == b.words)
}

@Test func wordsKeepTheirSpotsWhenWeightsChange() {
    let first = engine.layout(words(20), in: large)
    var next = words(20)
    next[3].weight += 4                                     // one word grows
    next.removeLast()                                       // one leaves
    next.append(CloudWord(key: "newcomer", text: "newcomer", weight: 9))
    let second = engine.layout(next, in: large, previous: first)
    #expect(second.dropped.isEmpty)
    #expect(second.kept >= 14, "kept \(second.kept)")      // the grown word's neighbors may be nudged
    for word in second.words {
        guard let old = first.words.first(where: { $0.key == word.key }) else { continue }
        #expect(old.fontSize == word.fontSize || word.key == "word3")   // only the changed word resizes
        #expect(hypot(word.frame.midX - old.frame.midX, word.frame.midY - old.frame.midY) < 20, "\(word.key) jumped")
    }
    let a = first.words.first { $0.key == "word10" }!, b = second.words.first { $0.key == "word10" }!
    #expect(abs(a.frame.midX - b.frame.midX) < 1 && abs(a.frame.midY - b.frame.midY) < 1)
}

@Test func startsOverWhenMostWordsAreNew() {
    let first = engine.layout(words(20), in: large)
    let second = engine.layout(words(20, prefix: "other") + words(4), in: large, previous: first)
    #expect(second.kept == 0)
    #expect(second.words[0].key == "other0")
}

@Test func shrinksThenDropsTheSmallestWords() {
    let small = CGSize(width: 146, height: 146)
    let result = engine.layout(words(40), in: small)
    #expect(result.scale < 1)
    #expect(!result.dropped.isEmpty)
    #expect(!result.dropped.contains("word0"))
    #expect(result.words.allSatisfy { $0.fontSize >= 10 })
}

@Test func separateWordsKeepAWideGap() {
    let result = engine.layout(words(20), in: large)
    for (i, a) in result.words.enumerated() {
        for b in result.words[(i + 1)...] {
            let size = max(a.fontSize, b.fontSize)
            let sideBySide = a.frame.minY < b.frame.maxY && b.frame.minY < a.frame.maxY
            if sideBySide {
                let gap = max(b.frame.minX - a.frame.maxX, a.frame.minX - b.frame.maxX)
                #expect(gap >= 0.33 * size - 0.01, "\(a.key) and \(b.key) are \(gap) pt apart")
            }
        }
    }
}

@Test func rankedFlowsInRankOrder() {
    var ranked = engine
    ranked.style = .ranked
    let result = ranked.layout(words(20), in: large)
    #expect(result.dropped.isEmpty)
    #expect(result.words.map(\.key) == (0..<20).map { "word\($0)" })
    // Reading order: each word is right of the one before on its row, or on a lower row.
    for (a, b) in zip(result.words, result.words.dropFirst()) {
        #expect(b.frame.minX > a.frame.maxX || b.frame.minY >= a.frame.maxY - 0.5, "\(b.key) before \(a.key)")
    }
    for (i, a) in result.words.enumerated() {
        #expect(CGRect(origin: .zero, size: large).insetBy(dx: -0.5, dy: -0.5).contains(a.frame))
        for b in result.words[(i + 1)...] { #expect(!a.frame.intersects(b.frame)) }
    }
}
