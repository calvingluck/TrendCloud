import Foundation
import Testing
@testable import TrendsKit

private func at(_ id: String, _ t: Double) -> ReadPosition { ReadPosition(id: id, date: Date(timeIntervalSince1970: t)) }

@Test func positionsAreStoredAndTheLatestWins() {
    #expect(ReadPosition(stored: at("7", 100).stored) == at("7", 100))
    #expect(ReadPosition(stored: "7") == ReadPosition(id: "7", date: .distantPast))   // saved by earlier versions
    #expect(ReadPosition(stored: nil) == nil && ReadPosition(stored: ["id": "7"]) == nil)
    // The latest reading, even when it's an earlier post.
    #expect(ReadPosition.latest(at("9", 100), nil, at("7", 200)) == at("7", 200))
    #expect(ReadPosition.latest(ReadPosition(stored: "9"), at("7", 1)) == at("7", 1))
}

@Test func anotherDevicesPositionNeverMovesAReader() {
    let here = at("5", 100), there = at("9", 200)
    func arrival(_ new: ReadPosition, reading: String? = "5", scrolled: Bool = false, openFor: TimeInterval = 2) -> ReadPosition.Arrival {
        ReadPosition.arrival(new, known: here, reading: reading, scrolled: scrolled, openFor: openFor)
    }
    #expect(arrival(there) == .jump)
    #expect(arrival(there, scrolled: true) == .ask && arrival(there, openFor: 60) == .ask)
    #expect(arrival(at("9", 50)) == .ignore && arrival(there, reading: "9") == .ignore && arrival(at("5", 300)) == .ignore)
    #expect(ReadPosition.arrival(there, known: nil, reading: nil, scrolled: false, openFor: 1) == .jump)
}

@Test func aDeletedPostContinuesAtTheNext() {
    #expect(ReadPosition.place(of: "7", in: ["5", "7", "9"]) == "7")
    #expect(ReadPosition.place(of: "8", in: ["5", "7", "10"]) == "10")
    #expect(ReadPosition.place(of: "11", in: ["5", "7"]) == nil && ReadPosition.place(of: "x", in: ["5"]) == nil)
}
