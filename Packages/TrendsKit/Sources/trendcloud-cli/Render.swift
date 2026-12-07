import AppKit
import CoreText
import Foundation
import ImageIO
import TrendsKit
import UniformTypeIdentifiers

/// Draws word-cloud samples as PNGs (macOS only; the apps will draw with SwiftUI).
enum CloudRenderer {
    struct Theme {
        var name: String
        var background: CGColor
        var steady: CGColor
        var rising: CGColor
        var falling: CGColor
    }

    static func hex(_ s: String) -> CGColor {
        let v = UInt32(s.dropFirst(), radix: 16) ?? 0
        return CGColor(srgbRed: CGFloat(v >> 16 & 0xff) / 255, green: CGFloat(v >> 8 & 0xff) / 255,
                       blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    // Text-contrast-checked: light 5.5 / 6.1 / 17.6 : 1 on white; dark 6.9 / 7.2 / 15.3 : 1 on #191919.
    static let light = Theme(name: "light", background: hex("#ffffff"), steady: hex("#191919"),
                             rising: hex("#c62f2f"), falling: hex("#1d62b5"))
    static let dark = Theme(name: "dark", background: hex("#191919"), steady: hex("#efefef"),
                            rising: hex("#ff7a6b"), falling: hex("#6fa8f0"))

    static func font(_ size: CGFloat) -> CTFont {
        NSFont.systemFont(ofSize: size, weight: .semibold) as CTFont
    }

    static func line(_ text: String, _ size: CGFloat, _ color: CGColor) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    static let measure: CloudLayoutEngine.Measure = { text, size in
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line(text, size, hex("#000000")), &ascent, &descent, nil)
        return CGSize(width: ceil(width), height: ceil(ascent + descent))
    }

    /// Draws the layout inside `margin` and writes a PNG at `scale`× (3 = iPhone).
    static func png(_ layout: CloudLayout, directions: [String: TrendDirection], theme: Theme,
                    margin: CGFloat, title: String?, to url: URL, scale: CGFloat = 3) throws {
        let titleHeight: CGFloat = title == nil ? 0 : 18
        let canvas = CGSize(width: layout.size.width + 2 * margin, height: layout.size.height + 2 * margin + titleHeight)
        let ctx = CGContext(data: nil, width: Int(canvas.width * scale), height: Int(canvas.height * scale),
                            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(theme.background)
        ctx.fill(CGRect(origin: .zero, size: canvas))
        if let title {
            let l = line(title, 11, theme.steady)
            ctx.textPosition = CGPoint(x: margin, y: canvas.height - margin + 2 - 11)
            CTLineDraw(l, ctx)
        }
        for word in layout.words {
            let color: CGColor = switch directions[word.key] ?? .steady {
            case .rising: theme.rising
            case .falling: theme.falling
            case .steady: theme.steady
            }
            let l = line(word.text, word.fontSize, color)
            var ascent: CGFloat = 0, descent: CGFloat = 0
            _ = CTLineGetTypographicBounds(l, &ascent, &descent, nil)
            // Layout y runs down from the top; CoreGraphics y runs up.
            let top = margin + titleHeight + word.frame.minY
            ctx.textPosition = CGPoint(x: margin + word.frame.minX, y: canvas.height - top - ascent)
            CTLineDraw(l, ctx)
        }
        let image = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }
}
