import SwiftUI
import TrendsKit

/// A post's images, opened at the one that was tapped.
nonisolated struct ImagesRef: Hashable, Sendable {
    var images: [PostImage]
    var start: Int
}

nonisolated struct OpenImagesAction: Sendable {
    var open: @MainActor @Sendable (ImagesRef) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var openImages = OpenImagesAction()
}

/// All images of a post in its order, each as wide as the screen or window, with its alt text
/// folded below (user, 2026-12-24).
struct ImagesPage: View {
    let ref: ImagesRef
    @State private var unfolded: Set<Int> = []

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(Array(ref.images.enumerated()), id: \.offset) { index, image in
                        VStack(alignment: .leading, spacing: 0) {
                            WideImage(image: image, place: ref.images.count > 1 ? "\(index + 1) of \(ref.images.count). " : "")
                            if let alt = image.altText { altText(alt, index) }
                        }
                        .id(index)
                    }
                }
            }
            .onAppear { if ref.start > 0 { proxy.scrollTo(ref.start, anchor: .top) } }
        }
        .navigationTitle(ref.images.count == 1 ? "Photo" : "\(ref.images.count) Photos")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder private func altText(_ alt: String, _ index: Int) -> some View {
        let shown = unfolded.contains(index)
        Button {
            if shown { unfolded.remove(index) } else { unfolded.insert(index) }
        } label: {
            HStack {
                Text("Alt Text").fontWeight(.semibold)
                Image(systemName: shown ? "chevron.up" : "chevron.down").imageScale(.small)
                Spacer()
            }
            .padding(.horizontal)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .accessibilityValue(shown ? "Shown" : "Hidden")
        if shown {
            Text(alt).textSelection(.enabled).padding(.horizontal).padding(.bottom, 8)
        }
    }
}

private struct WideImage: View {
    let image: PostImage
    let place: String
    @State private var loaded: CGImage?
    @State private var failed = false
    @State private var tries = 0

    var body: some View {
        Group {
            if let loaded {
                Image(decorative: loaded, scale: 1).resizable().scaledToFit()
                    .accessibilityElement()
                    .accessibilityLabel(place + image.spoken)
                    .accessibilityAddTraits(.isImage)
            } else {
                Rectangle().fill(.quaternary)
                    .aspectRatio(image.aspect ?? 4 / 3, contentMode: .fit)
                    .overlay {
                        if failed { Button("Couldn't load the photo. Try Again") { tries += 1 } } else { ProgressView() }
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: tries) {
            failed = false
            var result = await ImageLoader.load(image.full, maxPixels: 3000)
            // Some servers no longer have the original of an old post, only the preview.
            if result == nil, image.full != image.url, !Task.isCancelled { result = await ImageLoader.load(image.url, maxPixels: 3000) }
            guard !Task.isCancelled else { return }
            loaded = result
            failed = result == nil
        }
    }
}
