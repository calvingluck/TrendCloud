import Foundation
import Observation
import TrendsKit

/// Unread notifications of the logged-in accounts, kept by each account's server (CZ).
@Observable final class Unread {
    static let shared = Unread()
    private var accounts: [String: UnreadNotifications] = [:]
    /// Accounts whose server told where its bookmark is. Without it nothing is shown as unread.
    private var known: Set<String> = []
    /// The newest notifications each server sent, for alerts.
    @ObservationIgnored private(set) var latest: [String: [ServerNotification]] = [:]
    @ObservationIgnored private var syncing: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var synced: [String: Date] = [:]
    @ObservationIgnored private var moving: [String: Task<Void, Never>] = [:]

    func isUnread(_ entry: ActivityEntry, _ account: SavedAccount) -> Bool {
        known.contains(account.id) && entry.ids.contains { accounts[account.id]?.isUnread($0) ?? false }
    }

    /// "3", or "160+" when there are more than were looked at; nil for none.
    func count(_ kind: ActivityRef.Kind, _ account: SavedAccount) -> String? {
        guard known.contains(account.id), let all = accounts[account.id] else { return nil }
        let n = all.count(kind.received)
        return n == 0 ? nil : n.formatted() + (all.complete ? "" : "+")
    }

    /// When the account's server last answered.
    func answered(_ account: SavedAccount) -> Date? { synced[account.id] }
    func isKnown(_ account: SavedAccount) -> Bool { known.contains(account.id) }
    func isUnread(_ id: String, _ account: SavedAccount) -> Bool { known.contains(account.id) && accounts[account.id]?.isUnread(id) ?? false }
    /// How many of these kinds are unread, for the badge; nil when the server hasn't told yet.
    func count(_ kinds: Set<AlertKind>, _ account: SavedAccount) -> Int? {
        guard known.contains(account.id), let all = accounts[account.id] else { return nil }
        return kinds.isEmpty ? 0 : all.count(kinds.flatMap(\.notifications))
    }

    /// Asks the server for its bookmark and the notifications after it, at most every 15 seconds.
    func sync(_ account: SavedAccount, now: Bool = false) async {
        if let running = syncing[account.id] { return await running.value }
        if !now, let last = synced[account.id], last.timeIntervalSinceNow > -15 { return }
        let task = Task { await load(account) }
        syncing[account.id] = task
        await task.value
        syncing[account.id] = nil
    }

    private func load(_ account: SavedAccount) async {
        let client = AccountStore.shared.client(host: account.host, account: account.id)
        do {
            let bookmark = try await client.notificationBookmark()
            var all: [ServerNotification] = [], place: String?, end = false
            for _ in 0..<2 {
                let page = try await client.notifications(maxID: place, limit: 80)
                all += page.items
                place = page.next
                end = page.next == nil
                if end || bookmark == nil || UInt64(all.last?.id ?? "") ?? 0 <= UInt64(bookmark ?? "") ?? 0 { break }
            }
            // Never set: what's there now counts as read, so the first look doesn't show years of it as new.
            if bookmark == nil, let newest = all.first?.id { try await client.setNotificationBookmark(newest) }
            guard AccountStore.shared.accounts.contains(account) else { return }
            accounts[account.id, default: .init()].move(to: bookmark ?? all.first?.id ?? "0")
            known.insert(account.id)
            synced[account.id] = .now
            latest[account.id] = all
            note(all, end: end, account)
            Alerts.shared.mark()
        } catch {}   // Unread marks are an extra: the pages say what's wrong with the server themselves.
    }

    /// Notifications a page loaded: the newest ones, of every kind.
    func note(_ all: [ServerNotification], end: Bool, _ account: SavedAccount) {
        accounts[account.id, default: .init()].note(all, end: end)
        // Those the pages leave out can't be looked at.
        let muted = UserDefaults(suiteName: TrendStore.appGroup)?.bool(forKey: TrendStore.feedKey("muted", home: true)) ?? false
        let left = all.filter { one in
            guard let status = one.status else { return false }
            return status.isHidden(in: "notifications") && !muted
                || PostStates.shared.hides(ListedPost(status: status, server: account.host, account: account.id))
        }
        see(left.map(\.id), account)
    }

    func see(_ ids: [String], _ account: SavedAccount) {
        let new = ids.filter { accounts[account.id]?.isUnread($0) ?? false }
        if !new.isEmpty {
            accounts[account.id]?.see(new)
            Alerts.shared.mark()
        }
        guard known.contains(account.id), accounts[account.id]?.next != nil, moving[account.id] == nil else { return }
        moving[account.id] = Task {
            try? await Task.sleep(for: .seconds(1))   // several rows at a time
            await move(account)
            moving[account.id] = nil
        }
    }

    private func move(_ account: SavedAccount) async {
        guard let next = accounts[account.id]?.next, let new = UInt64(next) else { return }
        let client = AccountStore.shared.client(host: account.host, account: account.id)
        do {
            // Another device may be further already; the server would let the bookmark go back.
            let there = try await client.notificationBookmark()
            if new > UInt64(there ?? "") ?? 0 { try await client.setNotificationBookmark(next) }
            accounts[account.id]?.move(to: there ?? "0")
            accounts[account.id]?.move(to: next)
        } catch {}   // tried again with the next one seen
    }

    func forget(_ account: SavedAccount) {
        accounts[account.id] = nil
        known.remove(account.id)
        synced[account.id] = nil
        latest[account.id] = nil
        Alerts.shared.forget(account)
    }
}
