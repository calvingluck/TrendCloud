import SwiftUI
import TrendsKit

/// A poll in a post: choices to vote on, or its results. The vote is sent with the account named on the
/// other buttons; pressing and holding Vote (the arrow on the Mac) picks another (BJ).
struct PollView: View {
    let post: ListedPost
    let read: Poll
    @Environment(PostActions.self) private var actions: PostActions?
    @State private var chosen: Set<Int> = []
    @State private var showsResults = false
    @State private var sending = false
    private let accounts = AccountStore.shared
    private let states = PostStates.shared

    /// What this account's vote made of it, unless the post was read again with the account since.
    private func poll(for account: SavedAccount?) -> Poll {
        guard let account, let voted = states.state(post, account).poll, voted.options.map(\.title) == read.options.map(\.title),
              !(post.account == account.id && read.voted == true) else { return read }
        return voted
    }
    private func hasVoted(_ account: SavedAccount?) -> Bool {
        guard let account else { return false }
        if post.account == account.id, read.voted == true { return true }
        return states.state(post, account).poll != nil && poll(for: account).voted == true
    }

    var body: some View {
        let account = accounts.acting(for: post), poll = poll(for: account)
        // Shows "Poll ended" on time, also on a page that stays open.
        TimelineView(.periodic(from: .now, by: 30)) { time in
            let ended = poll.ended(at: time.date), voted = hasVoted(account), own = account.map { $0 == accounts.author(of: post) } ?? false
            let votes = !ended && !voted && !own && actions != nil
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(poll.options.enumerated()), id: \.offset) { n, option in
                    if votes, !showsResults { choice(n, option.title, poll) } else { result(n, option, poll, voted: voted) }
                }
                if votes {
                    HStack(spacing: 10) {
                        if !showsResults { voteButton(account) }
                        if !poll.hidesResults {
                            Button(showsResults ? "Back to Voting" : "See Results") { showsResults.toggle() }.buttonStyle(.borderless)
                        }
                        if sending { ProgressView().controlSize(.small) }
                    }
                }
                Text(note(poll, ended: ended, choosing: votes && !showsResults, now: time.date)).font(.app(.caption)).foregroundStyle(.secondary)
            }
        }
        .font(.app(.subheadline))
        .frame(maxWidth: 560, alignment: .leading)
        .disabled(sending)
    }

    private func note(_ poll: Poll, ended: Bool, choosing: Bool, now: Date) -> String {
        let people = poll.multiple ? poll.voters : nil
        let count = people.map { $0 == 1 ? "1 person voted" : "\($0.formatted()) people voted" } ?? (poll.votes == 1 ? "1 vote" : "\(poll.votes.formatted()) votes")
        let end = ended ? "Poll ended" : poll.expiresAt.map { "Ends in " + Self.left($0.timeIntervalSince(now)) }
        return [choosing && poll.multiple ? "You can pick more than one" : nil, count, end,
                poll.hidesResults && !ended ? "Results are shown when it ends" : nil,
                choosing && !chosen.isEmpty ? "A vote can't be changed" : nil].compactMap { $0 }.joined(separator: " · ")
    }
    /// "1 day, 23 hours"
    private static func left(_ seconds: TimeInterval) -> String {
        seconds < 60 ? "less than a minute"
            : Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2, fractionalPart: .hide(rounded: .down)))
    }

    private func choice(_ n: Int, _ title: String, _ poll: Poll) -> some View {
        let on = chosen.contains(n)
        return Button {
            if poll.multiple { chosen.formSymmetricDifference([n]) } else { chosen = on ? [] : [n] }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: poll.multiple ? (on ? "checkmark.square.fill" : "square") : on ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(Color.accentColor)
                Text(title).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(poll.multiple ? "Choice \(n + 1) of \(poll.options.count). You can pick more than one." : "Choice \(n + 1) of \(poll.options.count).")
    }

    private func result(_ n: Int, _ option: Poll.Option, _ poll: Poll, voted: Bool) -> some View {
        let mine = voted && poll.ownVotes.contains(n), share = poll.share(n)
        let percent = share.map { $0.formatted(.percent.precision(.fractionLength(0))) }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(option.title)
                if mine { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                Spacer(minLength: 8)
                if let percent { Text(percent).monospacedDigit().foregroundStyle(.secondary) }
            }
            if let share {
                GeometryReader { space in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(mine ? Color.accentColor : .secondary).frame(width: share > 0 ? max(space.size.width * share, 5) : 0)
                    }
                }
                .frame(height: 5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel([option.title, percent, option.votes.map { $0 == 1 ? "1 vote" : "\($0.formatted()) votes" }, mine ? "your vote" : nil]
            .compactMap { $0 }.joined(separator: ", "))
    }

    @ViewBuilder private func voteButton(_ account: SavedAccount?) -> some View {
        Group {
            if let account, accounts.accounts.count > 1 {
                Menu {
                    Section("Vote as") {
                        ForEach(accounts.accounts.filter { $0 != accounts.author(of: post) }) { other in Button(other.handle) { vote(as: other) } }
                    }
                } label: { Text("Vote") } primaryAction: { vote(as: account) }
                    .menuStyle(.button)
                    .accessibilityLabel("Vote as \(account.handle)")
                    .accessibilityActions {
                        ForEach(accounts.accounts.filter { $0 != account && $0 != accounts.author(of: post) }) { other in
                            Button("Vote as \(other.handle)") { vote(as: other) }
                        }
                    }
            } else {
                Button("Vote") { if let account { vote(as: account) } else { actions?.needsAccount = true } }
            }
        }
        .buttonStyle(.bordered)
        .fixedSize()
        .disabled(chosen.isEmpty)
    }

    private func vote(as account: SavedAccount) {
        guard let actions, !chosen.isEmpty, !sending else { return }
        sending = true
        Task {
            if await actions.vote(chosen.sorted(), in: post, as: account) { chosen = [] }
            sending = false
        }
    }
}

/// A poll being written, or the one of a post being edited.
struct PollForm: Equatable {
    struct Choice: Identifiable, Equatable { let id = UUID(); var text = "" }
    var choices = [Choice(), Choice()]
    /// nil keeps the end an edited poll has.
    var seconds: Int? = 86400
    var multiple = false
    var hidesResults = false

    init() {}
    init(_ saved: NewPoll) {
        choices = saved.options.map { Choice(text: $0) }
        while choices.count < 2 { choices.append(Choice()) }
        (seconds, multiple, hidesResults) = (saved.seconds, saved.multiple, saved.hidesResults)
    }
    init(_ old: Poll) {
        choices = old.options.map { Choice(text: $0.title) }
        (seconds, multiple, hidesResults) = (nil, old.multiple, old.hidesResults)
    }

    /// `old`: the poll being edited, which keeps its end unless another length was picked.
    func ready(old: Poll? = nil) -> NewPoll {
        let left = old?.expiresAt.map { Int($0.timeIntervalSinceNow.rounded(.up)) }
        return NewPoll(options: NewPoll.filled(choices.map(\.text)), seconds: seconds ?? left ?? 86400, multiple: multiple, hidesResults: hidesResults)
    }
    func problem(_ limits: PostLimits) -> String? { NewPoll.problem(choices.map(\.text), limits: limits) }
    /// Same poll, whatever its fields' identities.
    func isSame(as other: PollForm?) -> Bool {
        guard let other else { return false }
        return NewPoll.filled(choices.map(\.text)) == NewPoll.filled(other.choices.map(\.text)) && seconds == other.seconds
            && multiple == other.multiple && hidesResults == other.hidesResults
    }
}

/// The poll's part of the writing screen.
struct PollSection: View {
    @Binding var poll: PollForm?
    let limits: PostLimits
    /// The poll the edited post has already.
    let old: Poll?
    @FocusState private var writing: UUID?

    var body: some View {
        if let form = Binding($poll) {
            Section {
                ForEach(form.choices) { $choice in
                    let n = (form.wrappedValue.choices.firstIndex { $0.id == choice.id } ?? 0) + 1
                    HStack {
                        TextField("Choice \(n)", text: $choice.text)
                            .focused($writing, equals: choice.id)
                            .onSubmit { next(after: choice.id) }
                        if choice.text.count > limits.pollCharacters - 10 {
                            Text((limits.pollCharacters - choice.text.count).formatted()).font(.app(.caption)).monospacedDigit()
                                .foregroundStyle(choice.text.count > limits.pollCharacters ? Color.red : .secondary)
                                .accessibilityLabel("\(limits.pollCharacters - choice.text.count) characters left")
                        }
                        if form.wrappedValue.choices.count > 2 {
                            Button("Remove Choice \(n)", systemImage: "minus.circle") { poll?.choices.removeAll { $0.id == choice.id } }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                }
                if form.wrappedValue.choices.count < limits.pollOptions {
                    Button("Add Choice", systemImage: "plus.circle") {
                        let new = PollForm.Choice()
                        poll?.choices.append(new)
                        writing = new.id
                    }
                }
                Picker(old == nil ? "Runs for" : "End", selection: form.seconds) {
                    if let old { Text(old.expiresAt.map { "As before, " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "As before").tag(Int?.none) }
                    ForEach(NewPoll.lengths(limits), id: \.self) { Text((old == nil ? "" : "In ") + Self.length($0)).tag(Int?.some($0)) }
                }
                Toggle("People can pick more than one", isOn: form.multiple)
                Toggle("Hide the results until it ends", isOn: form.hidesResults)
                Button("Remove Poll", role: .destructive) { poll = nil }
            } header: { Text("Poll") } footer: {
                if let problem = form.wrappedValue.problem(limits) { Text(problem) } else if old != nil {
                    Text("Changing the choices, or how many people can pick, erases the votes so far.")
                }
            }
            .onAppear { if old == nil, form.wrappedValue.choices.allSatisfy(\.text.isEmpty) { writing = form.wrappedValue.choices.first?.id } }
        }
    }

    private func next(after id: UUID) {
        guard let choices = poll?.choices, let i = choices.firstIndex(where: { $0.id == id }), i + 1 < choices.count else { return }
        writing = choices[i + 1].id
    }

    static func length(_ seconds: Int) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 3600 ? [.minutes] : seconds < 86400 ? [.hours] : [.days]
        return Duration.seconds(seconds).formatted(.units(allowed: units, width: .wide))
    }
}
