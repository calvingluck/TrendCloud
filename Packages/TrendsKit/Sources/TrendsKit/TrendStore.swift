import Foundation

/// The files the app shares with its widgets and the Watch: the latest snapshot and the
/// hashtag-capitals cache. Lives in the App Group container `group.cc.gluck.trendcloud`.
public struct TrendStore: Sendable {
    public static let appGroup = "group.cc.gluck.trendcloud"
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// The App Group container; Application Support when there is none (unsigned builds, tests).
    public static func shared() -> TrendStore {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("TrendCloud", isDirectory: true)
        return TrendStore(directory: base)
    }

    var snapshotURL: URL { directory.appendingPathComponent("snapshot.json") }
    var casingURL: URL { directory.appendingPathComponent("casing.json") }

    public func snapshot() -> TrendSnapshot? { read(snapshotURL) }

    /// Cloud style (decision AI): Ranked by default, Centered as an option. Shared with widgets.
    public static var cloudStyle: CloudLayoutEngine.Style {
        get { (UserDefaults(suiteName: appGroup)?.string(forKey: "cloudStyle")).flatMap(CloudLayoutEngine.Style.init) ?? .ranked }
        set { UserDefaults(suiteName: appGroup)?.set(newValue.rawValue, forKey: "cloudStyle") }
    }
    /// Hidden words ("Hide this word", decision F), as match keys: lowercased, no spaces, no "#".
    public static var hiddenWords: Set<String> {
        get { Set(UserDefaults(suiteName: appGroup)?.stringArray(forKey: "hiddenWords") ?? []) }
        set { UserDefaults(suiteName: appGroup)?.set(newValue.sorted(), forKey: "hiddenWords") }
    }

    /// Settings › Posts (decision AL): replies and quote posts, both off by default.
    public static var includeReplies: Bool {
        get { UserDefaults(suiteName: appGroup)?.bool(forKey: "includeReplies") ?? false }
        set { UserDefaults(suiteName: appGroup)?.set(newValue, forKey: "includeReplies") }
    }
    /// Red outline on images without alt text, chosen per source (decision AP). Off by default
    /// (user, 2026-12-17): the Bluesky test found 64–80% of images without alt text.
    public static func outlinesMissingAlt(_ source: SourceKind) -> Bool {
        UserDefaults(suiteName: appGroup)?.object(forKey: missingAltKey(source)) as? Bool ?? false
    }
    public static func setOutlinesMissingAlt(_ on: Bool, for source: SourceKind) {
        UserDefaults(suiteName: appGroup)?.set(on, forKey: missingAltKey(source))
    }
    public static func missingAltKey(_ source: SourceKind) -> String { "missingAltOutline." + source.rawValue }

    public static var includeQuotes: Bool {
        get { UserDefaults(suiteName: appGroup)?.bool(forKey: "includeQuotes") ?? false }
        set { UserDefaults(suiteName: appGroup)?.set(newValue, forKey: "includeQuotes") }
    }
    /// The word counter with the user's post settings.
    public static func counter() -> WordCounter {
        WordCounter(includeReplies: includeReplies, includeQuotes: includeQuotes)
    }

    public func casing() -> HashtagCasing { read(casingURL) ?? HashtagCasing() }

    /// Returns whether the file changed. Unchanged data is not rewritten (widget reloads
    /// rewriting the same file caused heavy disk writes in Beach and Sea).
    @discardableResult public func save(_ snapshot: TrendSnapshot) throws -> Bool { try write(snapshot, to: snapshotURL) }
    @discardableResult public func save(_ casing: HashtagCasing) throws -> Bool { try write(casing, to: casingURL) }

    private func read<T: Decodable>(_ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.decoder.decode(T.self, from: data)
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws -> Bool {
        let data = try Self.encoder.encode(value)
        if let old = try? Data(contentsOf: url), old == data { return false }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return true
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]   // stable bytes, so unchanged data compares equal
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()
}
