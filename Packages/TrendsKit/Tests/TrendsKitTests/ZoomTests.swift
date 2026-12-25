import CoreGraphics
import Testing
@testable import TrendsKit

private let page = CGRect(x: 0, y: 0, width: 400, height: 800)
private let place = CGRect(x: 0, y: 100, width: 400, height: 300)

/// Where a spot of the image is on the page.
private func spot(_ p: CGPoint, _ z: Zoom) -> CGPoint {
    CGPoint(x: place.midX + z.offset.width + (p.x - place.width / 2) * z.scale, y: place.midY + z.offset.height + (p.y - place.height / 2) * z.scale)
}

@Test func zoomKeepsTheSpotUnderTheFingers() {
    let p = CGPoint(x: 300, y: 60)
    let once = Zoom().zoomed(to: 2, at: p, in: place.size)
    #expect(spot(p, once) == CGPoint(x: 300, y: 160))
    // Again at the same place on the page: the same spot stays.
    let twice = once.zoomed(to: 4, at: p, in: place.size)
    #expect(abs(spot(p, twice).x - 300) < 0.01 && abs(spot(p, twice).y - 160) < 0.01)
    #expect(twice.zoomed(to: 1, at: p, in: place.size).settled(place: place, page: page) == Zoom())
}

@Test func zoomLeavesNoEmptySpace() {
    func edges(_ z: Zoom) -> CGRect {
        CGRect(x: place.midX + z.offset.width - place.width * z.scale / 2, y: place.midY + z.offset.height - place.height * z.scale / 2,
               width: place.width * z.scale, height: place.height * z.scale)
    }
    let far = edges(Zoom(scale: 4, offset: CGSize(width: 5000, height: -5000)).settled(place: place, page: page))
    #expect(far.minX == 0 && far.maxY == 800)
    // Twice as large is 600 high, less than the page: wholly on it.
    let low = edges(Zoom(scale: 2, offset: CGSize(width: 0, height: 900)).settled(place: place, page: page))
    #expect(low.maxY == 800 && low.minX <= 0 && low.maxX >= 400)
    let held = Zoom(scale: 3, offset: CGSize(width: 50, height: 100))
    #expect(held.settled(place: place, page: page) == held)
    #expect(Zoom(scale: 20).settled(place: place, page: page).scale == Zoom.most)
}

@Test func aTallImageStaysSmaller() {
    let tall = CGRect(x: 0, y: 0, width: 400, height: 1600)   // twice the page
    // Pinched to 70%: stays there, and the page scrolls on.
    let some = Resting(Zoom(scale: 0.7), fit: 1, place: tall, page: page)
    #expect(abs(some.fit - 0.7) < 0.001 && some.zoom == Zoom())
    // Further: no smaller than wholly on the page.
    let whole = Resting(Zoom(scale: 0.5), fit: 0.7, place: CGRect(x: 60, y: 0, width: 280, height: 1120), page: page)
    #expect(abs(whole.fit - 0.5) < 0.001 && whole.zoom == Zoom())
    // Out again in steps, and past the page's width into a real zoom.
    let half = CGRect(x: 100, y: 0, width: 200, height: 800)
    #expect(abs(Resting(Zoom(scale: 1.5), fit: 0.5, place: half, page: page).fit - 0.75) < 0.001)
    let large = Resting(Zoom(scale: 4), fit: 0.5, place: half, page: page)
    #expect(large.fit == 1 && large.zoom.scale == 2)
    // The middle of the page shows the same spot: the image's middle.
    #expect(abs(tall.midY + large.zoom.offset.height - 400) < 0.001)
    // One that already fits goes back to the page's width.
    #expect(Resting(Zoom(scale: 0.6), fit: 1, place: place, page: page) == Resting(Zoom(), fit: 1, place: place, page: page))
}
