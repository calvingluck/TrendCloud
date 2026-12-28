import Observation
import SwiftUI
import TrendsKit

/// A feed to open from Sources: a server's local timeline, or an account's home feed.
struct FeedRef: Hashable {
    var host: String
    /// "calvin@gluck.cc" for a home feed.
    var account: String?

    var title: String { account == nil ? "Local timeline" : "Timeline" }
    var subtitle: String { account.map { "@" + $0 } ?? host }
    /// Mastodon's name for where a filter applies.
    var context: String { account == nil ? "public" : "home" }
}

/// Loads a feed page by page, with the replies of the posts on screen (BI).
@Observable final class FeedModel {
    let feed: FeedRef
    let order: FeedOrder
    private var host: String { feed.host }
    private(set) var entries: [FeedThreads.Entry] = []
    private(set) var problem: String?
    private(set) var loading = false
    /// The end of the list reached the end of the feed (oldest first: the newest post).
    private(set) var atEnd = false
    /// Earlier posts can be loaded above (oldest first).
    private(set) var hasEarlier = false
    /// Finished loads, whatever they brought.
    private(set) var loads = 0
    /// Where the list should scroll to after loading.
    var scrollTarget: String?

    /// What Settings leaves out.
    var filter: FeedFilter { didSet { if filter != oldValue { rebuild() } } }
    /// Home feeds: the followed hashtags that brought a post by someone the reader doesn't follow, by post ID.
    private(set) var followedTags: [String: [String]] = [:]
    /// Something is loaded, even if Settings leaves all of it out.
    var hasPosts: Bool { !posts.isEmpty }

    @ObservationIgnored private var tags: FollowedTags?
    /// Whether the reader follows an author, by ID.
    @ObservationIgnored private var following: [String: Bool] = [:]
    @ObservationIgnored private var posts: [Status] = []
    @ObservationIgnored private var replies: [String: [Status]] = [:]
    @ObservationIgnored private let client: MastodonClient

    init(feed: FeedRef, order: FeedOrder, filter: FeedFilter) {
        self.feed = feed
        self.order = order
        self.filter = filter
        // A local timeline is read with an account there too, if any: some servers need it.
        client = AccountStore.shared.client(host: feed.host, account: feed.account)
    }

    /// Friendica's posts are large (up to 130 KB each).
    private var pageSize: Int { TrendStore.serverPlatforms[host] == .friendica ? 20 : 40 }

    private func page(minID: String? = nil, maxID: String? = nil) async throws -> [Status] {
        feed.account == nil ? try await client.publicTimeline(local: true, limit: pageSize, minID: minID, maxID: maxID)
            : try await client.homeTimeline(minID: minID, maxID: maxID)
    }

    /// Newest first: the latest page. Oldest first (BP): from the last read post, or 24 hours back;
    /// the latest page when that's nearly everything (quiet servers, or all read).
    func start() async {
        await run {
            guard self.order == .oldestFirst else {
                self.tags = nil   // they may have changed since
                self.posts = try await self.page()
                self.atEnd = self.posts.isEmpty
                return
            }
            let saved = FeedPositions.shared.read(self.feed)?.id
            let from = saved.map(FeedThreads.id(before:)) ?? FeedThreads.id(at: .now - 24 * 3600)
            let page = try await self.page(minID: from)
            if page.count < self.pageSize / 2 {   // the latest page has them all
                self.posts = try await self.page()
                self.atEnd = true
                self.rebuild()
                self.scrollTarget = saved.flatMap { saved in
                    self.entries.first { $0.replies.contains { $0.id == saved } }?.id
                        ?? ReadPosition.place(of: saved, in: self.entries.map(\.id)) ?? self.entries.last?.id
                }
            } else {
                self.posts = page
                self.atEnd = false
            }
            self.hasEarlier = !self.posts.isEmpty
        }
    }

    /// The next page at the bottom: older posts, or newer ones when the order is oldest first.
    /// `again`: also at the end, which stays the end meanwhile.
    func more(again: Bool = false) async {
        guard !loading, again || !atEnd else { return }
        await run {
            let page = self.order == .newestFirst
                ? try await self.page(maxID: self.oldestID)
                : try await self.page(minID: self.newestID)
            self.atEnd = page.isEmpty
            self.posts += page
        }
    }

    /// Looks for new posts: a fresh first page, or more at the bottom when the order is oldest first.
    func refresh() async {
        if order == .newestFirst || posts.isEmpty { await start() } else { atEnd = false; await more() }
    }

    func earlier() async {
        let top = entries.first?.id
        await run {
            let page = try await self.page(maxID: self.oldestID)
            self.hasEarlier = !page.isEmpty
            self.posts += page
            self.scrollTarget = top
        }
    }

    func jumpToNewest() async {
        await run {
            self.posts = try await self.page()
            self.atEnd = true
            self.hasEarlier = true
            self.rebuild()
            self.scrollTarget = self.entries.last?.id
        }
    }

    /// Fetches a post's replies once; a failed or cancelled try runs again when it comes back on screen.
    func loadReplies(of post: Status) async {
        let shown = post.shown
        guard shown.replies > 0, replies[shown.id] == nil,
              let thread = try? await client.context(shown.id) else { return }
        replies[shown.id] = thread.descendants
        rebuild()
    }

    /// A new post just written here: in its account's home feed and its server's local timeline at once.
    /// Oldest first only at the end, or the posts in between would be skipped.
    func add(sent post: ListedPost) {
        let reply = post.status
        if reply.inReplyToID == nil {
            guard feed.account == nil ? reply.visibility == PostVisibility.everyone.rawValue : feed.account == post.account,
                  order == .newestFirst || atEnd, !posts.contains(where: { $0.id == reply.id }) else { return }
            posts.append(reply)
            return rebuild()
        }
        // A reply: under its post.
        guard let parent = reply.inReplyToID,
              let entry = entries.first(where: { $0.shown.id == parent || $0.replies.contains { $0.id == parent } }) else { return }
        // Replies not loaded yet come with the new one.
        if replies[entry.shown.id] == nil, entry.shown.replies > 0 { return }
        replies[entry.shown.id, default: []].append(reply)
        rebuild()
    }

    private var oldestID: String? { posts.min { Self.older($0, $1) }?.id }
    private var newestID: String? { posts.max { Self.older($0, $1) }?.id }
    private static func older(_ a: Status, _ b: Status) -> Bool {
        if let x = UInt64(a.id), let y = UInt64(b.id) { return x < y }
        return a.createdAt < b.createdAt
    }

    private func rebuild() {
        // Posts the reader's own filters leave out, unless they're to be shown.
        let all = filter.reveals.muted
        entries = FeedThreads.entries(posts.filter { all || !$0.isHidden(in: feed.context) },
                                      loaded: all ? replies : replies.mapValues { $0.filter { !$0.isHidden(in: "thread") } }, order: order)
            .filter { filter.keeps($0.status) }
    }

    /// Works out which posts are only here because of a followed hashtag: one request for the hashtags, one
    /// per page for how the reader stands to those authors. Without an answer, nothing is claimed.
    private func explain() async {
        guard let me = feed.account.flatMap({ AccountStore.shared.reader(host: host, account: $0) }) else { return }
        if tags == nil { tags = try? await client.followedTags() }
        guard let tags, !tags.isEmpty else { return }
        let ask = tags.authorsToCheck(posts, reader: me.userID, known: Set(following.keys))
        for start in stride(from: 0, to: ask.count, by: 40) {
            for r in (try? await client.relationships(with: Array(ask[start..<min(start + 40, ask.count)]))) ?? [] { following[r.id] = r.following }
        }
        var found: [String: [String]] = [:]
        for post in posts where post.account.id != me.userID && following[post.account.id] == false {
            let names = tags.names(in: post)
            if !names.isEmpty { found[post.id] = names }
        }
        if found != followedTags { followedTags = found }
        #if DEBUG
        // Debug builds: `-printFollowedTags YES` with `-openHome`.
        if UserDefaults.standard.string(forKey: "printFollowedTags") == "YES" {
            print("FOLLOWED tags matching:", posts.count, "posts,", ask.count, "authors asked")
            for post in posts { if let names = found[post.id] { print("FOLLOWED", post.url ?? post.id, names) } }
        }
        #endif
    }

    private func run(_ load: () async throws -> Void) async {
        guard !loading else { return }
        loading = true
        defer { loading = false; loads += 1 }
        do {
            try await load()
            problem = nil
            rebuild()
            Task { await explain() }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch ClientError.http(let code) where [401, 403, 422].contains(code) {
            problem = feed.account == nil ? "\(host) only shows its local timeline to people who are logged in."
                : "\(host) didn't accept this login any more. Add the account again in Sources."
        } catch ClientError.rateLimited {
            problem = "\(host) asked Trend Cloud to slow down. Try again in a few minutes."
        } catch {
            problem = "Couldn't load posts from \(host)."
        }
    }
}

/// A local timeline or home feed, with replies directly below the posts they answer.
struct FeedView: View {
    let feed: FeedRef
    @AppStorage("feedOrder", store: UserDefaults(suiteName: TrendStore.appGroup)) private var savedOrder: FeedOrder = .newestFirst
    /// Picked above the feed (Mac): only until it's closed.
    @State private var pickedOrder: FeedOrder?
    private var order: FeedOrder { pickedOrder ?? savedOrder }
    /// "Show all posts" above the feed (Mac): nothing covered or left out, until it's closed.
    #if DEBUG
    @State private var showsAll = UserDefaults.standard.string(forKey: "showsAll") == "YES"   // Debug builds: `-showsAll YES`
    #else
    @State private var showsAll = false
    #endif
    @State private var isShowing = false
    @AppStorage private var replies: Bool
    @AppStorage private var quotes: Bool
    @AppStorage private var boosts: Bool
    @AppStorage private var warnings: Bool
    @AppStorage private var sensitive: Bool
    @AppStorage private var muted: Bool
    private var filter: FeedFilter {
        showsAll ? .everything : FeedFilter(replies: replies, quotes: quotes, boosts: boosts,
                                            reveals: .init(warnings: warnings, sensitive: sensitive, muted: muted))
    }
    @Environment(PostActions.self) private var actions
    @State private var model: FeedModel?
    /// Posts whose replies are all shown, not only the first three.
    @State private var unfolded: Set<String> = []
    @State private var onScreen: Set<String> = []
    private static let shownReplies = 3
    private let states = PostStates.shared
    private let positions = FeedPositions.shared
    /// The post the feed opened at, once it stood still; saved only after moving on from it, so opening a
    /// feed never replaces a newer position from another device.
    @State private var openedAt: String?
    @State private var opened = Date.now
    @State private var scrolled = false
    /// Another device's position, offered while this one is being read.
    @State private var elsewhere: ReadPosition?
    @Environment(\.scenePhase) private var scenePhase
    /// Pulled far enough past the top or the end that letting go loads posts.
    @State private var pulled: Pull?

    /// The list pulled past its top or its end, far enough to load something when it's let go.
    private enum Pull {
        case up, down
        static let distance: CGFloat = 60

        init?(_ g: ScrollGeometry) {
            // Where the bottom edge rests at the end of the list; a short list rests at its top.
            let end = max(g.contentSize.height + g.contentInsets.bottom, g.bounds.height - g.contentInsets.top)
            if g.bounds.maxY - end >= Self.distance { self = .up }
            else if -g.contentInsets.top - g.bounds.minY >= Self.distance { self = .down }
            else { return nil }
        }
    }

    /// Only where the list says there's more: "Load earlier posts" at the top, "You're up to date." at the end.
    private func allowed(_ pull: Pull?) -> Pull? {
        guard let model, let pull, order == .oldestFirst, !model.loading, !model.entries.isEmpty else { return nil }
        return (pull == .up ? model.atEnd && model.problem == nil : model.hasEarlier) ? pull : nil
    }

    init(feed: FeedRef) {
        self.feed = feed
        let store = UserDefaults(suiteName: TrendStore.appGroup), home = feed.account != nil
        _replies = AppStorage(wrappedValue: true, TrendStore.feedKey("replies", home: home), store: store)
        _quotes = AppStorage(wrappedValue: true, TrendStore.feedKey("quotes", home: home), store: store)
        _boosts = AppStorage(wrappedValue: true, TrendStore.feedKey("boosts", home: home), store: store)
        _warnings = AppStorage(wrappedValue: false, TrendStore.feedKey("warnings", home: home), store: store)
        _sensitive = AppStorage(wrappedValue: false, TrendStore.feedKey("sensitive", home: home), store: store)
        _muted = AppStorage(wrappedValue: false, TrendStore.feedKey("muted", home: home), store: store)
    }

    var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            header
            Divider()
            feedList
        }
        .onAppear { isShowing = true }
        .onDisappear { isShowing = false }
        #else
        feedList
        #endif
    }

    #if os(macOS)
    private var header: some View {
        HStack(spacing: 16) {
            Picker("Order", selection: Binding(get: { order }, set: { pickedOrder = $0 })) {
                Text("Newest first").tag(FeedOrder.newestFirst)
                Text("Oldest first").tag(FeedOrder.oldestFirst)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            Toggle("Show all posts", isOn: $showsAll)
                .toggleStyle(.checkbox)
                .help("Shows everything in this feed, with nothing covered: subjects / warnings, sensitive images, muted words, and what Settings leaves out. Until the feed is closed.")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    /// Asked to go on at the top or the end.
    private func beyond(top: Bool, pulled: Bool) {
        guard let model, !model.loading else { return }
        if order == .newestFirst {
            // A pull at the top is the system's own refresh; older posts load by themselves at the end.
            if top, !pulled { Task { await model.refresh() } }
        } else if top {
            if model.hasEarlier { Task { await model.earlier() } }
        } else if model.atEnd, model.problem == nil { Task { await model.more(again: true) } }
    }
    #endif

    private var feedList: some View {
        ScrollViewReader { proxy in
            List {
                if let model { rows(model) } else { ProgressView().frame(maxWidth: .infinity) }
            }
            .listStyle(.plain)
            .environment(\.reveals, filter.reveals)
            #if os(macOS)
            .background(FeedKeys(active: isShowing, moved: { scrolled = true }, beyond: beyond))
            .modifier(PullToRefresh(on: order == .newestFirst) { await model?.refresh() })
            #else
            // Earlier posts load when the finger lifts (below): rows added above it during the pull left the
            // system's spinner running out of sight.
            .refreshable { if order == .newestFirst || model?.hasEarlier != true { await model?.refresh() } }
            // A finger or trackpad; the list's own scrolling doesn't count.
            .onScrollPhaseChange { old, phase, context in
                if phase == .tracking || phase == .interacting { scrolled = true }
                guard old == .interacting, phase != .interacting, let pull = allowed(Pull(context.geometry)) else { return }
                Task { if pull == .up { await model?.refresh() } else { await model?.earlier() } }
            }
            #endif
            .onScrollGeometryChange(for: Pull?.self) { Pull($0) } action: { _, new in pulled = allowed(new) }
            .sensoryFeedback(.impact, trigger: pulled) { _, new in new != nil }
            .onChange(of: states.sent.count) { old, new in
                // A thread can add several at once.
                for post in states.sent.suffix(max(0, new - old)) where post.server == feed.host { model?.add(sent: post) }
            }
            .onChange(of: model?.scrollTarget) { _, target in
                guard let target else { return }
                model?.scrollTarget = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(100))   // after the new rows are in the list
                    proxy.scrollTo(target, anchor: .top)
                }
            }
            #if DEBUG
            // Debug builds: `-scrollFeed YES` keeps scrolling to the end and prints the number of posts.
            .task {
                guard UserDefaults.standard.string(forKey: "scrollFeed") == "YES" else { return }
                for _ in 0..<8 {
                    try? await Task.sleep(for: .seconds(4))
                    print("feed posts:", model?.entries.count ?? 0)
                    withAnimation { if let last = model?.entries.last?.id { proxy.scrollTo(last, anchor: .top) } }
                }
            }
            #endif
        }
        .navigationTitle(feed.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(feed.title).font(.app(.headline))
                    Text(feed.subtitle).font(.app(.caption)).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
        }
        #else
        .navigationSubtitle(feed.subtitle)
        #endif
        .toolbar {
            if order == .oldestFirst {
                ToolbarItem {
                    Button("Jump to newest", systemImage: "arrow.down.to.line") { Task { await model?.jumpToNewest() } }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model?.refresh() } }
                    .disabled(model?.loading ?? true)
            }
        }
        .toolbar { ToolbarItem(placement: .primaryAction) { NewPostButton() } }
        .textSizeButtons()
        .onAppear { actions.home = feed.account.flatMap { AccountStore.shared.reader(host: feed.host, account: $0) } }
        .onDisappear { actions.home = nil }
        .onChange(of: filter) { model?.filter = filter }
        .task(id: order) {
            guard model?.order != order || model?.entries.isEmpty == true else { return }
            await open()
        }
        // The last read post, once it stayed there for a second; leaving the page cancels this.
        .task(id: lastRead) {
            guard order == .oldestFirst, let lastRead,
                  (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            if openedAt == nil {
                openedAt = lastRead
                // Opened at the end of the feed: that's read now.
                guard scrolled || lastRead == newest || positions.read(feed) == nil else { return }
            } else if lastRead != openedAt { scrolled = true } else if !scrolled { return }
            // Not before the question is answered: the other device's position would be lost.
            if elsewhere == nil { positions.save(lastRead, feed: feed) }
        }
        .onChange(of: positions.arrived[FeedPositions.key(feed)]) { _, new in
            guard let new, order == .oldestFirst else { return }
            switch ReadPosition.arrival(new, known: positions.here(feed), reading: lastRead, scrolled: scrolled,
                                        openFor: Date.now.timeIntervalSince(opened)) {
            case .ignore: break
            case .jump: Task { await go(to: new) }
            case .ask: withAnimation { elsewhere = new }
            }
        }
        .safeAreaInset(edge: .bottom) { if let elsewhere, order == .oldestFirst { question(elsewhere) } }
        .onDisappear { positions.send() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { opened = .now } else { positions.send() }
        }
        #if DEBUG
        // Debug builds: `-elsewhere 350@5` pretends another device stopped at post 350, 5 s after opening.
        .task {
            guard let p = UserDefaults.standard.string(forKey: "elsewhere")?.split(separator: "@"), p.count == 2,
                  (try? await Task.sleep(for: .seconds(Double(p[1]) ?? 0))) != nil else { return }
            positions.pretend(String(p[0]), feed: feed)
        }
        #endif
    }

    private func open() async {
        onScreen = []
        openedAt = nil
        opened = .now
        scrolled = false
        let fresh = FeedModel(feed: feed, order: order, filter: filter)
        model = fresh
        await fresh.start()
    }

    private func go(to position: ReadPosition) async {
        elsewhere = nil
        positions.adopt(position, feed: feed)
        await open()
        AccessibilityNotification.Announcement("Continuing where you stopped on another device").post()
    }

    private func question(_ position: ReadPosition) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("You stopped at another post on another device.").font(.app(.subheadline))
            HStack {
                Button("Continue There") { Task { await go(to: position) } }.buttonStyle(.borderedProminent)
                Button("Stay Here") {
                    withAnimation { elsewhere = nil }
                    scrolled = true
                    if let lastRead { positions.save(lastRead, feed: feed) }
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
        .accessibilityElement(children: .contain)
    }

    /// The newest post, when it's on screen and nothing newer is known.
    private var newest: String? {
        guard let model, model.atEnd, let last = model.entries.last(where: { !hides($0) }), onScreen.contains(last.id) else { return nil }
        return last.id
    }
    /// The post at the top of the screen; at the end of the feed the last one, which never gets to the top.
    private var lastRead: String? {
        guard let model, !model.loading else { return nil }
        return newest ?? model.entries.first { onScreen.contains($0.id) }?.id
    }

    @ViewBuilder private func rows(_ model: FeedModel) -> some View {
        if model.hasEarlier, order == .oldestFirst {
            HStack {
                Button("Load earlier posts") { Task { await model.earlier() } }.disabled(model.loading)
                #if os(macOS)
                if model.loading { ProgressView().controlSize(.small) }
                #endif
            }
        }
        ForEach(model.entries.filter { !hides($0) }) { entry in
            PostRow(post: listed(entry.shown), context: feed.context,
                    boostedBy: entry.status.isBoost ? entry.status.account : nil, followedTags: model.followedTags[entry.id] ?? [])
                .id(entry.id)
                .postDivider(entry.replies.isEmpty)
                .task(id: entry.shown.replies) { await model.loadReplies(of: entry.status) }
                .onAppear { onScreen.insert(entry.id) }
                .onDisappear { onScreen.remove(entry.id) }
            let replies = entry.replies.filter { !states.hides(listed($0.status)) }
            let all = unfolded.contains(entry.id) || replies.count <= Self.shownReplies
            let shown = all ? replies : Array(replies.prefix(Self.shownReplies))
            ForEach(shown) { reply in
                ReplyRow(post: listed(reply.status), depth: reply.depth)
                    .postDivider(all && reply.id == shown.last?.id)
            }
            if !all {
                let more = replies.count - shown.count
                Button("Show \(more) more \(more == 1 ? "reply" : "replies")") { unfolded.insert(entry.id) }
                    .font(.app(.subheadline))
                    .padding(.leading, 16)
                    .postDivider()
            }
        }
        if let problem = model.problem {
            Text(problem).foregroundStyle(.secondary)
            Button("Try Again") { Task { if model.entries.isEmpty { await model.refresh() } else { await model.more() } } }
        } else if !model.atEnd {
            ProgressView()
                .frame(maxWidth: .infinity)
                // A new row after each load asks for the next page if it's still on screen. The load isn't
                // tied to the row: a row that changed while loading used to cancel its own request.
                .id("more \(model.loads)")
                .onAppear { if model.hasPosts { Task { await model.more() } } }
        } else if model.entries.isEmpty {
            Text("No posts yet.").foregroundStyle(.secondary)
        } else if order == .oldestFirst {
            VStack(spacing: 2) {
                Text("You're up to date.")
                #if os(macOS)
                Text("Swipe up or press ↓ to check for new posts").font(.app(.caption)).accessibilityHidden(true)
                    .opacity(model.loading ? 0 : 1)
                    .overlay { if model.loading { ProgressView().controlSize(.small) } }   // the same height, or the list jumps
                #else
                Text(pulled == .up ? "Let go to check for new posts" : "Swipe up to check for new posts").font(.app(.caption)).accessibilityHidden(true)
                #endif
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .accessibilityAction(named: "Check for new posts") { Task { await model.refresh() } }
        }
    }

    /// Muted or blocked a moment ago: the author, or who boosted it.
    private func hides(_ entry: FeedThreads.Entry) -> Bool {
        states.hides(listed(entry.shown)) || states.hides(listed(entry.status))
    }

    private func listed(_ status: Status) -> ListedPost {
        PostStates.shared.current(ListedPost(status: status, server: feed.host, account: AccountStore.shared.reader(host: feed.host, account: feed.account)?.id))
    }
}

/// A reply, set in from the post it answers.
struct ReplyRow: View {
    let post: ListedPost
    let depth: Int

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Capsule().fill(.quaternary).frame(width: 3).accessibilityHidden(true)
            PostRow(post: post)
        }
        .padding(.leading, CGFloat(min(depth, 4)) * 12)
    }
}

#if os(macOS)
/// The system's pull to refresh, only where it does something.
private struct PullToRefresh: ViewModifier {
    let on: Bool
    let refresh: @Sendable () async -> Void
    func body(content: Content) -> some View {
        if on { content.refreshable(action: refresh) } else { content }
    }
}
#endif
