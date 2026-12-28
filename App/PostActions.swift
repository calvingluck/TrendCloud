import Observation
import SwiftUI
import TrendsKit

/// What the reader's accounts did to posts and people, shared by every page and window.
@Observable final class PostStates {
    static let shared = PostStates()

    struct State { var id: String?; var authorID: String?; var boosted: Bool?; var favorited: Bool?; var poll: Poll? }

    /// Someone muted or blocked in Trend Cloud. Servers leave them out of feeds read with that account;
    /// Trend Cloud also leaves them out of pages read without one.
    struct Hidden: Codable, Hashable, Identifiable {
        var account: String
        var author: String
        var authorID: String
        var blocked: Bool
        var id: String { account + "|" + author + "|\(blocked)" }
    }

    private(set) var posts: [String: State] = [:]
    private(set) var people: [String: Relationship] = [:]
    /// Replies written this launch, shown under their post at once.
    private(set) var sent: [ListedPost] = []
    func add(sent post: ListedPost) { sent.append(post) }
    /// Posts deleted this launch, by web address.
    private(set) var deleted: Set<String> = []
    func add(deleted post: ListedPost) {
        deleted.insert(post.id)
        sent.removeAll { $0.id == post.id }
    }
    /// Posts edited this launch, by server and ID, so every page shows the new text at once.
    private var edited: [String: Status] = [:]
    func add(edited status: Status, on host: String) { edited[host + "/" + status.id] = status }
    /// The post as it is after an edit, unless what was read is newer.
    func current(_ post: ListedPost) -> ListedPost {
        guard let new = edited[post.server + "/" + post.status.id], (post.status.editedAt ?? .distantPast) < (new.editedAt ?? .now) else { return post }
        var post = post
        post.status = new
        return post
    }
    func sent(on host: String) -> [Status] { sent.filter { $0.server == host }.map(\.status) }
    private(set) var hidden: [Hidden]
    @ObservationIgnored private var hiddenNow: Set<Hidden> = []
    private static let key = "hiddenPeople"

    private init() {
        hidden = AccountStore.isDemo ? [] : UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([Hidden].self, from: $0) } ?? []
    }

    private func key(_ post: ListedPost, _ account: SavedAccount) -> String { account.id + "|" + (post.status.url ?? post.id) }
    private func key(_ person: Person, _ account: SavedAccount) -> String { account.id + "|" + person.handle }

    func state(_ post: ListedPost, _ account: SavedAccount) -> State {
        var s = posts[key(post, account)] ?? State()
        // On its own server the page already has the IDs, and whether this account boosted it.
        if account.host == post.server { s.id = post.status.id; s.authorID = post.status.account.id }
        if account.id == post.account {
            s.boosted = s.boosted ?? post.status.boostedByMe
            s.favorited = s.favorited ?? post.status.favoritedByMe
        }
        return s
    }
    func set(_ state: State, _ post: ListedPost, _ account: SavedAccount) { posts[key(post, account)] = state }

    func relationship(_ person: Person, _ account: SavedAccount) -> Relationship? { people[key(person, account)] }
    func set(_ r: Relationship, _ person: Person, _ account: SavedAccount) {
        people[key(person, account)] = r
        for (blocked, on) in [(false, r.muting), (true, r.blocking)] {
            let entry = Hidden(account: account.id, author: person.handle, authorID: r.id, blocked: blocked)
            if on { if !hidden.contains(entry) { hidden.append(entry) }; hiddenNow.insert(entry) } else { remove(entry) }
        }
        save()
    }

    func remove(_ entry: Hidden) {
        hidden.removeAll { $0 == entry }
        hiddenNow.remove(entry)
        save()
    }
    func forget(account: String) {
        hidden.removeAll { $0.account == account }
        hiddenNow = hiddenNow.filter { $0.account != account }
        posts = posts.filter { !$0.key.hasPrefix(account + "|") }
        people = people.filter { !$0.key.hasPrefix(account + "|") }
        sent.removeAll { $0.account == account }
        save()
    }

    /// Whether a list leaves this post out. Read with an account, its server decides from the next
    /// load on, so only this session's changes count; read without one, any account's do.
    func hides(_ post: ListedPost) -> Bool {
        deleted.contains(post.id) || hidden.contains { entry in
            entry.author == post.author && (post.account == nil || (post.account == entry.account && hiddenNow.contains(entry)))
        }
    }

    private func save() {
        guard !AccountStore.isDemo else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(hidden), forKey: Self.key)
    }
}

/// Boost, favorite, follow, mute, block and report, with their questions and messages. One per window.
@Observable final class PostActions {
    enum Toggle { case boost, favorite }
    /// A change to confirm first.
    struct Question: Identifiable {
        let id = UUID()
        var action: AccountAction
        var person: Person
        var account: SavedAccount

        var title: String {
            switch action {
            case .unfollow: "Unfollow \(person.handle)?"
            case .mute: "Mute \(person.handle)?"
            default: "Block \(person.handle)?"
            }
        }
        var button: String { action == .unfollow ? "Unfollow" : action == .mute ? "Mute" : "Block" }
        var message: String {
            switch action {
            case .unfollow: "\(account.handle) won't see their posts in Home any more."
            case .mute: "\(account.handle) won't see their posts. They aren't told."
            default: "\(account.handle) and \(person.handle) won't see each other's posts, and neither will follow the other."
            }
        }
    }
    /// `post`: the one reported, or nil for the person alone.
    struct ReportRequest: Identifiable { let id = UUID(); var person: Person; var post: ListedPost?; var account: SavedAccount }
    /// Something to write. `post`: the one it answers, or nil for a new post, which starts with `start`.
    struct ComposeRequest: Identifiable { let id = UUID(); var post: ListedPost?; var account: SavedAccount; var start = ""; var editing: Editing? }
    /// One of the account's own posts being changed: as it is on the account's server, and as it was typed.
    struct Editing { var status: Status; var source: PostSource }
    /// A photo or video to send: a file, or one the edited post has already (`attached`, its ID).
    struct Media { var id: UUID; var file: UploadMedia?; var attached: String?; var alt: String }
    struct DeleteRequest: Identifiable { let id = UUID(); var post: ListedPost; var account: SavedAccount }
    struct Notice { let id = UUID(); var text: String; var undo: (() -> Void)? }

    var question: Question?
    var report: ReportRequest?
    var compose: ComposeRequest?
    var deleting: DeleteRequest?
    /// The account whose home feed is showing: new posts start from it (BW).
    var home: SavedAccount?
    var needsAccount = false
    var problem: String?
    private(set) var notice: Notice?

    private let states = PostStates.shared
    private let accounts = AccountStore.shared
    @ObservationIgnored private var busy: Set<String> = []

    private struct NotFound: Error { var what = "post" }

    // MARK: Boost and favorite

    /// Shown at once, put back if the server refuses.
    func toggle(_ kind: Toggle, _ post: ListedPost, as account: SavedAccount) {
        let before = states.state(post, account)
        let on = !((kind == .boost ? before.boosted : before.favorited) ?? false)
        let lock = "\(kind)|\(account.id)|\(post.id)"
        guard busy.insert(lock).inserted else { return }
        var shown = before
        if kind == .boost { shown.boosted = on } else { shown.favorited = on }
        states.set(shown, post, account)
        let word = kind == .boost ? (on ? "Boosted" : "Boost undone") : (on ? "Favorited" : "Favorite undone")
        Task {
            defer { busy.remove(lock) }
            do {
                let client = accounts.client(host: account.host, account: account.id)
                let place = try await locate(post, account, client)
                let action: PostAction = kind == .boost ? (on ? .boost : .undoBoost) : (on ? .favorite : .undoFavorite)
                let now = try await client.act(action, on: place.id)
                var after = states.state(post, account)
                if kind == .boost { after.boosted = now.boostedByMe ?? on } else { after.favorited = now.favoritedByMe ?? on }
                states.set(after, post, account)
                AccessibilityNotification.Announcement("\(word) as \(account.handle)").post()
            } catch {
                var back = states.state(post, account)
                if kind == .boost { back.boosted = before.boosted } else { back.favorited = before.favorited }
                states.set(back, post, account)
                fail(error, account)
            }
        }
    }

    /// Votes in a post's poll. An account on another server votes in that server's copy of it.
    func vote(_ choices: [Int], in post: ListedPost, as account: SavedAccount) async -> Bool {
        do {
            let client = accounts.client(host: account.host, account: account.id)
            let id = try await locate(post, account, client).id
            var poll = post.account == account.id ? post.status.poll : try await client.status(id).poll
            guard let place = poll?.id else { throw NotFound(what: "poll") }
            let before = poll?.voted == true
            if !before {
                do { poll = try await client.vote(choices, in: place) } catch ClientError.http(422) {
                    // It ended meanwhile, or the vote was cast elsewhere: show it as it is now.
                    poll = try await client.status(id).poll
                    problem = poll?.voted == true ? "\(account.handle) has already voted." : "\(account.host) didn't take this vote. The poll may have ended."
                }
            }
            var state = states.state(post, account)
            state.poll = poll
            states.set(state, post, account)
            if before { show("\(account.handle) had already voted.") } else if problem == nil { show("Voted as \(account.handle).") }
            return true
        } catch {
            fail(error, account)
            return false
        }
    }

    // MARK: People

    func follow(_ person: Person, as account: SavedAccount) {
        change(person, account) { client, id in
            // Following again would reset the choices made for someone already followed.
            let now = try await client.relationship(with: id)
            if now.following || now.requested { return now }
            return try await client.act(AccountAction.follow, on: id)
        } done: { r in
            self.show(r.requested && !r.following ? "Asked to follow \(person.handle)." : "Following \(person.handle) as \(account.handle).")
        }
    }

    func confirmed(_ q: Question) {
        change(q.person, q.account) { try await $0.act(q.action, on: $1) } done: { _ in
            switch q.action {
            case .unfollow: self.show("Unfollowed \(q.person.handle).")
            case .mute: self.show("Muted \(q.person.handle).") { self.undo(.unmute, q.person, as: q.account) }
            default: self.show("Blocked \(q.person.handle).") { self.undo(.unblock, q.person, as: q.account) }
            }
        }
    }

    func undo(_ action: AccountAction, _ person: Person, as account: SavedAccount) {
        notice = nil
        change(person, account) { try await $0.act(action, on: $1) } done: { _ in
            self.show(action == .unmute ? "\(person.handle) isn't muted any more." : "\(person.handle) isn't blocked any more.")
        }
    }

    /// From Settings › Muted and blocked, where there's no post at hand.
    func undo(_ entry: PostStates.Hidden) async {
        guard let account = accounts.accounts.first(where: { $0.id == entry.account }) else { return states.remove(entry) }
        do {
            _ = try await accounts.client(host: account.host, account: account.id).act(entry.blocked ? .unblock : .unmute, on: entry.authorID)
            states.remove(entry)
        } catch { fail(error, account) }
    }

    /// Loads how the acting account stands to someone, for Follow or Unfollow: one small request on their
    /// post's own page. `elsewhere` (profiles): also when that account is on another server, which is asked
    /// whether it knows them; if not, the account can't be following them.
    func loadRelationship(_ person: Person, elsewhere: Bool = false) async {
        guard let account = accounts.acting(for: person), person.handle != account.handle else { return }
        let client = accounts.client(host: account.host, account: account.id)
        var id = account.host == person.server ? person.id : states.relationship(person, account)?.id
        if id == nil, elsewhere { id = try? await client.profile(Person(server: account.host, handle: person.handle)).account.id }
        guard let id, let r = try? await client.relationship(with: id) else { return }
        states.set(r, person, account)
    }

    func send(_ r: ReportRequest, category: ReportCategory, comment: String, forward: Bool) async -> Bool {
        do {
            let client = accounts.client(host: r.account.host, account: r.account.id)
            let place: (id: String?, author: String)
            if let post = r.post { place = try await locate(post, r.account, client) } else { place = (nil, try await locate(r.person, r.account, client)) }
            try await client.report(account: place.author, post: place.id, category: category, comment: comment, forward: forward)
            show("Report sent to \(r.account.host)'s moderators.")
            return true
        } catch {
            fail(error, r.account)
            return false
        }
    }

    // MARK: Write and delete

    /// `tag`: the post ends with this hashtag, and writing starts before it.
    func newPost(tag: String? = nil) {
        guard let account = home ?? accounts.defaultAccount else { needsAccount = true; return }
        compose = .init(account: account, start: tag.map { "\n\n#" + $0 } ?? "")
    }

    @ObservationIgnored private var defaults: [String: PostDefaults] = [:]
    /// What the account's new posts start with (BX); nil when its server doesn't answer.
    func defaults(of account: SavedAccount) async -> PostDefaults? {
        if let known = defaults[account.id] { return known }
        let found = try? await accounts.client(host: account.host, account: account.id).postDefaults()
        defaults[account.id] = found
        return found
    }

    /// Opens one of the reader's own posts for changes, freshly read, as the page may be old.
    func edit(_ post: ListedPost, as account: SavedAccount) {
        show("Opening your post…")
        Task {
            do {
                let client = accounts.client(host: account.host, account: account.id)
                let id = try await locate(post, account, client).id
                let status = try await client.status(id)
                // Every change sets the poll's end again, and servers take no end that's closer than this.
                if let poll = status.poll, !Self.canKeep(poll, limits: await limits(of: account.host)) {
                    notice = nil
                    problem = poll.ended() ? "This poll has ended. \(account.host) doesn't take changes to a post after its poll has ended."
                        : "This poll ends in a few minutes. \(account.host) doesn't take changes to a post that close to the end of its poll."
                    return
                }
                let source = try await client.source(of: id)
                notice = nil
                compose = .init(post: nil, account: account, start: source.text, editing: .init(status: status, source: source))
            } catch {
                notice = nil
                fail(error, account)
            }
        }
    }

    static func canKeep(_ poll: Poll, limits: PostLimits) -> Bool {
        !poll.ended() && (poll.expiresAt.map { $0.timeIntervalSinceNow > Double(limits.pollSeconds.lowerBound) } ?? true)
    }

    /// Saves the changes to a post. `language`: nil keeps it.
    func save(_ editing: Editing, as account: SavedAccount, text: String, warning: String, sensitive: Bool, language: String?,
              media files: [Media], poll: PollForm? = nil, progress: @escaping @MainActor (String) -> Void) async -> Bool {
        do {
            let client = accounts.client(host: account.host, account: account.id, timeout: 60)
            let media = try await upload(files, as: account, client, progress)
            try Task.checkCancellation()
            progress(Self.savingText)
            // Read here, so the time left is right after a long upload.
            if poll != nil, poll?.seconds == nil, let old = editing.status.poll, !Self.canKeep(old, limits: await limits(of: account.host)) {
                problem = "The poll ends too soon to keep its end. Pick another end for it."
                return false
            }
            let status = try await client.edit(editing.status.id, to: PostEdit(
                text: text.trimmingCharacters(in: .whitespacesAndNewlines), warning: warning, sensitive: sensitive, language: language, mediaIDs: media,
                altTexts: files.compactMap { one in one.attached.map { .init(id: $0, description: one.alt) } }, poll: poll?.ready(old: editing.status.poll)))
            uploads = [:]
            states.add(edited: status, on: account.host)
            show("Changes saved.")
            return true
        } catch {
            if !Task.isCancelled { fail(error, account) }
            return false
        }
    }
    static let savingText = "Saving the changes…"

    func delete(_ r: DeleteRequest) {
        Task {
            do {
                let client = accounts.client(host: r.account.host, account: r.account.id)
                try await client.deletePost(try await locate(r.post, r.account, client).id)
                states.add(deleted: r.post)
                show("Post deleted.")
            } catch { fail(error, r.account) }
        }
    }

    @ObservationIgnored private var limits: [String: PostLimits] = [:]
    /// Photos and videos uploaded for a post that then failed, by photo, account and alt text.
    @ObservationIgnored private var uploads: [String: String] = [:]

    func limits(of host: String) async -> PostLimits {
        if let known = limits[host] { return known }
        guard let info = try? await accounts.client(host: host, account: nil).instance() else { return PostLimits() }
        limits[host] = PostLimits(info)
        return PostLimits(info)
    }

    func names(in post: ListedPost, from account: SavedAccount) -> String {
        ReplyText.mentions(answering: post.status, on: post.server, from: account.id)
    }

    enum Outcome {
        case sent, failed
        /// A thread that stopped partway: its last post so far, and what's left to send.
        case partly(last: ListedPost, rest: [String])
    }

    /// Sends a reply or a new post, or several `texts` as a thread, each answering the one before. Photos go
    /// and a poll go with the first; the others are quiet public (user). `after`: goes on with a thread that stopped there.
    func send(_ r: ComposeRequest, from account: SavedAccount, texts: [String], after: ListedPost? = nil, warning: String, visibility: PostVisibility, language: String,
               media files: [Media], poll: NewPoll? = nil, progress: @escaping @MainActor (String) -> Void) async -> Outcome {
        var last = after, done = 0
        do {
            let client = accounts.client(host: account.host, account: account.id, timeout: 60)
            var parent = after?.status.id
            if let post = r.post, parent == nil { parent = try await locate(post, account, client).id }
            let media = try await upload(files, as: account, client, progress)
            try Task.checkCancellation()
            for text in texts {
                let first = last == nil
                progress(texts.count > 1 ? "Sending post \(done + 1) of \(texts.count)…" : Self.sendingText(reply: r.post != nil))
                let new = NewPost(text: text.trimmingCharacters(in: .whitespacesAndNewlines), warning: warning.isEmpty ? nil : warning,
                                  visibility: first ? visibility : visibility.continued, replyTo: parent, mediaIDs: first ? media : [], language: language, poll: first ? poll : nil)
                // The same text sent again after a lost connection isn't posted twice; a changed one is new.
                var hash = Hasher()
                hash.combine(new.text); hash.combine(new.warning); hash.combine(new.visibility); hash.combine(new.mediaIDs); hash.combine(new.language)
                hash.combine(new.replyTo); hash.combine(new.poll)
                let status = try await client.publish(new, key: "\(r.id)-\(account.id)-\(hash.finalize())")
                uploads = [:]
                let post = ListedPost(status: status, server: account.host, account: account.id)
                states.add(sent: post)
                (last, parent, done) = (post, status.id, done + 1)
            }
            if after != nil { show("The rest of the thread is posted.") } else if texts.count > 1 {
                show("Posted a thread of \(texts.count) as \(account.handle).")
            } else if let post = r.post {
                show(account.host == post.server ? "Reply sent as \(account.handle)."
                     : "Reply sent as \(account.handle). It can take a while to show up on \(post.server).")
            } else { show("Posted as \(account.handle).") }
            return .sent
        } catch {
            if !Task.isCancelled { fail(error, account) }   // stopped by the person writing
            guard done > 0, let last else { return .failed }
            // The usual message says nothing was changed.
            problem = "\(done) of \(texts.count) posts were sent, then \(account.host) stopped answering or refused one. The rest is still here: post it to go on with the thread."
            return .partly(last: last, rest: Array(texts.dropFirst(done)))
        }
    }

    /// Uploads what the server doesn't have yet; returns the IDs of all, in order.
    private func upload(_ files: [Media], as account: SavedAccount, _ client: MastodonClient, _ progress: @escaping @MainActor (String) -> Void) async throws -> [String] {
        var media: [String] = []
        for (n, one) in files.enumerated() {
            if let id = one.attached { media.append(id); continue }
            let key = "\(one.id)|\(account.id)|\(one.alt)"
            if uploads[key] == nil {
                switch one.file {
                case .image(let image):
                    progress(files.count == 1 ? "Sending the photo…" : "Sending photo \(n + 1) of \(files.count)…")
                    uploads[key] = try await client.upload(image, alt: one.alt)
                case .video(let video):
                    progress("Sending the video…")
                    uploads[key] = try await client.upload(video, alt: one.alt) { part in
                        Task { @MainActor in
                            progress(part < 1 ? "Sending the video… \(Int(part * 100))%" : "\(account.host) is preparing the video…")
                        }
                    }
                case nil: continue
                }
            }
            if let id = uploads[key] { media.append(id) }
        }
        return media
    }

    /// The last step, which can't be stopped: the server may already have it.
    static func sendingText(reply: Bool) -> String { reply ? "Sending the reply…" : "Sending the post…" }

    // MARK: Helpers

    private func change(_ person: Person, _ account: SavedAccount,
                        _ change: @escaping (MastodonClient, String) async throws -> Relationship,
                        done: @escaping (Relationship) -> Void) {
        Task {
            do {
                let client = accounts.client(host: account.host, account: account.id)
                let r = try await change(client, try await locate(person, account, client))
                states.set(r, person, account)
                done(r)
            } catch { fail(error, account) }
        }
    }

    /// The person's ID on the account's server, which fetches them first if it doesn't know them.
    private func locate(_ person: Person, _ account: SavedAccount, _ client: MastodonClient) async throws -> String {
        if account.host == person.server, let id = person.id { return id }
        if let known = states.relationship(person, account)?.id { return known }
        guard let found = try await client.find(person) else { throw NotFound(what: "account") }
        return found.account.id
    }

    /// The post's and author's IDs on the account's server, which looks the post up first if it's from elsewhere.
    private func locate(_ post: ListedPost, _ account: SavedAccount, _ client: MastodonClient) async throws -> (id: String, author: String) {
        var state = states.state(post, account)
        if let id = state.id, let author = state.authorID { return (id, author) }
        guard let url = post.status.url, let found = try await client.find(postAt: url) else { throw NotFound() }
        state.id = found.id
        state.authorID = found.account.id
        states.set(state, post, account)
        return (found.id, found.account.id)
    }

    private func fail(_ error: Error, _ account: SavedAccount) {
        switch error {
        case let missing as NotFound: problem = "\(account.host) couldn't find this \(missing.what)."
        case VideoProblem.refused: problem = "\(account.host) couldn't use this video."
        case ClientError.http(504): problem = "\(account.host) took too long to answer. Try again in a few minutes."
        case ClientError.http(401): problem = "\(account.host) didn't accept the login for \(account.handle) any more. Add the account again in Sources."
        case ClientError.http(403), ClientError.http(404), ClientError.http(422): problem = "\(account.host) didn't allow this."
        case ClientError.rateLimited: problem = "\(account.host) asked Trend Cloud to slow down. Try again in a few minutes."
        default: problem = "Couldn't reach \(account.host). Nothing was changed."
        }
    }

    private func show(_ text: String, undo: (() -> Void)? = nil) {
        let new = Notice(text: text, undo: undo)
        notice = new
        AccessibilityNotification.Announcement(text + (undo == nil ? "" : " Undo, button.")).post()
        Task {
            try? await Task.sleep(for: .seconds(undo == nil ? 4 : 8))
            if notice?.id == new.id { notice = nil }
        }
    }
}

/// Views side by side at their own size; those that don't fit the width go on the next line (CY). A row
/// wider than the screen would make the whole post that wide, cut off on both sides.
struct WrappingRow: Layout {
    var spacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(subviews, within: proposal.width ?? .infinity)
        return CGSize(width: lines.map(\.width).max() ?? 0,
                      height: lines.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, lines.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        // Half a point of slack: the width given back can be rounded.
        for line in lines(subviews, within: bounds.width + 0.5) {
            var x = bounds.minX
            for (view, size) in line.views {
                view.place(at: CGPoint(x: x, y: y + line.height / 2), anchor: .leading, proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + spacing
        }
    }

    private struct Line { var views: [(LayoutSubview, CGSize)] = [], width: CGFloat = 0, height: CGFloat = 0 }

    private func lines(_ subviews: Subviews, within width: CGFloat) -> [Line] {
        var lines: [Line] = []
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if lines.isEmpty || lines[lines.count - 1].width + spacing + size.width > width { lines.append(Line()) }
            let last = lines.count - 1
            lines[last].width += (lines[last].views.isEmpty ? 0 : spacing) + size.width
            lines[last].height = max(lines[last].height, size.height)
            lines[last].views.append((view, size))
        }
        return lines
    }
}

/// Reply, Boost, Favorite and "…" under a post. A tap uses the account named above the buttons; pressing
/// and holding (the arrow on the Mac) picks another (BJ, BS).
struct PostActionBar: View {
    let post: ListedPost
    /// In feeds and threads: one line; the account beside the buttons only when it's on another server.
    var compact = false
    @Environment(PostActions.self) private var actions
    @Environment(\.dynamicTypeSize) private var textSize
    private let accounts = AccountStore.shared
    private let states = PostStates.shared

    var body: some View {
        let account = accounts.acting(for: post)
        if compact {
            let line = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
            line {
                buttons(account)
                // Only where another server's account steps in: on the account's own server it's clear (user).
                if let account, account.host != post.server {
                    Text("As \(short(account))").font(.app(.caption)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .accessibilityHidden(true)
                }
            }
        } else {
            whole(account)
        }
    }

    static func replies(_ s: Status) -> String? {
        s.replies == 0 ? nil : s.replies == 1 ? "1 reply" : "\(s.replies.formatted()) replies"
    }

    private func whole(_ account: SavedAccount?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let account {
                Text("As \(account.handle)").font(.app(.caption)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            buttons(account)
            if !post.status.canBeBoosted {
                Text("Only posts for everyone can be boosted.").font(.app(.caption)).foregroundStyle(.secondary)
            }
        }
    }

    private func buttons(_ account: SavedAccount?) -> some View {
        WrappingRow(spacing: 10) {
            replyButton(account)
            button(.boost, account).disabled(!post.status.canBeBoosted)
            button(.favorite, account)
            Menu {
                PostMenuItems(post: post)
            } label: {
                Label("More", systemImage: "ellipsis").labelStyle(.iconOnly).frame(minWidth: 30, minHeight: 24)
            }
            .menuStyle(.button)
        }
        .buttonStyle(.bordered)
        .layoutPriority(1)   // "As @…" beside them gets shorter first
    }

    @ViewBuilder private func button(_ kind: PostActions.Toggle, _ account: SavedAccount?) -> some View {
        if let account {
            let on = isOn(kind, account)
            Menu {
                Section(kind == .boost ? "Boost as" : "Favorite as") {
                    ForEach(accounts.accounts) { other in
                        Button { actions.toggle(kind, post, as: other) } label: {
                            if isOn(kind, other) { Label("Undo for \(other.handle)", systemImage: "checkmark") } else { Text(other.handle) }
                        }
                    }
                    Button("Add account…", systemImage: "person.badge.plus") { actions.needsAccount = true }
                }
            } label: {
                label(kind, on)
            } primaryAction: {
                actions.toggle(kind, post, as: account)
            }
            .menuStyle(.button)
            .tint(on ? (kind == .boost ? .green : .orange) : .accentColor)
            .accessibilityLabel(on ? "\(name(kind, on)) as \(account.handle). Undo" : "\(name(kind, on)) as \(account.handle)")
            .accessibilityValue(spokenCount(kind))
            .accessibilityActions {
                ForEach(accounts.accounts.filter { $0 != account }) { other in
                    Button("\(isOn(kind, other) ? "Undo" : name(kind, false)) as \(other.handle)") { actions.toggle(kind, post, as: other) }
                }
            }
        } else {
            Button { actions.needsAccount = true } label: { label(kind, false) }
                .accessibilityLabel(name(kind, false))
                .accessibilityValue(spokenCount(kind))
        }
    }

    @ViewBuilder private func replyButton(_ account: SavedAccount?) -> some View {
        let label = Label { if post.status.replies > 0 { Text(post.status.replies.formatted()) } } icon: { Image(systemName: "arrowshape.turn.up.left") }
            .labelStyle(.titleAndIcon).lineLimit(1).fixedSize().frame(minHeight: 24)
        let count = Self.replies(post.status) ?? "0 replies"
        if let account {
            Menu {
                Section("Reply as") {
                    ForEach(accounts.accounts) { other in Button(other.handle) { actions.compose = .init(post: post, account: other) } }
                    Button("Add account…", systemImage: "person.badge.plus") { actions.needsAccount = true }
                }
            } label: { label } primaryAction: { actions.compose = .init(post: post, account: account) }
            .menuStyle(.button)
            .accessibilityLabel("Reply as \(account.handle)")
            .accessibilityValue(count)
            .accessibilityActions {
                ForEach(accounts.accounts.filter { $0 != account }) { other in
                    Button("Reply as \(other.handle)") { actions.compose = .init(post: post, account: other) }
                }
            }
        } else {
            Button { actions.needsAccount = true } label: { label }.accessibilityLabel("Reply").accessibilityValue(count)
        }
    }

    /// "@anna"; with the server when two accounts have the same name.
    private func short(_ account: SavedAccount) -> String {
        accounts.accounts.count { $0.username == account.username } > 1 ? account.handle : "@" + account.username
    }

    private func isOn(_ kind: PostActions.Toggle, _ account: SavedAccount) -> Bool {
        let s = states.state(post, account)
        return (kind == .boost ? s.boosted : s.favorited) ?? false
    }
    private func name(_ kind: PostActions.Toggle, _ on: Bool) -> String {
        kind == .boost ? (on ? "Boosted" : "Boost") : (on ? "Favorited" : "Favorite")
    }
    /// The server's count, with the reader's own boost or favorite when it isn't in there yet.
    private func count(_ kind: PostActions.Toggle) -> Int {
        let s = post.status, base = kind == .boost ? s.boosts : s.favorites
        guard let account = accounts.acting(for: post) else { return base }
        let state = states.state(post, account)
        guard let now = kind == .boost ? state.boosted : state.favorited else { return base }
        let before = (kind == .boost ? s.boostedByMe : s.favoritedByMe) ?? false
        return max(0, base + (now ? 1 : 0) - (before ? 1 : 0))
    }
    private func spokenCount(_ kind: PostActions.Toggle) -> String {
        let n = count(kind)
        return "\(n.formatted()) \(kind == .boost ? "boost" : "favorite")\(n == 1 ? "" : "s")"
    }

    /// The symbol and its count; done: a filled star, or a checkmark after the boosts, not color alone.
    private func label(_ kind: PostActions.Toggle, _ on: Bool) -> some View {
        let n = count(kind)
        return Label {
            if n > 0 { Text(n.formatted() + (on && kind == .boost ? " ✓" : "")) }
        } icon: {
            Image(systemName: kind == .boost ? "arrow.2.squarepath" : (on ? "star.fill" : "star"))
        }
        .labelStyle(.titleAndIcon)
        .fontWeight(on ? .semibold : .regular)
        .foregroundStyle(on ? Color.primary : .accentColor)   // readable on the green or orange
        .lineLimit(1)
        .fixedSize()
        .frame(minHeight: 24)
    }
}

/// Reply, Boost and Favorite in the menu of a pressed and held post, like the buttons under it.
struct ReactItems: View {
    let post: ListedPost
    let actions: PostActions
    private let accounts = AccountStore.shared
    private let states = PostStates.shared

    var body: some View {
        Section {
            if let account = accounts.acting(for: post) {
                items(account)
                let others = accounts.accounts.filter { $0 != account }
                if !others.isEmpty {
                    Menu("With another account", systemImage: "person.2") {
                        ForEach(others) { other in Menu(other.handle) { items(other) } }
                    }
                }
            } else {
                Button("Reply…", systemImage: "arrowshape.turn.up.left") { actions.needsAccount = true }
                Button("Boost", systemImage: "arrow.2.squarepath") { actions.needsAccount = true }.disabled(!post.status.canBeBoosted)
                Button("Favorite", systemImage: "star") { actions.needsAccount = true }
            }
        }
    }

    @ViewBuilder private func items(_ account: SavedAccount) -> some View {
        let state = states.state(post, account)
        Button("Reply…", systemImage: "arrowshape.turn.up.left") { actions.compose = .init(post: post, account: account) }
        Button(state.boosted == true ? "Undo Boost" : "Boost", systemImage: "arrow.2.squarepath") { actions.toggle(.boost, post, as: account) }
            .disabled(!post.status.canBeBoosted)
        Button(state.favorited == true ? "Undo Favorite" : "Favorite", systemImage: state.favorited == true ? "star.slash" : "star") {
            actions.toggle(.favorite, post, as: account)
        }
    }
}

/// Follow, and Mute, Block and Report, in a post's "…" menu.
struct FollowItems: View {
    let person: Person
    let actions: PostActions
    private let accounts = AccountStore.shared
    private let states = PostStates.shared

    var body: some View {
        if let account = accounts.acting(for: person) {
            if account.handle != person.handle {
                let r = states.relationship(person, account)
                if r?.following == true || r?.requested == true {
                    Button(r?.following == true ? "Unfollow \(person.handle)" : "Cancel Follow Request", systemImage: "person.badge.minus") {
                        actions.question = .init(action: .unfollow, person: person, account: account)
                    }
                } else {
                    Button("Follow \(person.handle)", systemImage: "person.badge.plus") { actions.follow(person, as: account) }
                }
            }
            if accounts.accounts.count > 1 {
                Menu("Follow from", systemImage: "person.2") {
                    ForEach(accounts.accounts.filter { $0.handle != person.handle }) { other in
                        Button(other.handle) { actions.follow(person, as: other) }
                    }
                }
            }
        } else {
            Button("Follow \(person.handle)", systemImage: "person.badge.plus") { actions.needsAccount = true }
        }
    }
}

struct SafetyItems: View {
    let person: Person
    /// The post to report; nil on a profile, which reports the person.
    let post: ListedPost?
    let actions: PostActions

    var body: some View {
        let account = AccountStore.shared.acting(for: person)
        if account?.handle != person.handle {
            Section {
                Button("Mute…", systemImage: "speaker.slash") { ask(.mute, account) }
                Button("Block…", systemImage: "hand.raised", role: .destructive) { ask(.block, account) }
                Button(post == nil ? "Report…" : "Report Post…", systemImage: "flag", role: .destructive) {
                    if let account { actions.report = .init(person: person, post: post, account: account) } else { actions.needsAccount = true }
                }
            }
        }
    }

    private func ask(_ action: AccountAction, _ account: SavedAccount?) {
        if let account { actions.question = .init(action: action, person: person, account: account) } else { actions.needsAccount = true }
    }
}

/// Reports a post to the moderators of the account's server.
struct ReportView: View {
    let request: PostActions.ReportRequest
    let actions: PostActions
    @Environment(\.dismiss) private var dismiss
    @State private var category: ReportCategory = .spam
    @State private var comment = ""
    @State private var forward = false
    @State private var sending = false

    private var otherServer: String? {
        let host = request.person.handle.split(separator: "@").last.map(String.init)
        return host == request.account.host ? nil : host
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent(request.post == nil ? "Account" : "Post by", value: request.person.handle)
                    if let post = request.post { Text(post.status.previewText).lineLimit(4).foregroundStyle(.secondary) }
                }
                Section {
                    Picker("Reason", selection: $category) {
                        Text("Spam").tag(ReportCategory.spam)
                        Text("Breaks a server rule").tag(ReportCategory.violation)
                        Text("Illegal content").tag(ReportCategory.legal)
                        Text("Something else").tag(ReportCategory.other)
                    }
                    TextField("Details for the moderators (optional)", text: $comment, axis: .vertical).lineLimit(3...8)
                } footer: {
                    Text("Goes to \(request.account.host)'s moderators, from \(request.account.handle).")
                }
                if let otherServer {
                    Section {
                        Toggle("Also send to \(otherServer)", isOn: $forward)
                    } footer: {
                        Text("Their moderators get a copy without your name.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(request.post == nil ? "Report Account" : "Report Post")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "Sending…" : "Send") {
                        sending = true
                        Task {
                            let sent = await actions.send(request, category: category, comment: comment, forward: forward)
                            sending = false
                            if sent { dismiss() }
                        }
                    }
                    .disabled(sending)
                }
            }
            // Over the form, so a failed report keeps what was written.
            .alert("That didn't work", isPresented: Binding(get: { actions.problem != nil }, set: { if !$0 { actions.problem = nil } })) {
                Button("OK") {}
            } message: { Text(actions.problem ?? "") }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 380)
        #endif
    }
}

/// People muted or blocked in Trend Cloud (Settings), to undo it.
struct HiddenPeopleView: View {
    private let states = PostStates.shared
    @State private var actions = PostActions()

    var body: some View {
        List {
            if states.hidden.isEmpty { Text("Nobody you muted or blocked in Trend Cloud.").foregroundStyle(.secondary) }
            ForEach(states.hidden) { entry in
                HStack {
                    VStack(alignment: .leading) {
                        Text(entry.author)
                        Text("\(entry.blocked ? "Blocked" : "Muted") by @\(entry.account)").font(.app(.caption)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(entry.blocked ? "Unblock" : "Unmute") { Task { await actions.undo(entry) } }
                        .accessibilityLabel("\(entry.blocked ? "Unblock" : "Unmute") \(entry.author)")
                }
            }
        }
        .navigationTitle("Muted and Blocked")
        .postActions(actions)
    }
}

/// The questions, messages and forms of `PostActions`, once per window.
private struct PostActionsHost: ViewModifier {
    @Bindable var actions: PostActions
    private let accounts = AccountStore.shared

    func body(content: Content) -> some View {
        content
            .environment(actions)
            .safeAreaInset(edge: .bottom) {
                if let notice = actions.notice {
                    HStack {
                        Text(notice.text).font(.app(.subheadline))
                        Spacer()
                        if let undo = notice.undo { Button("Undo", action: undo).fontWeight(.semibold) }
                    }
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal)
                    .accessibilityElement(children: .contain)
                }
            }
            .confirmationDialog(actions.question?.title ?? "", isPresented: Binding(
                get: { actions.question != nil }, set: { if !$0 { actions.question = nil } }),
                titleVisibility: .visible, presenting: actions.question) { q in
                Button(q.button, role: .destructive) { actions.confirmed(q) }
            } message: { Text($0.message) }
            .confirmationDialog("Add an account to do this", isPresented: $actions.needsAccount, titleVisibility: .visible) {
                ForEach(TrendStore.servers.filter { (TrendStore.serverPlatforms[$0] ?? .mastodon) == .mastodon }, id: \.self) { host in
                    Button("Log in to \(host)") { Task { actions.problem = await accounts.logIn(host) } }
                }
            } message: { Text("Other servers can be added in Sources.") }
            .confirmationDialog("Delete this post?", isPresented: Binding(
                get: { actions.deleting != nil }, set: { if !$0 { actions.deleting = nil } }),
                titleVisibility: .visible, presenting: actions.deleting) { r in
                Button("Delete", role: .destructive) { actions.delete(r) }
            } message: { r in
                Text("“\(r.post.status.previewText.prefix(80))” is deleted from \(r.account.host), which asks other servers to delete it too. This can't be undone.")
            }
            .focusedSceneValue(actions)   // for File › New Post
            .sheet(item: $actions.compose) { ComposeView(request: $0, actions: actions) }
            .sheet(item: $actions.report) { ReportView(request: $0, actions: actions) }
            .alert("That didn't work", isPresented: Binding(
                get: { actions.problem != nil && actions.report == nil && actions.compose == nil }, set: { if !$0 { actions.problem = nil } })) {
                Button("OK") {}
            } message: { Text(actions.problem ?? "") }
    }
}

extension View {
    func postActions(_ actions: PostActions) -> some View { modifier(PostActionsHost(actions: actions)) }
}

/// Starts a new post (BV): in Sources and every feed; also ⌘N on the Mac.
struct NewPostButton: View {
    @Environment(PostActions.self) private var actions
    var body: some View { Button("New Post", systemImage: "square.and.pencil") { actions.newPost() } }
}

#if os(macOS)
/// File › New Post, from the window in front. New Window moves to ⇧⌘N.
struct PostCommands: Commands {
    @FocusedValue(PostActions.self) private var actions
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Post") { actions?.newPost() }.keyboardShortcut("n").disabled(actions == nil)
            Button("New Window") { openWindow(id: "main") }.keyboardShortcut("n", modifiers: [.command, .shift])
        }
    }
}
#endif
