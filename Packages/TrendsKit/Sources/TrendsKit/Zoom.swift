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
    /// `least`: how small it may stay (see `Resting`).
    public func zoomed(to new: CGFloat, at point: CGPoint, in size: CGSize, least: CGFloat = 1) -> Zoom {
        let new = min(max(new, least * 0.7), Self.most * 1.3)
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

/// How an image rests after a pinch: as wide as the page or larger (`zoom`), or narrower, so that more of a
/// tall one is on the page (`fit`, a part of the page's width; then the page keeps scrolling).
public struct Resting: Sendable, Equatable {
    public var fit: CGFloat
    public var zoom: Zoom

    /// The smallest it stays: all of it on the page, or as wide as the page when that's already so.
    public static func least(fullHeight: CGFloat, page: CGRect) -> CGFloat {
        fullHeight > 0 && page.height > 0 ? min(1, page.height / fullHeight) : 1
    }

    /// `place`: where the image is now without `zoom`, at the width `fit`; its top stays there.
    public init(_ zoom: Zoom, fit: CGFloat, place: CGRect, page: CGRect) {
        let total = fit * zoom.scale
        if total <= 1.01 {
            // Almost the page's width counts as that.
            self.fit = total > 0.97 ? 1 : max(total, Self.least(fullHeight: place.height / fit, page: page))
            self.zoom = Zoom()
            return
        }
        let full = CGRect(x: place.midX - place.width / fit / 2, y: place.minY, width: place.width / fit, height: place.height / fit)
        self.fit = 1
        // The larger place has its middle further down.
        self.zoom = Zoom(scale: total, offset: CGSize(width: zoom.offset.width, height: zoom.offset.height + place.midY - full.midY)).settled(place: full, page: page)
    }
}
