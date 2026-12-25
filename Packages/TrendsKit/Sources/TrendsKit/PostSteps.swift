import CoreGraphics

/// Moving through a feed with the keyboard (Mac): ↑ and ↓ go one post at a time.
public enum PostSteps {
    /// Where the visible part should start after ↓ (`down`) or ↑. `rows`: each row's top and bottom in the list,
    /// in order; `seen`: the visible part. A post taller than the window goes by in window-sized steps.
    public static func next(_ rows: [ClosedRange<CGFloat>], seen: ClosedRange<CGFloat>, down: Bool) -> CGFloat? {
        let top = seen.lowerBound, page = (seen.upperBound - top) * 0.9
        if down {
            guard let next = rows.first(where: { $0.lowerBound > top + 2 })?.lowerBound else {
                return rows.last.flatMap { $0.upperBound > seen.upperBound + 2 ? top + page : nil }
            }
            return min(next, top + page)
        }
        guard let before = rows.last(where: { $0.lowerBound < top - 2 }) else { return nil }
        return max(before.lowerBound, top - page)
    }
}
