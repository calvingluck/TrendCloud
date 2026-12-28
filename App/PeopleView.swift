import Observation
import SwiftUI
import TrendsKit

/// A list of people to open: someone's followers, whom they follow, who boosted or favorited a post, or people already loaded.
struct PeopleRef: Hashable {
    var title: String
    /// Whose list it is (followers, following), and the server and account it's read with.
    var person: Person
    var list: PeopleList?
    var known: [Account] = []
    /// Someone's name, for the notes in their lists.
    var name = ""
    var hidden = false
    var count = 0
}

nonisolated struct OpenPeopleAction: Sendable {
    var open: @MainActor @Sendable (PeopleRef) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var openPeople = OpenPeopleAction()
}

@Observable final class PeopleModel {
    let ref: PeopleRef
    private(set) var people: [Account] = []
    /// Where the list is read, so profiles open there too.
    private(set) var reader: Person
    private(set) var note: String?
    private(set) var problem: String?
    private(set) var loading = false
    private(set) var atEnd = false
    private(set) var loads = 0
    @ObservationIgnored private var next: String?
    @ObservationIgnored private var client: MastodonClient?
    @ObservationIgnored private var list: PeopleList?

    init(_ ref: PeopleRef) {
        self.ref = ref
        reader = ref.person
        people = ref.known
        atEnd = ref.list == nil
    }

    func more() async {
        guard !loading, !atEnd else { return }
        loading = true
        defer { loading = false; loads += 1 }
        problem = nil
        do {
            if client == nil { try await start() } else if let client, let list { take(try await client.people(list, maxID: next)) }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch ClientError.http(let code) where [401, 403, 422].contains(code) {
            problem = "\(reader.server) only shows this to people who are logged in."
        } catch ClientError.rateLimited {
            problem = "\(reader.server) asked Trend Cloud to slow down. Try again in a few minutes."
        } catch {
            problem = "Couldn't load this from \(reader.server)."
        }
    }

    private var isFollowers: Bool { if case .followers = ref.list { true } else { false } }
    private var isTheirs: Bool { switch ref.list { case .followers, .following: true; default: false } }

    /// The first page: from the person's own server, which knows all of them, else from the reader's (CW).
    private func start() async throws {
        guard let list = ref.list else { return }
        if isTheirs, !ref.person.isLocal, let home = ref.person.atHome {
            let there = AccountStore.shared.client(host: home.server, account: nil, timeout: 10)
            if let them = try? await there.profile(home) {
                let own: PeopleList = isFollowers ? .followers(of: them.account.id) : .following(by: them.account.id)
                if let page = try? await there.people(own), !page.items.isEmpty || them.hidesPeople == true || (isFollowers ? them.followers : them.following) == 0 {
                    reader = Person(server: home.server, handle: home.handle, account: AccountStore.shared.reader(host: home.server, account: nil)?.id)
                    use(there, own, page, hidden: them.hidesPeople == true)
                    return
                }
            }
            try Task.checkCancellation()
            note = "\(ref.person.server) only knows some of " + (isFollowers ? "their followers." : "the people they follow.")
        }
        let here = AccountStore.shared.client(host: ref.person.server, account: ref.person.account)
        use(here, list, try await here.people(list), hidden: ref.hidden)
    }

    private func use(_ client: MastodonClient, _ list: PeopleList, _ page: Page<Account>, hidden: Bool) {
        self.client = client
        self.list = list
        take(page)
        if people.isEmpty, isTheirs, hidden || ref.count > 0 && note == nil {
            note = "\(ref.name) doesn't show " + (isFollowers ? "who follows them." : "whom they follow.")
        }
    }

    private func take(_ page: Page<Account>) {
        let known = Set(people.map(\.id))
        people += page.items.filter { !known.contains($0.id) }
        next = page.next
        atEnd = page.next == nil
    }
}

struct PeopleView: View {
    let ref: PeopleRef
    @State private var model: PeopleModel

    init(ref: PeopleRef) { self.ref = ref; _model = State(initialValue: PeopleModel(ref)) }

    var body: some View {
        List {
            if let note = model.note { Text(note).font(.app(.subheadline)).foregroundStyle(.secondary) }
            ForEach(model.people, id: \.id) { PersonRow(account: $0, reader: model.reader) }
            if let problem = model.problem {
                Text(problem).foregroundStyle(.secondary)
                Button("Try Again") { Task { await model.more() } }
            } else if !model.atEnd {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .id("more \(model.loads)")
                    .onAppear { Task { await model.more() } }
            } else if model.people.isEmpty, model.note == nil {
                Text("Nobody yet.").foregroundStyle(.secondary)
            }
        }
        .listStyle(.plain)
        .navigationTitle(ref.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .textSizeButtons()
    }
}

/// Someone in a list; a tap opens their profile.
struct PersonRow: View {
    let account: Account
    let reader: Person
    @Environment(\.openPerson) private var openPerson

    var body: some View {
        Button { openPerson.open(account.person(seenBy: reader)) } label: {
            HStack(spacing: 10) {
                AsyncImage(url: account.avatar.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: { Rectangle().fill(.quaternary) }
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.name).font(.app(.subheadline).weight(.semibold))
                    Text(account.person(seenBy: reader).handle).font(.app(.caption)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the profile.")
    }
}
