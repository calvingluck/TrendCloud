import AuthenticationServices
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The system's login sheet, showing a server's own login page. Started directly, because SwiftUI's
/// `webAuthenticationSession` found no window to show it in (2026-12-24).
final class LoginSheet: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let window: ASPresentationAnchor
    private var session: ASWebAuthenticationSession?

    private init(window: ASPresentationAnchor) { self.window = window }

    /// Returns the address the page ends on. A private browser session: it shares no cookies, so a
    /// second account on the same server can log in too.
    static func open(_ page: URL, scheme: String) async throws -> URL {
        guard let window = currentWindow else { throw ASWebAuthenticationSessionError(.presentationContextInvalid) }
        let sheet = LoginSheet(window: window)
        defer { sheet.session = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: page, callback: .customScheme(scheme)) { @Sendable url, error in
                if let url { continuation.resume(returning: url) } else {
                    continuation.resume(throwing: error ?? ASWebAuthenticationSessionError(.canceledLogin))
                }
            }
            session.presentationContextProvider = sheet
            session.prefersEphemeralWebBrowserSession = true
            sheet.session = session
            session.start()   // a failed start also reports through the handler
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }

    private static var currentWindow: ASPresentationAnchor? {
        #if os(iOS)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.keyWindow ?? scene?.windows.first
        #else
        return NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible }
        #endif
    }
}
