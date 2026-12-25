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
