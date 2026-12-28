import SwiftUI
import TrendsKit

/// A post's images and videos, opened at the one that was tapped.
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

/// All images and videos of a post in its order, each as wide as the screen or window, with its alt
/// text folded below (user, 2026-12-24). Photos zoom with a pinch or a double tap. A video that was tapped starts playing.
struct ImagesPage: View {
    let ref: ImagesRef
    @State private var unfolded: Set<Int> = []
    /// The visible part of the page.
    @State private var page = CGRect(x: 0, y: 0, width: 400, height: 600)
    /// The zoomed-in image: above the others, and the page stands still.
    @State private var zoomed: Int?

    private var title: String {
        let nouns = Set(ref.images.map(\.noun))
        if ref.images.count == 1 { return ref.images[0].noun }
        return "\(ref.images.count) " + (nouns.count > 1 ? "Photos and Videos" : (nouns.first ?? "Photo") + "s")
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(Array(ref.images.enumerated()), id: \.offset) { index, image in
                        VStack(alignment: .leading, spacing: 0) {
                            let place = ref.images.count > 1 ? "\(index + 1) of \(ref.images.count). " : ""
                            if image.video != nil {
                                WideVideo(video: image, place: place, starts: index == ref.start, maxHeight: page.height * 0.85)
                            } else {
                                WideImage(image: image, place: place, page: page) { on in
                                    if on { zoomed = index } else if zoomed == index { zoomed = nil }
                                } resized: { anchor in
                                    withAnimation(.snappy) { proxy.scrollTo("image \(index)", anchor: anchor) }
                                }
                                .id("image \(index)")
                                .zIndex(1)   // over its own alt text
                            }
                            if let alt = image.altText { altText(alt, index) }
                        }
                        .zIndex(zoomed == index ? 1 : 0)
                        .id(index)
                    }
                }
            }
            .scrollDisabled(zoomed != nil)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if $0.height > 0 { page = $0 } }
            .onAppear { if ref.start > 0 { proxy.scrollTo(ref.start, anchor: .top) } }
        }
        .navigationTitle(title)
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
    /// The visible part of the page, in the window.
    let page: CGRect
    let zooms: (Bool) -> Void
    /// Its height on the page changed: scroll so that it lines up there (nil: only into view).
    let resized: (UnitPoint?) -> Void
    @State private var loaded: CGImage?
    @State private var problem: ImageLoader.Problem?
    @State private var tries = 0
    @AppStorage(SourceChoice.key) private var always = false
    private var allowed: Bool { SourceChoice.shared.allows(image, always: always) }
    private struct Try: Equatable { var number: Int, allowed: Bool }

    @State private var zoom = Zoom()
    /// Its width as a part of the page's: less than 1 after pinching a tall photo smaller (user, 2026-12-25).
    @State private var fit: CGFloat = 1
    /// The zoom when a pinch or drag began, and how far the finger had moved by then.
    @State private var pinchStart: Zoom?
    @State private var dragStart: (zoom: Zoom, moved: CGSize)?
    /// These also end when the system interrupts a gesture.
    @GestureState private var pinching = false
    @GestureState private var dragging = false
    /// The row it's in, as wide as the page, in the window.
    @State private var row = CGRect.zero
    /// Its place on the page without zoom, in the window.
    private var frame: CGRect { CGRect(x: row.midX - row.width * fit / 2, y: row.minY, width: row.width * fit, height: row.height) }
    private var least: CGFloat { Resting.least(fullHeight: row.height / fit, page: page) / fit }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            picture
            if loaded == nil, let problem {
                SourceNote(problem: problem, sources: [image.source]) { SourceChoice.shared.allow([image]) }
                    .padding(.horizontal)
                    .padding(.vertical, 4)
            }
        }
    }

    private var picture: some View {
        Group {
            if let loaded {
                Image(decorative: loaded, scale: 1).resizable().scaledToFit()
                    .frame(width: fit < 1 ? row.width * fit : nil)
                    .accessibilityElement()
                    .accessibilityLabel(place + image.spoken)
                    .accessibilityValue(zoom.isOn ? "Zoomed in" : fit < 1 ? "Zoomed out" : "")
                    .accessibilityAddTraits(.isImage)
                    .accessibilityZoomAction { action in
                        let to = action.direction == .zoomIn ? zoom.scale * 1.5 : zoom.scale / 1.5
                        settle(zoom.zoomed(to: to, at: CGPoint(x: frame.width / 2, y: frame.height / 2), in: frame.size, least: least))
                    }
                    .scaleEffect(zoom.scale)
                    .offset(zoom.offset)
                    .gesture(doubleTap)
                    .simultaneousGesture(pinch)
                    .simultaneousGesture(drag, isEnabled: zoom.isOn)
                    #if os(macOS)
                    .background { if zoom.isOn { ScrollWheel { d in settle(zoom.moved(by: d), animated: false) } } }
                    #endif
            } else {
                Rectangle().fill(.quaternary)
                    .aspectRatio(image.aspect ?? 4 / 3, contentMode: .fit)
                    .overlay {
                        if problem != nil { Button("Couldn't load the photo. Try Again") { tries += 1 } } else { ProgressView() }
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { row = $0 }
        .onChange(of: page.size) { settle(Zoom()) }   // turned or resized; a smaller size stays
        .onChange(of: zoom.isOn || pinching) { _, on in zooms(on) }
        .onChange(of: pinching) { _, on in if !on { pinchStart = nil; settle(zoom) } }
        .onChange(of: dragging) { _, on in if !on, dragStart != nil { dragStart = nil; if !pinching { settle(zoom) } } }
        .task(id: Try(number: tries, allowed: allowed)) {
            guard loaded == nil else { return }
            let source = allowed ? image.source : nil
            problem = nil
            // Sharp when zoomed in: Mastodon keeps photos up to about 3,840 pixels wide.
            var result = await ImageLoader.load(image.full, or: source, maxPixels: 4096)
            // Some servers no longer have the original of an old post, only the preview.
            if result.image == nil, image.full != image.url, !Task.isCancelled {
                let preview = await ImageLoader.load(image.url, maxPixels: 4096)
                if preview.image != nil { result = preview }
            }
            guard !Task.isCancelled else { return }
            loaded = result.image
            problem = result.problem
        }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .updating($pinching) { _, on, _ in on = true }
            .onChanged { value in
                let start = pinchStart ?? zoom
                pinchStart = start
                zoom = start.zoomed(to: start.scale * value.magnification, at: value.startLocation, in: frame.size, least: least)
            }
    }

    private var drag: some Gesture {
        DragGesture(coordinateSpace: .global)
            .updating($dragging) { _, on, _ in on = true }
            .onChanged { value in
                // During a pinch only that counts; a finger left over from it goes on from there.
                guard !pinching else { dragStart = nil; return }
                let start = dragStart ?? (zoom, value.translation)
                dragStart = start
                zoom = start.zoom.moved(by: value.translation - start.moved)
            }
            .onEnded { value in
                guard let start = dragStart, !pinching else { return }
                dragStart = nil
                settle(start.zoom.moved(by: value.predictedEndTranslation - start.moved))
            }
    }

    /// In at the tapped spot, or back to the page's width.
    private var doubleTap: some Gesture {
        SpatialTapGesture(count: 2).onEnded { tap in
            settle(zoom.isOn ? Zoom() : fit < 1 ? Zoom(scale: 1 / fit) : zoom.zoomed(to: Zoom.step, at: tap.location, in: frame.size))
        }
    }

    private func settle(_ to: Zoom, animated: Bool = true) {
        let rest = Resting(to, fit: fit, place: frame, page: page), was = fit, now = frame
        withAnimation(animated ? .snappy : nil) { zoom = rest.zoom; fit = rest.fit }
        guard rest.fit != was, !rest.zoom.isOn else { return }
        // The part of the photo in the middle of the page stays there.
        let height = now.height * rest.fit / was, seen = now.height * to.scale
        let part = (page.midY - (now.midY + to.offset.height - seen / 2)) / seen
        resized(height <= page.height ? nil : UnitPoint(x: 0.5, y: min(max((page.height / 2 - part * height) / (page.height - height), 0), 1)))
    }
}

private func - (a: CGSize, b: CGSize) -> CGSize { CGSize(width: a.width - b.width, height: a.height - b.height) }

#if os(macOS)
/// Two fingers on the trackpad, or a mouse wheel, move a zoomed image.
private struct ScrollWheel: NSViewRepresentable {
    let moved: (CGSize) -> Void

    final class Watcher {
        var moved: (CGSize) -> Void = { _ in }
        var monitor: Any?
    }
    func makeCoordinator() -> Watcher { Watcher() }
    func makeNSView(context: Context) -> NSView {
        let view = NSView(), watcher = context.coordinator
        watcher.moved = moved
        watcher.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak view] event in
            guard let window = view?.window, event.window === window else { return event }
            let by: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
            watcher.moved(CGSize(width: event.scrollingDeltaX * by, height: event.scrollingDeltaY * by))
            return nil
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.moved = moved }
    static func dismantleNSView(_ view: NSView, coordinator: Watcher) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
    }
}
#endif
