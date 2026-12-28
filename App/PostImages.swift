import ImageIO
import SwiftUI
import Synchronization
import TrendsKit

/// A post's images and videos under its text: one at its own shape, several as a grid of up to four.
struct PostImages: View {
    let images: [PostImage]
    /// Red outline on images without alt text: a setting per source (decision AP).
    var outlineMissingAlt = false
    @Environment(\.openImages) private var openImages
    /// What went wrong with each one that didn't load.
    @State private var problems: [Int: ImageLoader.Problem] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            pictures
            // One note for the post, about those that failed.
            let failed = problems.keys.sorted().filter { $0 < images.count }
            if let first = failed.first, let problem = failed.compactMap({ problems[$0] }).first(where: \.offersSource) ?? problems[first] {
                SourceNote(problem: problem, sources: failed.filter { problems[$0]?.offersSource == true }.map { images[$0].sourcePreview }) {
                    SourceChoice.shared.allow(images)
                }
            }
        }
    }

    @ViewBuilder private var pictures: some View {
        if images.count == 1, let image = images.first {
            // Whole image, never cropped (except extreme panoramas and strips).
            let shape = min(max(image.aspect ?? 4 / 3, 0.4), 3)
            RemoteImage(image: image, outlineMissingAlt: outlineMissingAlt, problem: $problems[0]) { open(0) }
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
                            RemoteImage(image: image, outlineMissingAlt: outlineMissingAlt, problem: $problems[start + offset]) { open(start + offset) }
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
    @Binding var problem: ImageLoader.Problem?
    let open: () -> Void
    @State private var loaded: CGImage?
    @AppStorage(SourceChoice.key) private var always = false
    private var failed: Bool { problem != nil }
    private struct Want: Equatable { var url: URL, source: URL? }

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
            .accessibilityValue(failed ? "Couldn't load" : image.length ?? "")
            .accessibilityAddTraits([.isImage, .isButton])
            .accessibilityAction(.default, open)
            .task(id: Want(url: image.url, source: SourceChoice.shared.allows(image, always: always) ? image.sourcePreview : nil)) {
                guard loaded == nil, !image.lacksPreview else { return }
                let source = SourceChoice.shared.allows(image, always: always) ? image.sourcePreview : nil
                let result = await ImageLoader.load(image.url, or: source, after: problem, maxPixels: 1200)
                // Scrolled away: try again when the row comes back.
                guard !Task.isCancelled else { return }
                loaded = result.image
                problem = result.problem
            }
    }
}

enum ImageLoader {
    /// Why a picture didn't load, in words for the reader.
    nonisolated struct Problem: Equatable, Sendable {
        var text: String
        /// Asking the server it was posted on could help.
        var offersSource = true
    }
    nonisolated struct Answer: Sendable {
        var image: CGImage?
        var problem: Problem?
    }

    /// Mastodon deletes its copies of other servers' photos after a while and then gives a "/media_proxy/" address,
    /// which fetches them again, but only 30 times in 10 minutes. Until when each server refuses more, and its words:
    nonisolated private static let refusing = Mutex<[String: (until: Date, problem: Problem)]>([:])

    /// Decoded off the main thread, at most `maxPixels` on the long side. `source` is the same picture on the server
    /// it was posted on: give it only when the reader allowed that. It's asked when `url` doesn't work, or at once
    /// when that is known already (`after`).
    @concurrent nonisolated static func load(_ url: URL, or source: URL? = nil, after known: Problem? = nil, maxPixels: Int) async -> Answer {
        var answer = Answer(problem: known)
        if known == nil || source == nil { answer = await fetch(url, maxPixels: maxPixels) }
        guard answer.image == nil, let source, source != url, !Task.isCancelled else { return answer }
        answer = await fetch(source, maxPixels: maxPixels)
        answer.problem?.offersSource = false
        return answer
    }

    /// What the server says about a file the player couldn't play; nil when it does give the file.
    @concurrent nonisolated static func problem(at url: URL) async -> Problem? {
        if let known = refusal(url) { return known }
        do {
            let (bytes, response) = try await URLSession.shared.bytes(from: url)
            defer { bytes.task.cancel() }
            guard let response = response as? HTTPURLResponse, response.statusCode >= 400 else { return nil }
            var body = Data()
            for try await byte in bytes { body.append(byte); if body.count >= 2000 { break } }
            return note(response, body, url)
        } catch { return unreachable(url, error) }
    }

    nonisolated static func refusal(_ url: URL) -> Problem? {
        guard url.path().hasPrefix("/media_proxy/"), let host = url.host() else { return nil }
        return refusing.withLock { $0[host].flatMap { $0.until > .now ? $0.problem : nil } }
    }

    /// The server's own words when it gives any.
    nonisolated private static func note(_ response: HTTPURLResponse, _ body: Data, _ url: URL) -> Problem {
        let host = url.host() ?? "The server", code = response.statusCode
        let said = (try? JSONDecoder().decode([String: String].self, from: body))?["error"] ?? HTTPURLResponse.localizedString(forStatusCode: code).localizedCapitalized
        let problem = Problem(text: "Error from \(host): \(said) (\(code))")
        if code == 429, url.path().hasPrefix("/media_proxy/") {
            let end = response.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
            refusing.withLock { $0[host] = (min(end ?? .distantFuture, .now + 600), problem) }
        }
        return problem
    }

    nonisolated private static func unreachable(_ url: URL, _ error: any Error) -> Problem {
        Problem(text: "\(url.host() ?? "The server"): \(error.localizedDescription)", offersSource: (error as? URLError)?.code != .notConnectedToInternet)
    }

    @concurrent nonisolated private static func fetch(_ url: URL, maxPixels: Int) async -> Answer {
        if let known = refusal(url) { return Answer(problem: known) }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(from: url) } catch { return Answer(problem: unreachable(url, error)) }
        if let response = response as? HTTPURLResponse, response.statusCode != 200 { return Answer(problem: note(response, data, url)) }
        let unreadable = Answer(problem: Problem(text: "\(url.host() ?? "The server") didn't send a picture this app can show."))
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return unreadable }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return unreadable }
        return Answer(image: image)
    }
}
