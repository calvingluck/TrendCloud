#if !os(watchOS)
import Foundation
import Security
import TrendsKit
import UserNotifications

/// Hands alerts to the system, from the app or its widget.
nonisolated enum AlertPoster {
    /// `handle`: the account, named when there are several.
    static func post(_ alerts: [ServerAlert], account: String, handle: String?) async -> (shown: Int, refused: Int) {
        var shown = 0, refused = 0
        for (n, alert) in alerts.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.subtitle = [alert.time(), handle].compactMap(\.self).joined(separator: " · ")
            content.body = alert.body
            content.threadIdentifier = account
            content.userInfo = ["account": account, "ids": alert.ids]
            if n == alerts.count - 1 { content.sound = .default }   // one sound for all
            do {
                try await UNUserNotificationCenter.current()
                    .add(UNNotificationRequest(identifier: account + "/" + (alert.ids.first ?? ""), content: content, trigger: nil))
                shown += 1
            } catch { refused += 1 }
        }
        return (shown, refused)
    }
}

#if os(iOS)
/// What the widget needs to check for notifications (DE), in a Keychain item of its own that the App Group shares:
/// only the tokens, on this device only. The app writes it, and deletes it when alerts are switched off or everyone
/// has logged out.
nonisolated struct WidgetLogins: Codable, Equatable, Sendable {
    struct Login: Codable, Equatable, Sendable { var id, handle, host, userID, token: String }
    var logins: [Login]
    /// The kinds switched on in Settings.
    var kinds: Set<String>

    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "cc.gluck.trendcloud.widget", kSecAttrAccount: "logins",
         kSecAttrAccessGroup: TrendStore.appGroup]
    }
    static func load() -> WidgetLogins? {
        var query = Self.query, found: CFTypeRef?
        query[kSecReturnData] = true
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(WidgetLogins.self, from: data)
    }
    /// Nil deletes them.
    @discardableResult static func save(_ new: WidgetLogins?) -> Bool {
        let gone = SecItemDelete(query as CFDictionary)
        guard let new else { return gone == errSecSuccess || gone == errSecItemNotFound }
        guard let data = try? JSONEncoder().encode(new) else { return false }
        var item = query
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

/// The widget's own look for notifications when iOS updates it, which goes on when the app isn't woken anymore.
nonisolated enum WidgetAlerts {
    /// Skipped when the app or the widget checked in the last 5 minutes.
    static func check(_ ledger: AlertLedger = AlertLedger(directory: TrendStore.shared().directory), pause: TimeInterval = 300) async {
        guard let all = WidgetLogins.load(), !all.logins.isEmpty,
              await UNUserNotificationCenter.current().notificationSettings().authorizationStatus != .denied,
              ledger.begin(pause: pause) else { return }
        let start = Date.now
        ledger.note(.init(date: start))
        let kinds = Set(all.kinds.compactMap(AlertKind.init(rawValue:)))
        let results = await withTaskGroup(of: (shown: Int, refused: Int, unread: Int)?.self) { group in
            for login in all.logins {
                group.addTask { await check(login, kinds: kinds, named: all.logins.count > 1, ledger) }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        let good = results.compactMap(\.self)
        if good.count == results.count { try? await UNUserNotificationCenter.current().setBadgeCount(good.map(\.unread).reduce(0, +)) }
        ledger.note(.init(date: start, shown: good.map(\.shown).reduce(0, +), refused: good.map(\.refused).reduce(0, +),
                          silent: results.count - good.count))
    }

    /// Nil when the server didn't answer.
    private static func check(_ login: WidgetLogins.Login, kinds: Set<AlertKind>, named: Bool,
                              _ ledger: AlertLedger) async -> (shown: Int, refused: Int, unread: Int)? {
        let client = MastodonClient(host: login.host, token: login.token, timeout: 8)
        let mark: String?, page: Page<ServerNotification>
        do {
            mark = try await client.notificationBookmark()
            page = try await client.notifications(limit: 40)
        } catch { return nil }
        // Without a bookmark nothing counts as unread; the app sets the first one.
        guard let bookmark = mark else { return (0, 0, 0) }
        var unread = UnreadNotifications()
        unread.move(to: bookmark)
        unread.note(page.items, end: page.next == nil)
        // The pages leave these out, unless Settings shows muted words.
        if !(UserDefaults(suiteName: TrendStore.appGroup)?.bool(forKey: TrendStore.feedKey("muted", home: true)) ?? false) {
            unread.see(page.items.filter { $0.status?.isHidden(in: "notifications") ?? false }.map(\.id))
        }
        let left = kinds.isEmpty ? 0 : unread.count(kinds.flatMap(\.notifications))
        guard let newest = ServerAlert.newest(page.items), let from = ledger.claim(login.id, newest: newest) else { return (0, 0, left) }
        let alerts = ServerAlert.alerts(for: page.items, after: from, kinds: kinds, reader: login.userID) { unread.isUnread($0) }
        let done = await AlertPoster.post(alerts, account: login.id, handle: named ? login.handle : nil)
        return (done.shown, done.refused, left)
    }
}
#endif
#endif
