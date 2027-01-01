#if os(iOS)
import BackgroundTasks
import UIKit
#else
import AppKit
#endif
import Observation
import SwiftUI
import TrendsKit
import UserNotifications

/// Alerts and the badge for the logged-in accounts' notifications (DD, on by default). The app asks the servers
/// itself: every 5 minutes on the Mac while it runs, and on the iPhone whenever iOS lets it. No server of ours is involved.
@Observable final class Alerts: NSObject {
    static let shared = Alerts()
    nonisolated static let task = "cc.gluck.trendcloud.notifications"
    private static let store = UserDefaults.standard

    /// Settings › Notifications.
    var isOn: Bool = store.object(forKey: "alerts") as? Bool ?? true {
        didSet {
            guard isOn != oldValue else { return }
            Self.store.set(isOn, forKey: "alerts")
            shareLogins()
            if isOn {
                ledger.set([:])   // only what comes from now on
                Task { await start() }
            } else {
                center.removeAllDeliveredNotifications()
                #if os(iOS)
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.task)
                #endif
                mark()
            }
        }
    }
    private(set) var kinds = Set(AlertKind.allCases.filter { store.object(forKey: "alerts." + $0.rawValue) as? Bool ?? true })
    func set(_ kind: AlertKind, _ on: Bool) {
        if on { kinds.insert(kind) } else { kinds.remove(kind) }
        Self.store.set(on, forKey: "alerts." + kind.rawValue)
        shareLogins()
        mark()
    }
    /// The person said no when the system asked, or switched alerts off in the system's settings.
    private(set) var isDenied = false
    /// The account whose alert was tapped; the main screen opens its notifications.
    var opened: String?

    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    @ObservationIgnored private var checking: Task<Void, Never>?
    @ObservationIgnored private var marking: Task<Void, Never>?
    /// The newest notification each account was checked up to.
    @ObservationIgnored private let ledger = {
        guard !AccountStore.isDemo else { return AlertLedger(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)) }
        let ledger = AlertLedger(directory: TrendStore.shared().directory)
        ledger.adopt(store.dictionary(forKey: "alerts.last") as? [String: String] ?? [:])
        return ledger
    }()
    /// Unread notifications when an account's server last answered, for the badge.
    @ObservationIgnored private var counts = store.dictionary(forKey: "alerts.counts") as? [String: Int] ?? [:] {
        didSet { if counts != oldValue, !AccountStore.isDemo { Self.store.set(counts, forKey: "alerts.counts") } }
    }

    /// Alerts handed to the system, and those it didn't take, since launch.
    @ObservationIgnored private var shown = 0
    @ObservationIgnored private var refused = 0

    /// Debug builds: `-alertsTest YES` with `-demo YES` shows anna's four unread ones a few seconds after launch.
    private static let isTest: Bool = {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "alertsTest") == "YES"
        #else
        return false
        #endif
    }()
    private var works: Bool { isOn && (!AccountStore.isDemo || Self.isTest) }

    /// At launch, before the system hands over a tapped alert.
    func launch() {
        center.delegate = self
        #if os(macOS)
        Task {
            while true {
                try? await Task.sleep(for: .seconds(10))
                await check()
                try? await Task.sleep(for: .seconds(290))
            }
        }
        #endif
    }

    /// The app came to the front, or someone logged in. The system's question comes only once there's an account.
    func start() async {
        shareLogins()
        guard works, !AccountStore.shared.accounts.isEmpty else { return }
        #if os(iOS)
        await schedule()   // not only on leaving: an app swiped away at once may never get to ask
        #endif
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .badge, .sound])
        }
        isDenied = await center.notificationSettings().authorizationStatus == .denied
        if Self.isTest { ledger.set(["anna@demo.example": "596"]); try? await Task.sleep(for: .seconds(3)) }
        #if DEBUG && os(iOS)
        // `-alertsBackground YES` with `-alertsTest YES`: as if iOS had woken the app.
        if Self.isTest, UserDefaults.standard.string(forKey: "alertsBackground") == "YES" { return await background() }
        // `-alertsWidget YES`: as if iOS had updated the widget.
        if Self.isTest, UserDefaults.standard.string(forKey: "alertsWidget") == "YES" { return await WidgetAlerts.check(ledger, pause: 0) }
        #endif
        await check()
    }

    /// Asks every account's server for what's new.
    func check() async {
        if let checking { return await checking.value }
        let run = Task {
            guard works else { return }
            _ = ledger.begin()
            await withTaskGroup(of: Void.self) { group in
                for account in AccountStore.shared.accounts { group.addTask { await self.check(account) } }
            }
            mark()
            await marking?.value   // before iOS puts the app to sleep again
        }
        checking = run
        await run.value
        checking = nil
    }

    private func check(_ account: SavedAccount) async {
        await Unread.shared.sync(account, now: true)
        guard isOn, AccountStore.shared.accounts.contains(account), let all = Unread.shared.latest[account.id],
              let newest = ServerAlert.newest(all) else { return }
        // Nothing on the first look, which only finds out where to start, or when the widget was faster.
        guard let from = ledger.claim(account.id, newest: newest) else { return }
        let alerts = ServerAlert.alerts(for: all, after: from, kinds: kinds, reader: account.userID) { Unread.shared.isUnread($0, account) }
        let done = await AlertPoster.post(alerts, account: account.id, handle: AccountStore.shared.accounts.count > 1 ? account.handle : nil)
        shown += done.shown
        refused += done.refused
    }

    /// Something was read, here or elsewhere: the badge follows, and alerts for it go away.
    func mark() {
        guard !AccountStore.isDemo || Self.isTest else { return }
        marking?.cancel()
        marking = Task {
            let accounts = AccountStore.shared.accounts
            for account in accounts {
                if let n = Unread.shared.count(kinds, account) { counts[account.id] = n }
            }
            counts = counts.filter { one in accounts.contains { $0.id == one.key } }
            try? await center.setBadgeCount(isOn ? counts.values.reduce(0, +) : 0)
            guard !Task.isCancelled else { return }
            let read = await center.deliveredNotifications().filter { one in
                let info = one.request.content.userInfo
                guard let id = info["account"] as? String, let ids = info["ids"] as? [String] else { return false }
                guard let account = accounts.first(where: { $0.id == id }) else { return true }   // logged out
                return Unread.shared.isKnown(account) && !ids.contains { Unread.shared.isUnread($0, account) }
            }.map(\.request.identifier)
            if !read.isEmpty { center.removeDeliveredNotifications(withIdentifiers: read) }
        }
    }

    func forget(_ account: SavedAccount) {
        ledger.forget(account.id)
        counts[account.id] = nil
        shareLogins()
        mark()
    }

    /// Keeps the widget's copy of the logins like the app's: none while alerts are off.
    private func shareLogins() {
        #if os(iOS)
        guard !AccountStore.isDemo || Self.isTest else { return }
        let accounts = AccountStore.shared.accounts
        let logins = accounts.compactMap { one in
            AccountStore.shared.token(of: one).map { WidgetLogins.Login(id: one.id, handle: one.handle, host: one.host, userID: one.userID, token: $0) }
        }
        // The Keychain can't be read before the first unlock after a restart.
        guard logins.count == accounts.count || UIApplication.shared.isProtectedDataAvailable else { return }
        let new = isOn && !logins.isEmpty ? WidgetLogins(logins: logins, kinds: Set(kinds.map(\.rawValue))) : nil
        if new != WidgetLogins.load() { WidgetLogins.save(new) }
        #endif
    }
    /// The widget's last check, for Settings.
    var widgetCheck: AlertLedger.WidgetCheck? { ledger.widget }

    /// Where the system lets the person allow alerts again.
    func openSystemSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
        #else
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
        #endif
    }

    #if os(iOS)
    /// Asks iOS to wake the app in 15 minutes or later. iOS decides when, by how often the app is used.
    func schedule() async {
        guard works, !AccountStore.shared.accounts.isEmpty else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.task)
        request.earliestBeginDate = .now + 15 * 60
        do {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
            log.asked = .now
            log.refusal = nil
        } catch {
            log.refusal = "\(error.localizedDescription) (\((error as NSError).code))"
        }
    }

    func background() async {
        log.checked = .now
        log.result = nil
        await schedule()
        let start = Date.now, before = (shown: shown, refused: refused)
        await check()
        let silent = AccountStore.shared.accounts.filter { (Unread.shared.answered($0) ?? .distantPast) < start }.count
        log.result = .init(shown: shown - before.shown, refused: refused - before.refused, silent: silent)
    }

    /// What became of the checks in the background, for Settings (DF): iOS alone decides when they run.
    struct Log: Codable {
        /// When iOS last accepted the request to wake the app, or why it didn't.
        var asked: Date?
        var refusal: String?
        /// When iOS last woke the app; without a result the check didn't get to its end.
        var checked: Date?
        var result: Result?
        struct Result: Codable { var shown, refused, silent: Int }
    }
    private(set) var log = store.data(forKey: "alerts.log").flatMap { try? JSONDecoder().decode(Log.self, from: $0) } ?? Log() {
        didSet { Self.store.set(try? JSONEncoder().encode(log), forKey: "alerts.log") }
    }
    #endif

    /// `trendcloud://notifications?account=calvin@gluck.cc`, how a click on the Mac also brings back a closed window.
    static func account(in link: URL) -> String? {
        guard link.scheme == "trendcloud", link.host() == "notifications" else { return nil }
        return URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "account" }?.value
    }

    private func open(_ account: String) {
        #if os(iOS)
        opened = account
        #else
        var link = URLComponents(string: "trendcloud://notifications")!
        link.queryItems = [URLQueryItem(name: "account", value: account)]
        NSWorkspace.shared.open([link.url!], withApplicationAt: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        #endif
    }
}

extension Alerts: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        #if os(iOS)
        // Nobody needs a banner over the app itself; they wait in Notification Center.
        completionHandler(UserDefaults.standard.string(forKey: "alertsTest") == "YES" ? [.banner, .list] : [.list])
        #else
        completionHandler([.banner, .list, .sound])
        #endif
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let account = response.notification.request.content.userInfo["account"] as? String {
            Task { @MainActor in Alerts.shared.open(account) }
        }
        completionHandler()
    }
}

/// Settings › Notifications.
struct AlertSettings: View {
    private let alerts = Alerts.shared

    var body: some View {
        Section {
            Toggle("Show notifications", isOn: Binding(get: { alerts.isOn }, set: { alerts.isOn = $0 }))
            if alerts.isOn {
                if alerts.isDenied {
                    Text("Notifications are switched off for Trend Cloud in the system's settings.").foregroundStyle(.secondary)
                    Button("Open System Settings") { alerts.openSystemSettings() }
                }
                ForEach(AlertKind.allCases, id: \.self) { kind in
                    Toggle(kind.title, isOn: Binding(get: { alerts.kinds.contains(kind) }, set: { alerts.set(kind, $0) }))
                }
                #if os(iOS)
                BackgroundChecks(log: alerts.log)
                WidgetChecks(last: alerts.widgetCheck)
                #endif
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text(Self.note)
        }
    }

    #if os(iOS)
    private static let note = "For all your accounts, with the number of unread ones on the app's icon. Trend Cloud asks your servers itself, whenever iOS lets it, so notifications can come hours late, or not until you open the app. Swiping the app away in the app switcher can stop them until you open it again. With the Trend Cloud widget on your Home Screen, the widget checks too."
    #else
    private static let note = "For all your accounts, with the number of unread ones on the app's icon. Trend Cloud asks your servers itself, every 5 minutes while it's open."
    #endif
}

#if os(iOS)
/// When the app last checked while it was closed, and what kept it from checking or alerting (DF).
private struct BackgroundChecks: View {
    let log: Alerts.Log
    @Environment(\.scenePhase) private var scenePhase   // back from the system's settings: look again

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Last checked in the background: \(log.checked.map(Self.time) ?? "Never")")
            ForEach(details, id: \.self) { Text($0).font(.app(.footnote)).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
        .id(scenePhase)
    }

    private var details: [String] {
        var all: [String] = []
        if log.checked != nil {
            if let result = log.result {
                all += Self.lines(shown: result.shown, refused: result.refused, silent: result.silent)
            } else {
                all.append("The check didn't finish.")
            }
        }
        switch UIApplication.shared.backgroundRefreshStatus {
        case .denied: all.append("Background App Refresh is switched off for Trend Cloud in the system's settings.")
        case .restricted: all.append("Background App Refresh isn't allowed on this device.")
        default: break
        }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { all.append("Low Power Mode is on, so iOS may not let the app check.") }
        if let refusal = log.refusal {
            all.append("iOS didn't accept the last request to check: \(refusal)")
        } else if let asked = log.asked {
            all.append("Last asked iOS for a check: \(Self.time(asked))")
        }
        return all
    }

    static func lines(shown: Int, refused: Int, silent: Int) -> [String] {
        var all = [shown == 1 ? "1 notification shown" : "\(shown) notifications shown"]
        if refused > 0 { all.append("\(refused) couldn't be shown") }
        if silent > 0 { all.append(silent == 1 ? "No answer for 1 account" : "No answer for \(silent) accounts") }
        return all
    }

    static func time(_ date: Date) -> String {
        let style = DateFormatter()
        style.dateStyle = .medium
        style.timeStyle = .short
        style.doesRelativeDateFormatting = true
        return style.string(from: date)
    }
}

/// When the widget last checked (DE).
private struct WidgetChecks: View {
    let last: AlertLedger.WidgetCheck?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Last checked by the widget: \(last.map { BackgroundChecks.time($0.date) } ?? "Never")")
            ForEach(details, id: \.self) { Text($0).font(.app(.footnote)).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }

    private var details: [String] {
        guard let last else { return [] }
        guard let shown = last.shown else { return ["The check didn't finish."] }
        return BackgroundChecks.lines(shown: shown, refused: last.refused ?? 0, silent: last.silent ?? 0)
    }
}
#endif
