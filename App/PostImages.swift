import ImageIO
import SwiftUI
import TrendsKit

/// A post's images and videos under its text: one at its own shape, several as a grid of up to four.
struct PostImages: View {
    let images: [PostImage]
    /// Red outline on images without alt text: a setting per source (decision AP).
    var outlineMissingAlt = false
    @Environment(\.openImages) private var openImages

    var body: some View {
        if images.count == 1, let image = images.first {
            // Whole image, never cropped (except extreme panoramas and strips).
            let shape = min(max(image.aspect ?? 4 / 3, 0.4), 3)
            RemoteImage(image: image, outlineMissingAlt: outlineMissingAlt) { open(0) }
                .aspectRatio(shape, contentMode: .fit)
                // At most 360 high, limited by width: a height limit left empty space around wide images.
                .frame(maxWidth: min(560, 360 * shape))
        } else {
            let shown = Array(images.prefix(4))
            VStack(spacing: 4) {
                ForEach(Array(stride(from: 0, to: shown.count, by: 2)), id: \.self) { start in
                    let row = Array(shown[start..<min(start + 2, shown.count)])
                    HStack(spacing: 4) {
                        ForEach(Array(row.enumerated()), id: \.offset) { offset, image in
                            RemoteImage(image: image, outlineMissingAlt: outlineMissingAlt) { open(start + offset) }
                                .aspectRatio(row.count == 1 ? 8 / 3 : 4 / 3, contentMode: .fit)
                                .overlay(alignment: .bottomTrailing) {
                                    if start + offset == 3, images.count > 4 { more(images.count - 4).allowsHitTesting(false) }
                                }
                        }
                    }
                }
            }
            .frame(maxWidth: 560)
        }
    }

    private func open(_ index: Int) { openImages.open(ImagesRef(images: images, start: index)) }

    private func more(_ count: Int) -> some View {
        Text("+\(count)")
            .font(.app(.caption).weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())
            .padding(6)
            .accessibilityLabel("and \(count) more")
    }
}

/// One image, loaded when its row appears. Its space is kept while loading, so rows don't jump.
private struct RemoteImage: View {
    let image: PostImage
    let outlineMissingAlt: Bool
    let open: () -> Void
    @State private var loaded: CGImage?
    @State private var failed = false

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if let loaded {
                    Image(decorative: loaded, scale: 1).resizable().scaledToFill()
                } else if failed, image.video == nil {
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
                }
            }
            .overlay { if image.video != nil { PlaySymbol() } }
            .overlay(alignment: .bottomLeading) {
                if let note = image.length ?? (image.video?.loops == true ? "GIF" : nil) {
                    Text(note)
                        .font(.app(.caption).weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.regularMaterial, in: Capsule())
                        .padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                // Images without alt text stand out (user, 2026-12-17), where the setting is on.
                if outlineMissingAlt, image.altText == nil {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(.red, lineWidth: 3)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(image.spoken)
            .accessibilityValue(image.length ?? "")
            .accessibilityAddTraits([.isImage, .isButton])
            .accessibilityAction(.default, open)
            .task(id: image.url) {
                guard loaded == nil, !image.lacksPreview else { return }
                failed = false
                let result = await ImageLoader.load(image.url, maxPixels: 1200)
                // Scrolled away: try again when the row comes back.
                guard !Task.isCancelled else { return }
                loaded = result
                failed = result == nil
            }
    }
}

enum ImageLoader {
    /// Decoded off the main thread, at most `maxPixels` on the long side.
    @concurrent nonisolated static func load(_ url: URL, maxPixels: Int) async -> CGImage? {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
