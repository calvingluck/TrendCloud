import Foundation

/// One refresh's result, saved by the app in the App Group for the widgets and the Watch
/// (widgets never fetch posts). Words are in rank order, most mentioned first.
public struct TrendSnapshot: Codable, Sendable, Equatable {
    public var date: Date
    /// The window the counts cover (24 by default; 6 or 168).
    public var windowHours: Int
    /// Servers that answered, and those that didn't (their last good result isn't merged yet).
    public var servers: [String]
    public var failed: [String]
    public var items: [Item]

    public struct Item: Codable, Sendable, Equatable, Identifiable {
        public var key: String          // lowercased identity
        public var kind: CloudItem.Kind
        /// The spelling to show, without "#" ("SilentSunday", "Chuck Schumer").
        public var name: String
        /// The capitals are a dictionary guess (decision AC), not what people wrote.
        public var guessed: Bool
        public var score: Double
        public var accounts: Int
        public var servers: Int
        public var direction: TrendDirection
        /// The last 24 h against the earlier days; nil without history.
        public var growth: Double?
        public var headlines: [String]

        public var id: String { kind.rawValue + ":" + key }
        /// As drawn: "#SilentSunday" or "Chuck Schumer".
        public var shown: String { kind == .hashtag ? "#" + name : name }

        public init(key: String, kind: CloudItem.Kind, name: String, guessed: Bool = false, score: Double,
                    accounts: Int, servers: Int, direction: TrendDirection = .steady, growth: Double? = nil,
                    headlines: [String] = []) {
            self.key = key; self.kind = kind; self.name = name; self.guessed = guessed; self.score = score
            self.accounts = accounts; self.servers = servers; self.direction = direction; self.growth = growth
            self.headlines = headlines
        }
    }

    public init(date: Date, windowHours: Int = 24, servers: [String], failed: [String] = [], items: [Item]) {
        self.date = date; self.windowHours = windowHours; self.servers = servers; self.failed = failed; self.items = items
    }

    /// The top `count` words with arrows compared within those words (decision AB), so a
    /// widget's few words still show which of them are rising.
    public func top(_ count: Int) -> [Item] {
        var top = Array(items.prefix(count))
        let directions = TrendMerger.directions(top.map(\.growth))
        for i in top.indices { top[i].direction = directions[i] }
        return top
    }
}
