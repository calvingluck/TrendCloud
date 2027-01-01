import Foundation
import Testing
@testable import TrendsKit

private func ledger() -> (AlertLedger, AlertLedger) {
    let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    return (AlertLedger(directory: place), AlertLedger(directory: place))
}

@Test func eachNotificationIsAlertedOnce() {
    let (app, widget) = ledger()
    #expect(app.claim("a@x", newest: "10") == nil)      // the first look
    #expect(widget.claim("a@x", newest: "10") == nil)   // nothing newer
    #expect(widget.claim("a@x", newest: "12") == "10")
    #expect(app.claim("a@x", newest: "12") == nil)      // the widget had it
    #expect(app.claim("a@x", newest: "11") == nil && app.claim("a@x", newest: "13") == "12")   // never back
    #expect(app.claim("b@x", newest: "5") == nil)
    app.forget("a@x"); #expect(widget.claim("a@x", newest: "20") == nil)
}

@Test func appAndWidgetAtOnceShareTheWork() async {
    let (app, widget) = ledger()
    app.set(["a@x": "0"])
    let claims = await withTaskGroup(of: [(UInt64, UInt64)].self) { group in
        for one in [app, widget] {
            group.addTask { (1...200).compactMap { n in one.claim("a@x", newest: String(n)).map { (UInt64($0)!, UInt64(n)) } } }
        }
        return await group.reduce(into: []) { $0 += $1 }
    }
    // Every number from 1 to 200 is in one claim only.
    #expect(claims.flatMap { Array($0.0 + 1 ... $0.1) }.sorted() == Array(1...200))
}

@Test func theWidgetWaitsAfterAnyCheck() {
    let (app, widget) = ledger(), now = Date.now
    #expect(app.begin(now: now) && !widget.begin(pause: 300, now: now + 60) && widget.begin(pause: 300, now: now + 301))
    #expect(app.begin(now: now + 302))   // the app never waits
    widget.note(.init(date: now, shown: 2, refused: 0, silent: 1)); #expect(app.widget?.shown == 2)
}

@Test func theLedgerAdoptsOnlyOnce() {
    let (app, _) = ledger()
    app.adopt(["a@x": "7"]); app.adopt(["a@x": "3"])
    #expect(app.claim("a@x", newest: "8") == "7")
}
