import SwiftUI
import TrendsKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Where posts and hashtags open (decision H): an app for each source, chosen on the first tap,
/// kept per device, changeable in Settings. Headlines (articles) always open in the browser.
///
/// Link formats (checked 2026-12-17): the Mastodon app and Mona both open a post when its https
/// link has their scheme instead ("mastodon://host/@user/123", "mona://host/@user/123").
/// Mastodon opens hashtags only through search ("mastodon://search?query=%23tag").
/// When an app doesn't take a link, the browser opens it instead.
enum OpenApp: String, CaseIterable, Identifiable {
    case browser, mona, mastodon

    var id: String { rawValue }

    var name: String {
        switch self {
        case .browser: "Browser"
        case .mona: "Mona"
        case .mastodon: "Mastodon"
        }
    }

    private var scheme: String? {
        switch self {
        case .browser: nil
        case .mona: "mona"
        case .mastodon: "mastodon"
        }
    }

    /// Apps that can open this source's links.
    static func apps(for source: SourceKind) -> [OpenApp] {
        switch source {
        case .mastodon: allCases
        case .bluesky: [.browser]
        }
    }

    /// The ones installed on this device (the browser always is).
    static func installed(for source: SourceKind) -> [OpenApp] {
        apps(for: source).filter(\.isInstalled)
    }

    var isInstalled: Bool {
        guard let scheme, let probe = URL(string: scheme + "://") else { return true }
        #if os(iOS)
        return UIApplication.shared.canOpenURL(probe)
        #else
        return NSWorkspace.shared.urlForApplication(toOpen: probe) != nil
        #endif
    }

    /// A post's web link as this app opens it.
    /// Mastodon-style links ("/@anna/1157…") swap the scheme for the app's. Other fediverse links
    /// (Misskey "/notes/abc", Lemmy "/post/123"): the Mastodon app gets a search for the https link,
    /// which is what pasting it does (opens Misskey posts, user 2026-12-18); Mona can't open them
    /// (it opens and fails, so the browser fallback never runs), so they open in the browser (BB),
    /// until many apps are tested.
    func url(forPost web: URL) -> URL {
        guard let scheme, var parts = URLComponents(url: web, resolvingAgainstBaseURL: false) else { return web }
        let mastodonStyle = web.path.range(of: #"^/@[^/]+/[0-9]+$"#, options: .regularExpression) != nil
        if !mastodonStyle {
            guard self == .mastodon else { return web }
            return URL(string: "mastodon://search?query="
                       + web.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!) ?? web
        }
        parts.scheme = scheme
        return parts.url ?? web
    }

    /// A profile's web link as this app opens it: Mastodon through search, like pasting it; Mona like a
    /// post's (not verified yet).
    func url(forProfile web: URL) -> URL {
        guard self == .mona, web.path.hasPrefix("/@"), var parts = URLComponents(url: web, resolvingAgainstBaseURL: false) else { return url(forPost: web) }
        parts.scheme = scheme
        return parts.url ?? web
    }

    /// A hashtag's page on a server, as this app opens it.
    func url(forTag tag: String, host: String) -> URL? {
        switch self {
        case .browser: URL(string: "https://\(host)/tags/\(tag)")
        case .mona: URL(string: "mona://\(host)/tags/\(tag)")
        case .mastodon:
            URL(string: "mastodon://search?query=" + ("#" + tag).addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)
        }
    }

    // MARK: The choice, per device

    private static func key(_ source: SourceKind) -> String { "openIn." + source.rawValue }

    /// The chosen app, or nil to ask on the next tap. A chosen app that was deleted counts as not chosen.
    static func chosen(for source: SourceKind) -> OpenApp? {
        guard let app = UserDefaults.standard.string(forKey: key(source)).flatMap(OpenApp.init), app.isInstalled else { return nil }
        return app
    }

    static func choose(_ app: OpenApp?, for source: SourceKind) {
        UserDefaults.standard.set(app?.rawValue, forKey: key(source))
    }

    /// The Settings choice as stored: "" = Ask Once (default), "askAlways", or an app's raw value.
    static let askAlwaysValue = "askAlways"
    static func setting(for source: SourceKind) -> String {
        if asksAlways(for: source) { return askAlwaysValue }
        return chosen(for: source)?.rawValue ?? ""
    }
    static func setSetting(_ value: String, for source: SourceKind) {
        UserDefaults.standard.set(value.isEmpty ? nil : value, forKey: key(source))
    }
    /// "Ask Always" (user, 2026-12-18): ask on every tap and don't remember the answer.
    static func asksAlways(for source: SourceKind) -> Bool {
        UserDefaults.standard.string(forKey: key(source)) == askAlwaysValue
    }

    /// The app to use without asking: the chosen one, or the browser when it's the only choice.
    static func current(for source: SourceKind) -> OpenApp? {
        if let app = chosen(for: source) { return app }
        let apps = installed(for: source)
        return apps.count == 1 ? apps[0] : nil
    }
}

/// Something to open once an app is known.
struct OpenRequest: Identifiable {
    enum Target { case post(URL), profile(URL), tag(String, host: String) }
    let id = UUID()
    let source: SourceKind
    let target: Target
}

/// Opens posts and hashtags in the chosen app, asking on the first tap (decision H).
struct OpenInModifier: ViewModifier {
    @Binding var request: OpenRequest?
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Open posts with", isPresented: Binding(
                get: { request != nil }, set: { if !$0 { request = nil } }),
                titleVisibility: .visible, presenting: request) { pending in
                ForEach(OpenApp.installed(for: pending.source)) { app in
                    Button(app.name) {
                        if !OpenApp.asksAlways(for: pending.source) { OpenApp.choose(app, for: pending.source) }
                        open(pending, in: app)
                    }
                }
            } message: { pending in
                Text(OpenApp.asksAlways(for: pending.source) ? "You can change this in Settings."
                     : "Trend Cloud will remember this. You can change it in Settings.")
            }
    }

    private func open(_ pending: OpenRequest, in app: OpenApp) {
        Self.open(pending, in: app, with: openURL)
    }

    /// Opens in the app; if the app doesn't take the link, the browser opens it.
    static func open(_ pending: OpenRequest, in app: OpenApp, with openURL: OpenURLAction) {
        let web: URL?, target: URL?
        switch pending.target {
        case .post(let url):
            web = url; target = app.url(forPost: url)
        case .profile(let url):
            web = url; target = app.url(forProfile: url)
        case .tag(let tag, let host):
            web = OpenApp.browser.url(forTag: tag, host: host); target = app.url(forTag: tag, host: host)
        }
        guard let target else { return }
        openURL(target) { accepted in
            if !accepted, let web, web != target { openURL(web) }
        }
    }
}

/// "Open in ▸" with the installed apps, in a post's or profile's menu.
struct OpenInMenu: View {
    var source: SourceKind = .mastodon
    let target: OpenRequest.Target
    @Environment(\.openURL) private var openURL

    var body: some View {
        Menu("Open in", systemImage: "arrow.up.forward.app") {
            ForEach(OpenApp.installed(for: source)) { app in
                Button(app.name) { OpenInModifier.open(OpenRequest(source: source, target: target), in: app, with: openURL) }
            }
        }
    }
}

extension View {
    func openIn(_ request: Binding<OpenRequest?>) -> some View { modifier(OpenInModifier(request: request)) }
}
