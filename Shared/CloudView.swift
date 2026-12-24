import CoreText
import SwiftUI
import TrendsKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Word colors (contrast and colorblind checked, 2026-12-06): rising red, falling blue, steady = text.
enum CloudColors {
    static let rising = Color(light: 0xC62F2F, dark: 0xFF7A6B)
    static let falling = Color(light: 0x1D62B5, dark: 0x6FA8F0)

    static func color(_ direction: TrendDirection) -> Color {
        switch direction {
        case .rising: rising
        case .falling: falling
        case .steady: .primary
        }
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        func rgb(_ v: UInt32) -> (CGFloat, CGFloat, CGFloat) {
            (CGFloat(v >> 16 & 0xFF) / 255, CGFloat(v >> 8 & 0xFF) / 255, CGFloat(v & 0xFF) / 255)
        }
        let (lr, lg, lb) = rgb(light), (dr, dg, db) = rgb(dark)
        #if os(watchOS)
        self = Color(red: dr, green: dg, blue: db)   // the Watch is always dark
        #elseif canImport(UIKit)
        self = Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: dr, green: dg, blue: db, alpha: 1)
                                               : UIColor(red: lr, green: lg, blue: lb, alpha: 1)
        })
        #else
        self = Color(NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: dr, green: dg, blue: db, alpha: 1) : NSColor(srgbRed: lr, green: lg, blue: lb, alpha: 1)
        })
        #endif
    }
}

/// Text measuring for the layout engine, with the font the cloud draws in.
enum CloudText {
    nonisolated static func font(_ size: CGFloat) -> CTFont {
        #if canImport(UIKit)
        UIFont.systemFont(ofSize: size, weight: .semibold) as CTFont
        #else
        NSFont.systemFont(ofSize: size, weight: .semibold) as CTFont
        #endif
    }

    nonisolated static let measure: CloudLayoutEngine.Measure = { text, size in
        let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font(size)]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return CGSize(width: ceil(width), height: ceil(ascent + descent))
    }

    /// As drawn: "#SilentSunday ↑". Arrows are for the eye; VoiceOver hears the short label only.
    static func drawn(_ item: TrendSnapshot.Item) -> String {
        switch item.direction {
        case .rising: item.shown + " ↑"
        case .falling: item.shown + " ↓"
        case .steady: item.shown
        }
    }
}

/// The word cloud: horizontal words, in rank order like text by default (decision AI) or
/// biggest in the middle (decision K). Each word is its own
/// VoiceOver element with a short label, in rank order (AD), so Read All goes from most
/// mentioned to least; the intro comes first.
struct CloudView: View {
    var items: [TrendSnapshot.Item]
    var intro: String?
    var minFont: CGFloat = 12
    var maxFont: CGFloat = 36
    var style: CloudLayoutEngine.Style = TrendStore.cloudStyle
    var onSelect: ((TrendSnapshot.Item) -> Void)? = nil
    /// Widgets: each word is a link that opens its page in the app.
    var linked = false

    private let speech = CloudSpeech()

    var body: some View {
        GeometryReader { geometry in
            let engine = {
                var e = CloudLayoutEngine(minFont: minFont, maxFont: maxFont, measure: CloudText.measure)
                e.style = style
                return e
            }()
            let words = items.map { CloudWord(key: $0.id, text: CloudText.drawn($0), weight: Double($0.weight)) }   // size = accounts + Lemmy posts
            let layout = engine.layout(words, in: geometry.size)
            let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            ZStack(alignment: .topLeading) {
                if let intro {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityElement()
                        .accessibilityLabel(intro)
                        .accessibilityHint(CloudSpeech.readAllHint)
                        .accessibilitySortPriority(Double(layout.words.count + 1))
                }
                ForEach(Array(layout.words.enumerated()), id: \.element.key) { rank, word in
                    if let item = byID[word.key] {
                        wordText(word.text, size: word.fontSize, item: item)
                            .position(x: word.frame.midX, y: word.frame.midY)
                            .accessibilityLabel(speech.label(item))
                            .accessibilityAddTraits(onSelect == nil ? [] : .isButton)
                            .accessibilitySortPriority(Double(layout.words.count - rank))
                            .onTapGesture { onSelect?(item) }
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder private func wordText(_ text: String, size: CGFloat, item: TrendSnapshot.Item) -> some View {
        let drawn = Text(text)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(CloudColors.color(item.direction))
            .fixedSize()
        if linked { Link(destination: item.link) { drawn } } else { drawn }
    }
}
