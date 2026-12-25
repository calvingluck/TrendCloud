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
    var wordPostsURL: URL { directory.appendingPathComponent("wordposts.json") }

    public func snapshot() -> TrendSnapshot? { read(snapshotURL) }

    /// Widgets save their own refreshes apart from the app's (2026-12-18): they read no Lemmy and no
    /// posts, so writing over the app's snapshot dropped those from the app, which then saw fresh
    /// trends and didn't refresh for up to 30 minutes. Widgets show whichever of the two is newer.
    var widgetSnapshotURL: URL { directory.appendingPathComponent("widgetsnapshot.json") }
    public func newestSnapshot() -> TrendSnapshot? {
        let app: TrendSnapshot? = read(snapshotURL), widget: TrendSnapshot? = read(widgetSnapshotURL)
        guard let app, let widget else { return app ?? widget }
        return widget.date > app.date ? widget : app
    }
    @discardableResult public func saveWidgetSnapshot(_ snapshot: TrendSnapshot) throws -> Bool {
        try write(snapshot, to: widgetSnapshotURL)
    }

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
    /// How each hidden word was drawn when it was hidden ("#SilentSunday", "Chuck Schumer"), by key,
    /// so Settings › Hidden words shows it the same way. Older entries have none and show their key.
    public static var hiddenNames: [String: String] {
        get { UserDefaults(suiteName: appGroup)?.dictionary(forKey: "hiddenNames") as? [String: String] ?? [:] }
        set { UserDefaults(suiteName: appGroup)?.set(newValue, forKey: "hiddenNames") }
    }

    /// Settings › Include in home feeds, Include in local timelines: everything unless switched off.
    public static func feedFilter(home: Bool) -> FeedFilter {
        func on(_ what: String) -> Bool { UserDefaults(suiteName: appGroup)?.object(forKey: feedKey(what, home: home)) as? Bool ?? true }
        return FeedFilter(replies: on("replies"), quotes: on("quotes"), boosts: on("boosts"))
    }
    /// `what`: "replies", "quotes" or "boosts".
    public static func feedKey(_ what: String, home: Bool) -> String { (home ? "homeFeed." : "localFeed.") + what }

    /// Settings › Include in cloud (decision AL): replies and quote posts, both off by default.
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
    /// The word counter with the user's word and post settings.
    public static func counter() -> WordCounter {
        WordCounter(languages: languages ?? WordCounter.deviceLanguages(), listNonIndexable: listNonIndexable,
                    includeReplies: includeReplies, includeQuotes: includeQuotes)
    }

    // MARK: Settings (decision AS: one page)

    /// Every server in the list (the starting four plus any added), in order; switches turn them off.
    public static var servers: [String] {
        get { UserDefaults(suiteName: appGroup)?.stringArray(forKey: "servers") ?? TrendRefresher.startingServers }
        set { UserDefaults(suiteName: appGroup)?.set(newValue, forKey: "servers") }
    }
    public static var disabledServers: Set<String> {
        get { Set(UserDefaults(suiteName: appGroup)?.stringArray(forKey: "disabledServers") ?? []) }
        set { UserDefaults(suiteName: appGroup)?.set(newValue.sorted(), forKey: "disabledServers") }
    }
    /// What each server runs (from Add a server); missing = Mastodon.
    public static var serverPlatforms: [String: ServerPlatform] {
        get {
            let raw = UserDefaults(suiteName: appGroup)?.dictionary(forKey: "serverPlatforms") as? [String: String] ?? [:]
            return raw.compactMapValues(ServerPlatform.init)
        }
        set { UserDefaults(suiteName: appGroup)?.set(newValue.mapValues(\.rawValue), forKey: "serverPlatforms") }
    }
    /// Leave adult and opt-out tags out of unreviewed Misskey trends (decision AU); off by default.
    public static var blockUnreviewedTags: Bool {
        get { UserDefaults(suiteName: appGroup)?.bool(forKey: "blockUnreviewedTags") ?? false }
        set { UserDefaults(suiteName: appGroup)?.set(newValue, forKey: "blockUnreviewedTags") }
    }
    /// A refresher with the user's servers and settings (app and widgets).
    public static func refresher(lexicon: (any Lexicon)? = nil, readPosts: Bool = true) -> TrendRefresher {
        var r = TrendRefresher(servers: enabledServers, counter: counter(), lexicon: lexicon,
                               readPosts: readPosts)
        r.showGuesses = guessCapitals
        r.makeGuesses = readPosts   // widgets reuse the app's guesses (AJ)
        r.platforms = serverPlatforms
        r.nameEvidence = TrendStore.shared().nameEvidence()
        r.countHistory = TrendStore.shared().countHistory()
        r.blockedTags = blockUnreviewedTags ? MisskeyClient.blockList : MisskeyClient.alwaysLeftOut
        r.lemmyServer = readPosts && lemmyOn ? lemmyServer : nil   // app only (AV)
        #if os(macOS)
        r.samplePosts = readPosts   // words from posts: the Mac app only for now (BA)
        #endif
        return r
    }

    /// Lemmy as a source (AV): one switch and the server to read; off by default.
    public static var lemmyOn: Bool {
        get { UserDefaults(suiteName: appGroup)?.bool(forKey: "lemmyOn") ?? false }
        set { UserDefaults(suiteName: appGroup)?.set(newValue, forKey: "lemmyOn") }
    }
    public static var lemmyServer: String {
        get { UserDefaults(suiteName: appGroup)?.string(forKey: "lemmyServer") ?? LemmyClient.defaultServer }
        set { UserDefaults(suiteName: appGroup)?.set(newValue, forKey: "lemmyServer") }
    }

    /// The servers trends are read from.
    public static var enabledServers: [String] { servers.filter { !disabledServers.contains($0) } }
    /// Switched-off servers (BG): left out of counts, but asked for posts and who shared a headline
    /// when the servers that are on can't say (a big server like mas.to answers quickly).
    public static var fallbackServers: [String] { servers.filter { disabledServers.contains($0) } }
    /// Fewer posts than this on a hashtag's page asks the switched-off servers too (BG).
    public static let shortPostList = 10

    /// Settings › Feeds: the order of posts in the Local timeline and home feeds.
    public static var feedOrder: FeedOrder {
        get { (UserDefaults(suiteName: appGroup)?.string(forKey: "feedOrder")).flatMap(FeedOrder.init) ?? .newestFirst }
        set { UserDefaults(suiteName: appGroup)?.set(newValue.rawValue, forKey: "feedOrder") }
    }

    /// Word languages (language codes); nil = the device's language (default).
    public static var languages: Set<String>? {
        get { (UserDefaults(suiteName: appGroup)?.stringArray(forKey: "languages")).map(Set.init) }
        set { UserDefaults(suiteName: appGroup)?.set(newValue?.sorted(), forKey: "languages") }
    }

    /// List posts from accounts that opted out of search (`indexable: false`, decision Z); off by default.
    public static var listNonIndexable: Bool {
        get { UserDefaults(suiteName: appGroup)?.bool(forKey: "listNonIndexable") ?? false }
        set { UserDefaults(suiteName: appGroup)?.set(newValue, forKey: "listNonIndexable") }
    }

    /// Guess capitals for hashtags nobody capitalizes (decision AC); on by default.
    public static var guessCapitals: Bool {
        get { UserDefaults(suiteName: appGroup)?.object(forKey: "guessCapitals") as? Bool ?? true }
        set { UserDefaults(suiteName: appGroup)?.set(newValue, forKey: "guessCapitals") }
    }

    public func casing() -> HashtagCasing { read(casingURL) ?? HashtagCasing() }

    /// Names seen over the last 8 days (BD). The app saves them; widgets read them.
    var namesURL: URL { directory.appendingPathComponent("names.json") }
    public func nameEvidence() -> NameEvidence { read(namesURL) ?? NameEvidence() }
    @discardableResult public func save(_ names: NameEvidence) throws -> Bool { try write(names, to: namesURL) }

    /// Today's counts from recent refreshes, for the 6-hour window (AX). App and widgets both save them.
    var countsURL: URL { directory.appendingPathComponent("counts.json") }
    public func countHistory() -> CountHistory { read(countsURL) ?? CountHistory() }
    @discardableResult public func save(_ counts: CountHistory) throws -> Bool { try write(counts, to: countsURL) }

    /// Returns whether the file changed. Unchanged data is not rewritten (widget reloads
    /// rewriting the same file caused heavy disk writes in Beach and Sea).
    @discardableResult public func save(_ snapshot: TrendSnapshot) throws -> Bool { try write(snapshot, to: snapshotURL) }
    @discardableResult public func save(_ casing: HashtagCasing) throws -> Bool { try write(casing, to: casingURL) }

    /// The sampled posts behind words from posts (AZ), by match key, for their pages. App only.
    @discardableResult public func save(wordPosts: [String: [ListedPost]]) throws -> Bool {
        try write(wordPosts.mapValues { $0.map(SavedPost.init) }, to: wordPostsURL)
    }
    public func wordPosts(_ matchKey: String) -> [ListedPost] {
        let all: [String: [SavedPost]]? = read(wordPostsURL)
        return all?[matchKey]?.map(\.listed) ?? []
    }

    /// joinmastodon.org's server list, for Browse Servers (CF). App only.
    var directoryURL: URL { directory.appendingPathComponent("serverdirectory.json") }
    public func serverDirectory() -> ServerDirectory? { read(directoryURL) }
    @discardableResult public func save(_ servers: ServerDirectory) throws -> Bool { try write(servers, to: directoryURL) }

    /// The block lists of the reader's sources, for Browse Servers. App only.
    var blocksURL: URL { directory.appendingPathComponent("serverblocks.json") }
    public func serverBlocks() -> ServerBlocks { read(blocksURL) ?? ServerBlocks() }
    @discardableResult public func save(_ blocks: ServerBlocks) throws -> Bool { try write(blocks, to: blocksURL) }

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
