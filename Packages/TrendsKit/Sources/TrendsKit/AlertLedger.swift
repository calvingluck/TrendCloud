import Foundation

/// What the app and its widget both need to know so nothing is alerted twice (DE): up to which notification each
/// account was checked, and when. A file in the App Group; a lock keeps the two from writing at once.
public struct AlertLedger: Sendable {
    public struct WidgetCheck: Codable, Sendable, Equatable {
        public var date: Date
        /// Nil: the check didn't get to its end.
        public var shown: Int?, refused: Int?, silent: Int?
        public init(date: Date = .now, shown: Int? = nil, refused: Int? = nil, silent: Int? = nil) {
            self.date = date; self.shown = shown; self.refused = refused; self.silent = silent
        }
    }
    private struct Content: Codable, Equatable {
        var last: [String: String] = [:]
        var checked: Date?
        var widget: WidgetCheck?
    }
    private let file: URL

    /// In Library, where development tools can read it from a connected phone.
    public init(directory: URL) {
        let folder = directory.appendingPathComponent("Library/Application Support", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("alerts.json")
    }

    private func read() -> Content? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Content.self, from: $0) }
    }

    /// Nil when it couldn't be saved. Never held while waiting for a server: iOS ends apps that sleep with a lock.
    @discardableResult private func change<T>(_ body: (inout Content) -> T) -> T? {
        let lock = open(file.path + ".lock", O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { return nil }
        defer { close(lock) }   // also unlocks
        guard flock(lock, LOCK_EX) == 0 else { return nil }
        let old = read() ?? Content()
        var new = old
        let result = body(&new)
        if new != old {
            guard let data = try? JSONEncoder().encode(new), (try? data.write(to: file, options: .atomic)) != nil else { return nil }
        }
        return result
    }

    /// Takes the notifications up to `newest` for the caller to alert. Returns where to start, or nil when there's
    /// nothing to alert: the first look at an account only finds out where to start.
    public func claim(_ account: String, newest: String) -> String? {
        change { all -> String? in
            guard let new = UInt64(newest) else { return nil }
            let from = all.last[account], old = from.flatMap { UInt64($0) } ?? 0
            if from == nil || new > old { all.last[account] = newest }
            return new > old ? from : nil
        } ?? nil
    }

    /// Whether a check may start: not within `pause` seconds of the last one, by the app or the widget.
    public func begin(pause: TimeInterval = 0, now: Date = .now) -> Bool {
        change { all in
            if pause > 0, let checked = all.checked, (0..<pause).contains(now.timeIntervalSince(checked)) { return false }
            all.checked = now
            return true
        } ?? false
    }

    public var widget: WidgetCheck? { read()?.widget }
    public func note(_ check: WidgetCheck) { change { $0.widget = check } }

    public func set(_ last: [String: String]) { change { $0.last = last } }
    public func forget(_ account: String) { change { $0.last[account] = nil } }
    /// What the app kept for itself before there was a ledger.
    public func adopt(_ last: [String: String]) { if !last.isEmpty, read() == nil { set(last) } }
}
