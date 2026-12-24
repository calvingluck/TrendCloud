import Observation
import SwiftUI
import TrendsKit

/// A feed to open from Sources: a server's local timeline, or an account's home feed.
struct FeedRef: Hashable {
    var host: String
    /// "calvin@gluck.cc" for a home feed.
    var account: String?

    var title: String { account == nil ? "Local timeline" : "Home" }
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

    @ObservationIgnored private var posts: [Status] = []
    @ObservationIgnored private var replies: [String: [Status]] = [:]
    @ObservationIgnored private let client: MastodonClient

    init(feed: FeedRef, order: FeedOrder) {
        self.feed = feed
        self.order = order
        // A local timeline is read with an account there too, if any: some servers need it.
        client = AccountStore.shared.client(host: feed.host, account: feed.account)
    }

    private func page(minID: String? = nil, maxID: String? = nil) async throws -> [Status] {
        feed.account == nil ? try await client.publicTimeline(local: true, minID: minID, maxID: maxID)
            : try await client.homeTimeline(minID: minID, maxID: maxID)
    }

    /// Newest first: the latest page. Oldest first (BP): from the last read post, or 24 hours back;
    /// the latest page when that's nearly everything (quiet servers, or all read).
    func start() async {
        await run {
            guard self.order == .oldestFirst else {
                self.posts = try await self.page()
                self.atEnd = self.posts.isEmpty
                return
            }
            let saved = FeedPosition.read(self.feed)
            let from = saved.map(FeedThreads.id(before:)) ?? FeedThreads.id(at: .now - 24 * 3600)
            let page = try await self.page(minID: from)
            if page.count < 20 {
                self.posts = try await self.page()
                self.atEnd = true
                self.rebuild()
                self.scrollTarget = self.entries.first { entry in
                    entry.id == saved || entry.replies.contains { $0.id == saved }
                }?.id
            } else {
                self.posts = page
                self.atEnd = false
            }
            self.hasEarlier = !self.posts.isEmpty
        }
    }

    /// The next page at the bottom: older posts, or newer ones when the order is oldest first.
    func more() async {
        guard !loading, !atEnd else { return }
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
        replies[shown.id] = thread.descendants.filter { !$0.isHidden(in: "thread") }
        rebuild()
    }

    /// A reply just written here: under its post at once.
    func add(sent reply: Status) {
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

    private func rebuild() { entries = FeedThreads.entries(posts.filter { !$0.isHidden(in: feed.context) }, loaded: replies, order: order) }

    private func run(_ load: () async throws -> Void) async {
        guard !loading else { return }
        loading = true
        defer { loading = false; loads += 1 }
        do {
            try await load()
            problem = nil
            rebuild()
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

/// The post at the top of each oldest-first feed, to continue there (BP). On this device for now;
/// iCloud comes later.
enum FeedPosition {
    private static func key(_ feed: FeedRef) -> String {
        feed.account.map { "feedPosition.home." + $0 } ?? "feedPosition.local." + feed.host
    }
    static func read(_ feed: FeedRef) -> String? { UserDefaults.standard.string(forKey: key(feed)) }
    static func save(_ id: String, feed: FeedRef) { UserDefaults.standard.set(id, forKey: key(feed)) }
    static func forget(_ feed: FeedRef) { UserDefaults.standard.removeObject(forKey: key(feed)) }
}

/// A local timeline or home feed, with replies directly below the posts they answer.
struct FeedView: View {
    let feed: FeedRef
    @AppStorage("feedOrder", store: UserDefaults(suiteName: TrendStore.appGroup)) private var order: FeedOrder = .newestFirst
    @State private var model: FeedModel?
    /// Posts whose replies are all shown, not only the first three.
    @State private var unfolded: Set<String> = []
    @State private var onScreen: Set<String> = []
    private static let shownReplies = 3
    private let states = PostStates.shared

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if let model { rows(model) } else { ProgressView().frame(maxWidth: .infinity) }
            }
            .listStyle(.plain)
            .refreshable { await model?.refresh() }
            .onChange(of: states.sent.count) {
                if let reply = states.sent.last, reply.server == feed.host { model?.add(sent: reply.status) }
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
                    Text(feed.title).font(.headline)
                    Text(feed.subtitle).font(.caption).foregroundStyle(.secondary)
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
        .task(id: order) {
            guard model?.order != order || model?.entries.isEmpty == true else { return }
            onScreen = []
            let fresh = FeedModel(feed: feed, order: order)
            model = fresh
            await fresh.start()
        }
        // The top post, once it stayed there for a second; leaving the page cancels this.
        .task(id: topPost) {
            guard order == .oldestFirst, let topPost,
                  (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            FeedPosition.save(topPost, feed: feed)
        }
    }

    private var topPost: String? { model?.entries.first { onScreen.contains($0.id) }?.id }

    @ViewBuilder private func rows(_ model: FeedModel) -> some View {
        if model.hasEarlier, order == .oldestFirst {
            Button("Load earlier posts") { Task { await model.earlier() } }.disabled(model.loading)
        }
        ForEach(model.entries.filter { !hides($0) }) { entry in
            PostRow(post: listed(entry.shown), context: feed.context,
                    boostedBy: entry.status.isBoost ? entry.status.account.name : nil)
                .id(entry.id)
                .listRowSeparator(entry.replies.isEmpty ? .automatic : .hidden, edges: .bottom)
                .task(id: entry.shown.replies) { await model.loadReplies(of: entry.status) }
                .onAppear { onScreen.insert(entry.id) }
                .onDisappear { onScreen.remove(entry.id) }
            let replies = entry.replies.filter { !states.hides(listed($0.status)) }
            let all = unfolded.contains(entry.id) || replies.count <= Self.shownReplies
            let shown = all ? replies : Array(replies.prefix(Self.shownReplies))
            ForEach(shown) { reply in
                ReplyRow(post: listed(reply.status), depth: reply.depth)
                    .listRowSeparator(all && reply.id == shown.last?.id ? .automatic : .hidden, edges: .bottom)
            }
            if !all {
                let more = replies.count - shown.count
                Button("Show \(more) more \(more == 1 ? "reply" : "replies")") { unfolded.insert(entry.id) }
                    .font(.subheadline)
                    .padding(.leading, 16)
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
                .onAppear { if !model.entries.isEmpty { Task { await model.more() } } }
        } else if model.entries.isEmpty {
            Text("No posts yet.").foregroundStyle(.secondary)
        } else if order == .oldestFirst {
            Text("You're up to date.").foregroundStyle(.secondary)
        }
    }

    /// Muted or blocked a moment ago: the author, or who boosted it.
    private func hides(_ entry: FeedThreads.Entry) -> Bool {
        states.hides(listed(entry.shown)) || states.hides(listed(entry.status))
    }

    private func listed(_ status: Status) -> ListedPost {
        ListedPost(status: status, server: feed.host, account: AccountStore.shared.reader(host: feed.host, account: feed.account)?.id)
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
