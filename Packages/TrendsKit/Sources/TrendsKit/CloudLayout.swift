import CoreGraphics
import Foundation

/// A word to place: `text` is what's drawn (e.g. "#SilentSunday ↑"), `weight` its score.
public struct CloudWord: Sendable, Equatable {
    public var key: String
    public var text: String
    public var weight: Double

    public init(key: String, text: String, weight: Double) {
        self.key = key; self.text = text; self.weight = weight
    }
}

public struct PlacedWord: Sendable, Codable, Equatable {
    public var key: String
    public var text: String
    public var fontSize: CGFloat
    public var frame: CGRect
}

public struct CloudLayout: Sendable, Codable {
    public var size: CGSize
    public var words: [PlacedWord]
    /// Keys that didn't fit even at the smallest scale (the smallest words go first).
    public var dropped: [String]
    /// How many words kept their previous position.
    public var kept: Int
    /// The font scale that made everything fit (1 = the requested sizes).
    public var scale: CGFloat
    /// The weight that got the largest font, reused by the next layout while it's close.
    public var referenceWeight: Double = 0

    /// Word centers as fractions of the canvas, saved so the next layout keeps positions.
    public var anchors: [String: CGPoint] {
        Dictionary(uniqueKeysWithValues: words.map {
            ($0.key, CGPoint(x: $0.frame.midX / size.width, y: $0.frame.midY / size.height))
        })
    }
}

/// Lays out a word cloud (design decision K): horizontal words only, biggest near the center,
/// and stable positions: a word with a saved anchor goes back to its spot (only its size
/// changes), new words fill the gaps, and the layout starts over only when too many words changed.
///
/// Text measuring is passed in, so the same engine serves the app, widgets and the Watch
/// (CoreText on each) and tests (a fixed-width fake). Deterministic: the same input gives
/// the same layout, which widgets need because they are drawn ahead of time.
public struct CloudLayoutEngine: Sendable {
    public typealias Measure = @Sendable (_ text: String, _ fontSize: CGFloat) -> CGSize

    public var minFont: CGFloat
    public var maxFont: CGFloat
    /// Space between separate words, as a share of the larger font: about twice a normal space
    /// side by side, so a phrase's own single space ("TikTok settlement") reads as one entry
    /// and neighbors ("Texas", "chief") don't look like a phrase.
    public var horizontalGap: CGFloat = 0.33
    public var verticalGap: CGFloat = 0.12
    /// Never shrink text below this when fitting.
    public var smallestFont: CGFloat = 10
    /// Start over when more than this share of words have no saved position.
    public var relayoutShare = 0.5
    /// Centered (default): biggest in the middle, positions kept between refreshes.
    /// Ranked: words flow in rank order like text, rows centered; positions follow the ranks.
    public enum Style: String, Codable, Sendable { case centered, ranked }
    public var style: Style = .centered
    public var measure: Measure

    public init(minFont: CGFloat, maxFont: CGFloat, measure: @escaping Measure) {
        self.minFont = minFont; self.maxFont = maxFont; self.measure = measure
    }

    /// Font size from weight: area grows with weight, so size grows with its square root.
    /// Relative to the top word only, so words arriving or leaving at the bottom don't resize
    /// (and push around) everything else.
    public func fontSize(_ weight: Double, lowest: Double, highest: Double) -> CGFloat {
        guard highest > 0 else { return minFont }
        let t = sqrt(max(0, min(1, weight / highest)))
        return max(minFont, minFont + (maxFont - minFont) * CGFloat((t - 0.2) / 0.8))
    }

    /// `previous` is the last layout of this cloud. Its positions, scale and reference weight are
    /// reused so sizes (and so positions) change only as much as the weights did.
    public func layout(_ words: [CloudWord], in size: CGSize, previous: CloudLayout? = nil) -> CloudLayout {
        var seen: Set<String> = []
        let unique = words.filter { seen.insert($0.key).inserted }   // one entry per key
        let sorted = unique.sorted { $0.weight != $1.weight ? $0.weight > $1.weight : $0.key < $1.key }
        let lowest = sorted.last?.weight ?? 0
        var highest = sorted.first?.weight ?? 0
        if style == .ranked { return ranked(sorted, size: size, lowest: lowest, highest: highest) }

        // Keep old positions only if most words had one.
        var anchors = previous?.anchors ?? [:]
        let withAnchor = sorted.filter { anchors[$0.key] != nil }.count
        if sorted.isEmpty || Double(sorted.count - withAnchor) / Double(sorted.count) > relayoutShare { anchors = [:] }
        // Words with a saved spot go first, so newcomers fill the gaps around them.
        let order = sorted.filter { anchors[$0.key] != nil } + sorted.filter { anchors[$0.key] == nil }

        // Same reference weight as last time while the top is within 30% of it, so one word
        // overtaking the top doesn't resize every other word.
        if !anchors.isEmpty, let ref = previous?.referenceWeight, ref > 0, abs(highest - ref) / ref <= 0.3 {
            highest = ref
        }
        var scale: CGFloat = anchors.isEmpty ? 1 : min(1, max(0.5, previous?.scale ?? 1))
        var best: CloudLayout? = nil
        while true {
            var attempt = place(order, size: size, anchors: anchors, scale: scale, lowest: lowest, highest: highest)
            attempt.referenceWeight = highest
            if attempt.dropped.isEmpty { return attempt }
            if best == nil || attempt.words.count > best!.words.count { best = attempt }
            // Shrink everything (small words stop at `smallestFont`) down to half size, then
            // keep the attempt that fit the most words; the smallest words are the ones left out.
            let next = scale * 0.9
            if next < 0.5 { break }
            scale = next
        }
        return best!
    }

    /// Rank order, like text: fill a row left to right, center it, start the next; shrink to fit.
    private func ranked(_ sorted: [CloudWord], size: CGSize, lowest: Double, highest: Double) -> CloudLayout {
        var scale: CGFloat = 1
        while true {
            var rows: [[(word: CloudWord, font: CGFloat, box: CGSize)]] = [[]]
            var rowWidth: CGFloat = 0
            for word in sorted {
                let font = max(smallestFont, fontSize(word.weight, lowest: lowest, highest: highest) * scale)
                let box = measure(word.text, font)
                let gap = rows[rows.count - 1].isEmpty ? 0 : horizontalGap * max(font, rows[rows.count - 1].last!.font)
                if !rows[rows.count - 1].isEmpty && rowWidth + gap + box.width > size.width {
                    rows.append([]); rowWidth = 0
                    rows[rows.count - 1].append((word, font, box)); rowWidth = box.width
                } else {
                    rows[rows.count - 1].append((word, font, box)); rowWidth += gap + box.width
                }
            }
            let heights = rows.map { $0.map(\.box.height).max() ?? 0 }
            let fonts = rows.map { $0.map(\.font).max() ?? 0 }
            let total = heights.reduce(0, +) + zip(fonts.dropFirst(), fonts).map { verticalGap * max($0, $1) }.reduce(0, +)
            let fits = total <= size.height && rows.allSatisfy { row in
                row.map(\.box.width).reduce(0, +) <= size.width
            }
            if fits || scale * 0.9 < 0.5 {
                var placed: [PlacedWord] = []
                var dropped: [String] = []
                var y = max(0, (size.height - total) / 2)
                for (r, row) in rows.enumerated() {
                    if r > 0 { y += verticalGap * max(fonts[r], fonts[r - 1]) }
                    let width = row.enumerated().map { i, e in e.box.width + (i == 0 ? 0 : horizontalGap * max(e.font, row[i - 1].font)) }.reduce(0, +)
                    var x = max(0, (size.width - width) / 2)
                    for (i, e) in row.enumerated() {
                        if i > 0 { x += horizontalGap * max(e.font, row[i - 1].font) }
                        // Bottom-aligned in the row, so words of different sizes share a line.
                        let frame = CGRect(x: x, y: y + heights[r] - e.box.height, width: e.box.width, height: e.box.height)
                        if frame.maxY <= size.height + 0.5 && frame.maxX <= size.width + 0.5 {
                            placed.append(PlacedWord(key: e.word.key, text: e.word.text, fontSize: e.font, frame: frame))
                        } else { dropped.append(e.word.key) }
                        x += e.box.width
                    }
                    y += heights[r]
                }
                var result = CloudLayout(size: size, words: placed, dropped: dropped, kept: 0, scale: scale)
                result.referenceWeight = highest
                return result
            }
            scale *= 0.9
        }
    }

    private func place(_ order: [CloudWord], size: CGSize, anchors: [String: CGPoint], scale: CGFloat,
                       lowest: Double, highest: Double) -> CloudLayout {
        var placed: [PlacedWord] = []
        var taken: [(frame: CGRect, font: CGFloat)] = []
        var dropped: [String] = []
        var kept = 0
        let bounds = CGRect(origin: .zero, size: size)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)

        for word in order {
            let font = max(smallestFont, fontSize(word.weight, lowest: lowest, highest: highest) * scale)
            let box = measure(word.text, font)
            let anchor = anchors[word.key].map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            guard let frame = spiral(from: anchor ?? center, box: box, font: font, key: word.key, bounds: bounds,
                                     taken: taken) else {
                dropped.append(word.key); continue
            }
            if let anchor, abs(frame.midX - anchor.x) < 1, abs(frame.midY - anchor.y) < 1 { kept += 1 }
            placed.append(PlacedWord(key: word.key, text: word.text, fontSize: font, frame: frame))
            taken.append((frame, font))
        }
        // Words kept in importance order for drawing and VoiceOver.
        let rank = Dictionary(uniqueKeysWithValues: order.sorted {
            $0.weight != $1.weight ? $0.weight > $1.weight : $0.key < $1.key
        }.enumerated().map { ($1.key, $0) })
        placed.sort { rank[$0.key]! < rank[$1.key]! }
        return CloudLayout(size: size, words: placed, dropped: dropped, kept: kept, scale: scale)
    }

    /// Walks an Archimedean spiral (stretched to the canvas shape) out from `start` until the
    /// box fits inside the canvas without touching a placed word.
    private func spiral(from start: CGPoint, box: CGSize, font: CGFloat, key: String, bounds: CGRect,
                        taken: [(frame: CGRect, font: CGFloat)]) -> CGRect? {
        func clear(_ frame: CGRect) -> Bool {
            !taken.contains { other in
                let size = max(font, other.font)
                return frame.insetBy(dx: -horizontalGap * size, dy: -verticalGap * size).intersects(other.frame)
            }
        }
        let aspect = bounds.width / max(bounds.height, 1)
        let startAngle = Double(Self.stableHash(key) % 628) / 100   // a different but fixed direction per word
        let maxRadius = Double(hypot(bounds.width, bounds.height))
        var theta = 0.0
        while true {
            let r = 1.5 * theta
            if r > maxRadius { return nil }
            let x = start.x + CGFloat(r * cos(theta + startAngle)) * max(aspect, 1)
            let y = start.y + CGFloat(r * sin(theta + startAngle)) / max(1 / aspect, 1)
            let frame = CGRect(x: x - box.width / 2, y: y - box.height / 2, width: box.width, height: box.height)
            if bounds.contains(frame), clear(frame) { return frame }
            theta += r < 10 ? 0.5 : 5 / max(r, 1)   // about 5 pt along the curve per step
        }
    }

    /// FNV-1a: Swift's `hashValue` changes every launch, and layouts must not.
    static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }
}
