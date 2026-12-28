import Observation
import SwiftUI
import TrendsKit

enum ActivitySide: String { case sent, received }

/// Loads what others did (Received, Notifications) or what the account did (Sent), newest first.
@Observable final class ActivityModel {
    let ref: ActivityRef
    let side: ActivitySide
    private(set) var entries: [ActivityEntry] = []
    private(set) var posts: [Status] = []
    private(set) var problem: String?
    private(set) var loading = false
    private(set) var atEnd = false
    /// Finished loads, whatever they brought.
    private(set) var loads = 0
    /// Sent mentions and boosts: how far back the account's posts were looked through, when that waits for "Keep Looking" (CU).
    private(set) var lookedBackTo: Date?
    /// Follow requests answered here, by the notification's ID.
    private(set) var answers: [String: Bool] = [:]
    private(set) var answering: Set<String> = []
    /// Entries that were unread when they were loaded: gray until the page is left or refreshed (CZ).
    private(set) var unread: Set<String> = []
    @ObservationIgnored private var viewed: Set<String> = []

    @ObservationIgnored private var all: [ServerNotification] = []
    @ObservationIgnored private var next: String?
    @ObservationIgnored private let client: MastodonClient

    /// Servers have no list of sent mentions or boosts: this many posts are looked through at a time, in requests of at most 40.
    private static let step = [40, 10]
    /// With this many found in one step, scrolling goes on by itself.
    private static let enough = 10

    init(_ ref: ActivityRef, side: ActivitySide) {
        self.ref = ref
        self.side = side
        client = AccountStore.shared.client(host: ref.account.host, account: ref.account.id)
    }

    var isEmpty: Bool { entries.isEmpty && posts.isEmpty }

    func refresh() async { await run(fresh: true) }
    func more() async { if !atEnd { await run(fresh: false) } }

    private func run(fresh: Bool) async {
        guard !loading else { return }
        loading = true
        defer { loading = false; loads += 1 }
        do {
            if side == .received || ref.kind == .notifications {
                async let marks: Void = fresh ? Unread.shared.sync(ref.account, now: loads > 0) : ()
                let page = try await client.notifications(ref.kind.received, maxID: fresh ? nil : next)
                await marks
                all = fresh ? page.items : all + page.items
                next = page.next
                atEnd = page.next == nil
                if ref.kind == .notifications { Unread.shared.note(all, end: atEnd, ref.account) }
                let entries = ActivityEntry.entries(all)
                if fresh { unread = []; viewed = [] }
                for entry in entries where Unread.shared.isUnread(entry, ref.account) {
                    // More of an entry that was already looked at.
                    if viewed.contains(entry.id) { Unread.shared.see(entry.ids, ref.account) } else { unread.insert(entry.id) }
                }
                self.entries = entries
            } else if ref.kind == .favorites {
                let page = try await client.favorites(maxID: fresh ? nil : next)
                add(page.items, fresh: fresh)
                next = page.next
                atEnd = page.next == nil
            } else {
                try await look(fresh: fresh)
            }
            problem = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch ClientError.http(let code) where [401, 403].contains(code) {
            problem = "\(ref.account.host) didn't accept this login. Log out and add the account again in Sources."
        } catch ClientError.rateLimited {
            problem = "\(ref.account.host) asked Trend Cloud to slow down. Try again in a few minutes."
        } catch {
            problem = "Couldn't load this from \(ref.account.host)."
        }
    }

    /// It was on the screen for a moment.
    func view(_ entry: ActivityEntry) {
        viewed.insert(entry.id)
        Unread.shared.see(entries.first { $0.id == entry.id }?.ids ?? entry.ids, ref.account)
    }

    private func look(fresh: Bool) async throws {
        var place = fresh ? nil : next, found = 0, first = fresh
        for limit in Self.step {
            let page = try await client.posts(by: ref.account.userID, boosts: ref.kind == .boosts, maxID: place, limit: limit)
            let matches = page.filter { ref.kind == .boosts ? $0.isBoost : !$0.isBoost && $0.namesOthers }
            add(matches, fresh: first)
            first = false
            found += matches.count
            atEnd = page.isEmpty
            guard let last = page.last else { lookedBackTo = nil; return }
            place = last.id
            next = place
            lookedBackTo = nil
            if limit == Self.step.last, found < Self.enough { lookedBackTo = last.createdAt }
        }
    }

    private func add(_ page: [Status], fresh: Bool) {
        if fresh { posts = [] }
        let known = Set(posts.map(\.id))
        posts += page.filter { !known.contains($0.id) }
    }

    /// Returns what went wrong, or nil.
    func answer(_ entry: ActivityEntry, accept: Bool) async -> String? {
        guard let who = entry.people.first, answering.insert(entry.id).inserted else { return nil }
        defer { answering.remove(entry.id) }
        do {
            try await client.answerFollowRequest(from: who.id, accept: accept)
            answers[entry.id] = accept
            AccessibilityNotification.Announcement(accept ? "Accepted" : "Declined").post()
        } catch ClientError.http(404) {
            return "This request isn't open any more."
        } catch {
            return "Couldn't answer \(who.name)'s request. Try again in a few minutes."
        }
        return nil
    }
}

/// Notifications, or an account's mentions, boosts or favorites with "Sent | Received" above them.
struct ActivityView: View {
    let ref: ActivityRef
    @AppStorage private var side: ActivitySide
    @State private var model: ActivityModel?
    @Environment(PostActions.self) private var actions
    // The same as in the account's timeline.
    @AppStorage(TrendStore.feedKey("warnings", home: true), store: UserDefaults(suiteName: TrendStore.appGroup)) private var warnings = false
    @AppStorage(TrendStore.feedKey("sensitive", home: true), store: UserDefaults(suiteName: TrendStore.appGroup)) private var sensitive = false
    @AppStorage(TrendStore.feedKey("muted", home: true), store: UserDefaults(suiteName: TrendStore.appGroup)) private var muted = false
    private let states = PostStates.shared

    init(ref: ActivityRef) {
        self.ref = ref
        // Each of the three pages keeps its own choice on this device (CS).
        _side = AppStorage(wrappedValue: .received, "activitySide." + ref.kind.rawValue)
    }

    var body: some View {
        VStack(spacing: 0) {
            if ref.kind != .notifications {
                Picker("Show", selection: $side) {
                    Text("Sent").tag(ActivitySide.sent)
                    Text("Received").tag(ActivitySide.received)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal)
                .padding(.vertical, 8)
                Divider()
            }
            List {
                if let model { rows(model) } else { ProgressView().frame(maxWidth: .infinity) }
            }
            .listStyle(.plain)
            .refreshable { await model?.refresh() }
        }
        .environment(\.reveals, .init(warnings: warnings, sensitive: sensitive, muted: muted))
        .navigationTitle(ref.kind.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(ref.kind.title).font(.app(.headline))
                    Text(ref.account.handle).font(.app(.caption)).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
        }
        #else
        .navigationSubtitle(ref.account.handle)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model?.refresh() } }.disabled(model?.loading ?? true)
            }
            ToolbarItem(placement: .primaryAction) { NewPostButton() }
        }
        .textSizeButtons()
        .onAppear { actions.home = ref.account }
        .onDisappear { actions.home = nil }
        .task(id: side) {
            guard model?.side != side || model?.isEmpty == true else { return }
            let fresh = ActivityModel(ref, side: side)
            model = fresh
            await fresh.refresh()
        }
    }

    @ViewBuilder private func rows(_ model: ActivityModel) -> some View {
        ForEach(model.entries.filter { !hides($0) }) { entry in
            let unread = model.unread.contains(entry.id)
            ActivityRow(entry: entry, account: ref.account, model: model)
                .postDivider()
                .listRowBackground(unread ? Color.gray.opacity(0.22) : nil)
                // Again after a refresh, when the row stays on the screen.
                .task(id: "\(entry.ids[0]) \(unread)") {
                    guard unread, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                    model.view(entry)
                }
        }
        ForEach(model.posts.filter { !hides($0) }, id: \.id) { PostRow(post: listed($0.shown), context: "notifications").postDivider() }
        if let problem = model.problem {
            Text(problem).foregroundStyle(.secondary)
            Button("Try Again") { Task { if model.isEmpty { await model.refresh() } else { await model.more() } } }.disabled(model.loading)
        } else if model.atEnd {
            if model.isEmpty { Text(nothing).foregroundStyle(.secondary) }
        } else if let date = model.lookedBackTo, !model.loading {
            VStack(alignment: .leading, spacing: 8) {
                Text("Looked through your posts back to \(date.formatted(date: .long, time: .omitted)).").foregroundStyle(.secondary)
                Button("Keep Looking") { Task { await model.more() } }.buttonStyle(.bordered)
            }
            .padding(.vertical, 6)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                // A new row after each load, as in feeds.
                .id("more \(model.loads)")
                .onAppear { if model.loads > 0 { Task { await model.more() } } }
        }
    }

    private var nothing: String {
        switch (ref.kind, side) {
        case (.notifications, _): "No notifications yet."
        case (.mentions, .sent): "None of your posts mention anyone."
        case (.mentions, .received): "Nobody has mentioned you yet."
        case (.boosts, .sent): "You haven't boosted any posts."
        case (.boosts, .received): "Nobody has boosted your posts yet."
        case (.favorites, .sent): "You haven't favorited any posts."
        case (.favorites, .received): "Nobody has favorited your posts yet."
        }
    }

    private func listed(_ status: Status) -> ListedPost { states.current(ListedPost(status: status, server: ref.account.host, account: ref.account.id)) }
    private func hides(_ status: Status) -> Bool { status.isHidden(in: "notifications") && !muted || states.hides(listed(status.shown)) }
    private func hides(_ entry: ActivityEntry) -> Bool { entry.status.map(hides) ?? false }
}

/// One entry: who did what, then the post, the person or a link to the server's website.
private struct ActivityRow: View {
    let entry: ActivityEntry
    let account: SavedAccount
    let model: ActivityModel
    @Environment(\.openPerson) private var openPerson
    @Environment(\.openPeople) private var openPeople
    @Environment(PostActions.self) private var actions

    private var reader: Person { Person(server: account.host, handle: account.handle, account: account.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    // The gray background, for VoiceOver.
                    if model.unread.contains(entry.id) { Color.clear.frame(height: 1).accessibilityElement().accessibilityLabel("Unread") }
                    Text(entry.line(reader: account.userID)).font(.app(.subheadline).weight(.semibold))
                        .environment(\.openURL, OpenURLAction(handler: open))
                    Text(entry.date.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))
                        .font(.app(.caption)).foregroundStyle(.secondary)
                }
            } icon: { Image(systemName: symbol).foregroundStyle(.secondary) }
            .rowLabel()
            if let status = entry.status {
                PostRow(post: PostStates.shared.current(ListedPost(status: status, server: account.host, account: account.id)), context: "notifications")
            } else if let link = entry.page(on: account.host) {
                Link("Open on \(account.host)", destination: link).buttonStyle(.borderless).font(.app(.subheadline))
            } else if entry.people.count == 1, let who = entry.people.first {
                PersonRow(account: who, reader: reader)
                if entry.kind == .followRequest { answer }
            } else if !entry.people.isEmpty {
                Button("Show all \(entry.people.count)") { showAll() }.buttonStyle(.bordered).font(.app(.subheadline))
            }
        }
    }

    @ViewBuilder private var answer: some View {
        if let accepted = model.answers[entry.id] {
            Label(accepted ? "Accepted" : "Declined", systemImage: accepted ? "checkmark" : "xmark").font(.app(.subheadline)).foregroundStyle(.secondary)
        } else {
            HStack {
                Button("Accept") { reply(true) }.buttonStyle(.borderedProminent)
                Button("Decline") { reply(false) }.buttonStyle(.bordered)
            }
            .disabled(model.answering.contains(entry.id))
        }
    }

    private func reply(_ accept: Bool) {
        Task { if let problem = await model.answer(entry, accept: accept) { actions.problem = problem } }
    }

    private func open(_ link: URL) -> OpenURLAction.Result {
        if link == ActivityEntry.othersLink { showAll(); return .handled }
        guard let address = Status.mention(in: link) else { return .systemAction }
        let known = (entry.people + [entry.notification.target].compactMap { $0 }).first { $0.url == address }
        if let who = known?.person(seenBy: reader) ?? Person(link: address, server: account.host, account: account.id) { openPerson.open(who) }
        return .handled
    }

    private func showAll() {
        switch entry.kind {
        case .boost: if let id = entry.status?.id { openPeople.open(PeopleRef(title: "Boosted by", person: reader, list: .boosted(post: id))) }
        case .favorite: if let id = entry.status?.id { openPeople.open(PeopleRef(title: "Favorited by", person: reader, list: .favorited(post: id))) }
        default: openPeople.open(PeopleRef(title: "New followers", person: reader, known: entry.people))
        }
    }

    private var symbol: String {
        switch entry.kind {
        case .mention: "at"
        case .boost: "arrow.2.squarepath"
        case .favorite: "star"
        case .follow, .followRequest, .signUp: "person.badge.plus"
        case .poll: "chart.bar"
        case .edit, .quotedEdit: "pencil"
        case .post: "bell"
        case .quote: "quote.opening"
        case .warning, .lostFollows: "exclamationmark.triangle"
        case .report: "flag"
        case .other: "bell.badge"
        }
    }
}
