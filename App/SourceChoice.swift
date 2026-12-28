import SwiftUI
import TrendsKit

/// Which photos and videos may come from the server they were posted on, when the reader's own server doesn't give
/// its copy. That server then sees the reader's Internet address, so the app asks each time, unless the setting is on
/// (user, 2026-12-27).
@Observable final class SourceChoice {
    static let shared = SourceChoice()
    static let key = "loadsFromSource"
    static let warning = "Your Internet address is visible to the server as it would be if you opened the post in a browser."

    /// Chosen since the app started: also for the full size, and when the post scrolls back.
    private var chosen: Set<URL> = []

    func allows(_ image: PostImage, always: Bool) -> Bool {
        always || [image.source, image.sourcePreview].contains { $0.map(chosen.contains) ?? false }
    }
    func allow(_ images: [PostImage]) { chosen.formUnion(images.flatMap { [$0.source, $0.sourcePreview] }.compactMap(\.self)) }
}

/// Below a photo or video that didn't load: what the server said, and the button to get it from where it was posted.
struct SourceNote: View {
    let problem: ImageLoader.Problem
    /// The servers that would be asked; empty when there's nowhere else to ask.
    let hosts: [String]
    let load: () -> Void

    init(problem: ImageLoader.Problem, sources: [URL?], load: @escaping () -> Void) {
        self.problem = problem
        let names = sources.compactMap { $0?.host() }
        hosts = problem.offersSource ? names.enumerated().filter { names.firstIndex(of: $0.element) == $0.offset }.map(\.element) : []
        self.load = load
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(problem.text).foregroundStyle(.secondary)
            if !hosts.isEmpty {
                Button(action: load) {
                    Text("Click to load from \(hosts.formatted(.list(type: .and))). Privacy Warning: your Internet address is visible to the server as it would be if you opened the post in a browser.")
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
        }
        .font(.app(.footnote))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 4)
    }
}
