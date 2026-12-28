import Observation
import SwiftUI
import TrendsKit

/// Opens someone's profile in Trend Cloud (BM).
nonisolated struct OpenPersonAction: Sendable {
    var open: @MainActor @Sendable (Person) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var openPerson = OpenPersonAction()
}

/// Loads a profile, its pinned posts, then its recent posts page by page.
@Observable final class ProfileModel {
    /// Where the profile is read: the server the person was seen on, or their own when that one doesn't know them.
    private(set) var person: Person
    private(set) var profile: Profile?
    private(set) var pinned: [Status] = []
    private(set) var posts: [Status] = []
    private(set) var problem: String?
    private(set) var loading = false
    private(set) var atEnd = false
    /// Finished loads, whatever they brought.
    private(set) var loads = 0
    @ObservationIgnored private var client: MastodonClient?
    @ObservationIgnored private var hasPinned = false

    private struct NotFound: Error {}

    init(_ person: Person) { self.person = person }

    func more() async {
        guard !loading, !atEnd else { return }
        loading = true
        defer { loading = false; loads += 1 }
        problem = nil
        do {
            if profile == nil { try await find() }
            guard let client, let id = person.id else { return }
            if !hasPinned {
                pinned = try await client.pinnedPosts(by: id).filter { !$0.isHidden(in: "account") }
                hasPinned = true
            }
            let page = try await client.posts(by: id, maxID: posts.last?.id)
            atEnd = page.isEmpty
            let known = Set(posts.map(\.id))
            posts += page.filter { !known.contains($0.id) }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch is NotFound {
            problem = "Couldn't find \(person.handle)."
        } catch ClientError.http(let code) where [401, 403, 422].contains(code) {
            problem = "\(person.server) only shows this to people who are logged in."
        } catch ClientError.rateLimited {
            problem = "\(person.server) asked Trend Cloud to slow down. Try again in a few minutes."
        } catch {
            problem = "Couldn't load this from \(person.server)."
        }
    }

    /// The server the person was seen on, then their own, then the server of the reader's account, which
    /// can fetch people from anywhere (their own may not be Mastodon).
    private func find() async throws {
        let store = AccountStore.shared
        var refused: Error?
        if (TrendStore.serverPlatforms[person.server] ?? .mastodon) == .mastodon {
            let here = store.client(host: person.server, account: person.account)
            do { return use(try await here.profile(person), here, person) } catch let error as ClientError {
                if case .http(404) = error {} else { refused = error }
            }
        }
        if let home = person.atHome {
            let there = store.client(host: home.server, account: nil)
            if let found = try? await there.profile(home) { return use(found, there, home) }
            try Task.checkCancellation()
        }
        if let account = store.reader(host: person.server, account: person.account) ?? store.defaultAccount {
            let mine = store.client(host: account.host, account: account.id)
            if let found = try? await mine.find(person) {
                return use(found, mine, Person(server: account.host, handle: person.handle, account: account.id))
            }
            try Task.checkCancellation()
        }
        throw refused ?? NotFound()
    }

    private func use(_ found: Profile, _ client: MastodonClient, _ seen: Person) {
        self.client = client
        person = found.person(on: seen)
        person.account = AccountStore.shared.reader(host: seen.server, account: seen.account)?.id
        profile = found
    }
}

/// Someone's profile (BM): picture, name, bio, links, counts, Follow, then pinned and recent posts.
struct ProfileView: View {
    @State private var model: ProfileModel
    @Environment(\.openPerson) private var openPerson
    @Environment(PostActions.self) private var actions
    private let states = PostStates.shared
    private let accounts = AccountStore.shared

    init(person: Person) { _model = State(initialValue: ProfileModel(person)) }

    private var person: Person { model.person }
    private var link: URL? { person.url.flatMap(URL.init).flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil } }

    var body: some View {
        List {
            if let profile = model.profile {
                header(profile).padding(.vertical, 6)
                people("\(profile.following.formatted()) following", "Following", .following(by: profile.account.id), profile, profile.following)
                people(count(profile.followers, "follower"), "Followers", .followers(of: profile.account.id), profile, profile.followers)
                if !model.pinned.isEmpty {
                    Section("Pinned") { ForEach(model.pinned, id: \.id) { row($0) } }
                }
                Section("Posts") {
                    ForEach(model.posts.filter { !hides($0) }, id: \.id) { row($0) }
                    if model.atEnd, model.posts.isEmpty { Text("No posts to show.").foregroundStyle(.secondary) }
                    ending
                }
            } else {
                ending
            }
        }
        .listStyle(.plain)
        .navigationTitle(model.profile?.account.name ?? person.handle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if let profile = model.profile {
                Menu { menu(profile) } label: { Label("More", systemImage: "ellipsis.circle") }
            }
        }
        .textSizeButtons()
        // Their own name on their own posts leads nowhere new.
        .environment(\.openPerson, OpenPersonAction { [openPerson, person] in if $0.handle != person.handle { openPerson.open($0) } })
        .task {
            if model.profile == nil { await model.more() }
            if model.profile != nil { await actions.loadRelationship(model.person, elsewhere: true) }
        }
    }

    @ViewBuilder private var ending: some View {
        if let problem = model.problem {
            Text(problem).foregroundStyle(.secondary)
            Button("Try Again") { Task { await model.more() } }
            if model.profile == nil, let link { Link("Open their profile in the browser", destination: link) }
        } else if !model.atEnd {
            ProgressView()
                .frame(maxWidth: .infinity)
                // A new row after each load, as in feeds.
                .id("more \(model.loads)")
                .onAppear { if model.profile != nil { Task { await model.more() } } }
        }
    }

    /// Posts of people muted or blocked a moment ago that this person boosted.
    private func hides(_ status: Status) -> Bool {
        let post = listed(status.shown)
        return post.author != person.handle && states.hides(post)
            || status.isHidden(in: "account")
    }
    private func listed(_ status: Status) -> ListedPost { states.current(ListedPost(status: status, server: person.server, account: person.account)) }
    private func row(_ status: Status) -> some View {
        PostRow(post: listed(status.shown), context: "account", boostedBy: status.isBoost ? status.account : nil)
            .postDivider()
    }

    // MARK: Header

    private func header(_ p: Profile) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                AsyncImage(url: p.account.avatar.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: {
                    Rectangle().fill(.quaternary)
                }
                .frame(width: 80, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .accessibilityElement()
                .accessibilityLabel(p.avatarAlt.map { "Profile picture: " + $0 } ?? "Profile picture")
                .accessibilityAddTraits(.isImage)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.account.name).font(.app(.title2).weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text(person.handle).foregroundStyle(.secondary).textSelection(.enabled)
                    let facts = [p.account.bot == true ? "Automated" : nil, p.locked ? "Approves followers" : nil,
                                 relationship?.followedBy == true ? "Follows you" : nil].compactMap { $0 }
                    if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(.app(.subheadline)).foregroundStyle(.secondary) }
                }
            }
            if let moved = p.moved {
                let new = moved.person(seenBy: person)
                Button("\(p.account.name) moved to \(new.handle)", systemImage: "arrow.right.circle") { openPerson.open(new) }
                    .buttonStyle(.borderless)
            }
            if !p.bio.characters.isEmpty {
                Text(p.bio).textSelection(.enabled).opensLinks(seenBy: person)
            }
            ForEach(Array(p.fields.enumerated()), id: \.offset) { _, field in
                VStack(alignment: .leading, spacing: 1) {
                    Text(field.name).font(.app(.caption)).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(field.value).textSelection(.enabled).opensLinks(seenBy: person)
                        if field.verified { Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).accessibilityLabel("Verified") }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Text(count(p.posts, "post"))
                .font(.app(.subheadline)).foregroundStyle(.secondary)
            FollowButton(person: person, locked: p.locked)
            standing
            if !person.isLocal {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(person.server) may not have all of their older posts.").foregroundStyle(.secondary)
                    if let link { Link("Open the original on \(link.host() ?? "their server")", destination: link).buttonStyle(.borderless).foregroundStyle(.tint) }
                }
                .font(.app(.subheadline))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func people(_ text: String, _ title: String, _ list: PeopleList, _ p: Profile, _ count: Int) -> some View {
        NavigationLink(value: PeopleRef(title: title, person: person, list: list, name: p.account.name, hidden: p.hidesPeople == true, count: count)) {
            Text(text).opensMore()
        }
    }

    private func count(_ n: Int, _ noun: String) -> String { "\(n.formatted()) \(noun)\(n == 1 ? "" : "s")" }

    private var relationship: Relationship? { accounts.acting(for: person).flatMap { states.relationship(person, $0) } }

    /// "Muted by @anna@…", with the way back.
    @ViewBuilder private var standing: some View {
        if let account = accounts.acting(for: person), let r = relationship {
            if r.blocking { standing("Blocked by \(account.handle)", "Unblock", .unblock, account) }
            if r.muting { standing("Muted by \(account.handle)", "Unmute", .unmute, account) }
        }
    }
    private func standing(_ text: String, _ button: String, _ action: AccountAction, _ account: SavedAccount) -> some View {
        HStack {
            Text(text).font(.app(.subheadline))
            Button(button) { actions.undo(action, person, as: account) }.buttonStyle(.bordered)
        }
    }

    // MARK: Menu

    @ViewBuilder private func menu(_ p: Profile) -> some View {
        FollowItems(person: person, actions: actions)
        if let link {
            ShareLink("Share Link", item: link)
            Button("Copy Link", systemImage: "link") { Pasteboard.copy(link.absoluteString) }
        }
        Button("Copy \(person.handle)", systemImage: "at") { Pasteboard.copy(person.handle) }
        if let link { OpenInMenu(target: .profile(link)) }
        SafetyItems(person: person, post: nil, actions: actions)
    }
}

/// Follow, as the account named above it; pressing and holding (the arrow on the Mac) picks another.
private struct FollowButton: View {
    let person: Person
    let locked: Bool
    @Environment(PostActions.self) private var actions
    private let accounts = AccountStore.shared
    private let states = PostStates.shared

    var body: some View {
        if let account = accounts.acting(for: person) {
            if account.handle == person.handle {
                Text("This is your account.").font(.app(.subheadline)).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("As \(account.handle)").font(.app(.caption)).foregroundStyle(.secondary).accessibilityHidden(true)
                    button(account)
                }
            }
        } else {
            Button("Follow", systemImage: "person.badge.plus") { actions.needsAccount = true }
                .labelStyle(.titleAndIcon)   // in a list the icon is otherwise blue on blue
                .buttonStyle(.borderedProminent)
        }
    }

    private func isOn(_ account: SavedAccount) -> Bool {
        states.relationship(person, account).map { $0.following || $0.requested } ?? false
    }
    private func change(_ account: SavedAccount) {
        if isOn(account) { actions.question = .init(action: .unfollow, person: person, account: account) } else { actions.follow(person, as: account) }
    }

    @ViewBuilder private func button(_ account: SavedAccount) -> some View {
        let r = states.relationship(person, account), on = isOn(account)
        let title = r?.following == true ? "Following" : r?.requested == true ? "Requested" : locked ? "Ask to Follow" : "Follow"
        let menu = Menu {
            Section("Follow as") {
                ForEach(accounts.accounts.filter { $0.handle != person.handle }) { other in
                    Button { change(other) } label: {
                        if isOn(other) { Label("Unfollow as \(other.handle)", systemImage: "checkmark") } else { Text(other.handle) }
                    }
                }
                Button("Add account…", systemImage: "person.badge.plus") { actions.needsAccount = true }
            }
        } label: {
            Label(title, systemImage: on ? "checkmark" : "person.badge.plus").labelStyle(.titleAndIcon)
        } primaryAction: { change(account) }
        .menuStyle(.button)
        .fixedSize()
        .accessibilityLabel("\(title) as \(account.handle)")
        .accessibilityHint(on ? "Asks whether to unfollow." : "")
        if on { menu.buttonStyle(.bordered) } else { menu.buttonStyle(.borderedProminent) }
    }
}
