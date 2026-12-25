import CoreGraphics

/// How far an image is zoomed in, and how far it's moved from its place on the page.
public struct Zoom: Sendable, Equatable {
    public var scale: CGFloat = 1
    public var offset: CGSize = .zero
    public init(scale: CGFloat = 1, offset: CGSize = .zero) { self.scale = scale; self.offset = offset }

    public static let most: CGFloat = 8
    /// What a double tap zooms to.
    public static let step: CGFloat = 3
    public var isOn: Bool { scale > 1.01 }

    /// Zoomed to `new` while the spot under the fingers stays there. `point` is in the image's own place
    /// (`size`), whatever the zoom. A pinch may go a little past the limits; `settled` puts it back.
    public func zoomed(to new: CGFloat, at point: CGPoint, in size: CGSize) -> Zoom {
        let new = min(max(new, 0.7), Self.most * 1.3)
        let x = point.x - size.width / 2, y = point.y - size.height / 2
        return Zoom(scale: new, offset: CGSize(width: x - (x - offset.width) / scale * new, height: y - (y - offset.height) / scale * new))
    }

    public func moved(by d: CGSize) -> Zoom { Zoom(scale: scale, offset: CGSize(width: offset.width + d.width, height: offset.height + d.height)) }

    /// Where it comes to rest: within the limits, without empty space beside an image that's larger than the
    /// page, and with a smaller one wholly on it. `place`: the image's place without zoom, `page`: what's visible.
    public func settled(place: CGRect, page: CGRect) -> Zoom {
        guard isOn else { return Zoom() }
        let s = min(scale, Self.most)
        // Shrinking back to the limit keeps the middle of the page still.
        let r = s / scale
        func rest(_ mid: CGFloat, _ length: CGFloat, _ offset: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            let center = (low + high) / 2
            let whole = length * s, wanted = center + (mid + offset - center) * r
            let a = low + whole / 2, b = high - whole / 2   // the image's low edge, its high edge at the page's
            return min(max(wanted, min(a, b)), max(a, b)) - mid
        }
        return Zoom(scale: s, offset: CGSize(width: rest(place.midX, place.width, offset.width, page.minX, page.maxX),
                                             height: rest(place.midY, place.height, offset.height, page.minY, page.maxY)))
    }
}
