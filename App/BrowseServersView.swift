import SwiftUI
import TrendsKit

/// Sources › Browse Servers.
struct BrowseServersRef: Hashable {}

/// Mastodon servers from joinmastodon.org's list (CF) and Trend Cloud's list of others (CK), for finding trends to count or a server to join.
/// No server is contacted until its page is opened.
struct BrowseServersView: View {
    @State private var directory = TrendStore.shared().serverDirectory()
    @State private var loading = false
    @State private var failed = false
    /// "mine" (the word languages, CH), "all", or a language code.
    @State private var language = "mine"
    @State private var filter = ServerDirectory.Filter()
    @State private var showsMore = false
    private let mine = TrendStore.languages ?? WordCounter.deviceLanguages()

    private var languages: Set<String> { language == "mine" ? mine : language == "all" ? [] : [language] }
    private var full: ServerDirectory.Filter { var f = filter; f.languages = languages; return f }

    var body: some View {
        List {
            if let directory { content(directory) } else if loading {
                ProgressView("Loading the server list…").frame(maxWidth: .infinity)
            }
            if failed {
                Section {
                    Text(directory == nil ? "Couldn't load the server list from joinmastodon.org." : "Couldn't update the server list. This is the last one saved.")
                        .foregroundStyle(.secondary)
                    Button("Try Again") { Task { await load() } }.disabled(loading)
                }
            }
        }
        .navigationTitle("Browse Servers")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .searchable(text: $filter.search, prompt: "Name, topic or description")
        .task { if directory?.isDue() ?? true { await load() } }
    }

    @ViewBuilder private func content(_ directory: ServerDirectory) -> some View {
        let found = directory.matching(full)
        // Servers the search finds that the other filters leave out.
        let hidden = full.search.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : directory.matching(full.searchOnly).count - found.count
        Section {
            Picker("Language", selection: $language) {
                Text(mine.sorted().map(Languages.name).joined(separator: ", ")).tag("mine")
                Text("All languages").tag("all")
                Divider()
                ForEach(directory.languages.filter { mine != [$0] }.sorted { Languages.name($0) < Languages.name($1) }, id: \.self) {
                    Text(Languages.name($0)).tag($0)
                }
            }
            Picker("Topic", selection: $filter.topic) {
                Text("Any").tag(String?.none)
                ForEach(directory.topics, id: \.self) { Text(DirectoryServer.topicName($0)).tag(String?.some($0)) }
            }
            Picker("Size", selection: $filter.size) {
                Text("Any").tag(DirectoryServer.Size?.none)
                ForEach(DirectoryServer.Size.allCases) { Text($0.title).tag(DirectoryServer.Size?.some($0)) }
            }
            DisclosureGroup("More filters", isExpanded: $showsMore) {
                Picker("Region", selection: $filter.region) {
                    Text("Any").tag(String?.none)
                    ForEach(directory.regions, id: \.self) { Text(DirectoryServer.regionName($0)).tag(String?.some($0)) }
                }
                Picker("New accounts", selection: $filter.openSignUp) {
                    Text("Any").tag(Bool?.none)
                    Text("Join right away").tag(Bool?.some(true))
                    Text("Need approval").tag(Bool?.some(false))
                }
            }
        }
        .pickerStyle(.menu)
        let picks = directory.suggestions(languages: languages)
        if filter == ServerDirectory.Filter(), !picks.isEmpty {
            Section {
                ForEach(picks, id: \.server.host) { pick in
                    NavigationLink(value: pick.server) { ServerRow(server: pick.server, note: pick.reason) }
                }
            } header: {
                Text("Suggested for trend ranking")
            } footer: {
                Text("Servers whose hashtags and headlines add variety to the cloud.")
            }
        }
        Section {
            if found.isEmpty {
                Text("No servers match.").foregroundStyle(.secondary)
                if hidden == 0 { Button("Clear Filters") { filter = .init(); language = "all" } }
            }
            ForEach(found) { server in
                NavigationLink(value: server) { ServerRow(server: server) }
            }
            if hidden > 0 {
                Button("Show \(hidden) More in Other Languages or Filters") { filter = filter.searchOnly; language = "all" }
            }
        } header: {
            Text(found.count == 1 ? "1 server" : "\(found.count) servers, largest first")
        } footer: {
            Text("The list comes from joinmastodon.org, FediDB (fedidb.com) and the servers' own descriptions, \(directory.date.formatted(date: .abbreviated, time: .omitted)).")
        }
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let new = try await ServerDirectory.fetch(previous: directory)
            guard !new.servers.isEmpty else { failed = true; return }
            _ = try? TrendStore.shared().save(new)
            directory = new
            failed = false
        } catch { if !Task.isCancelled { failed = true } }
    }
}

/// Name, description, and one line of facts.
private struct ServerRow: View {
    let server: DirectoryServer
    var note: String?
    private var added: Bool { TrendStore.servers.contains(server.host) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(server.host).font(.headline)
                if added { Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary).accessibilityLabel("In your sources") }
            }
            let about = note ?? (server.about.isEmpty ? server.title ?? "" : server.about).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !about.isEmpty { Text(about).font(.subheadline).lineLimit(2) }
            Text((["\(server.monthlyActive.formatted()) active a month"] + server.topics.prefix(2).map(DirectoryServer.topicName)).joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One server (CG): what it is, how to join, its trends right now, and its local timeline to look around in.
struct ServerPage: View {
    let server: DirectoryServer
    @State private var trends: ServerTrends?
    @State private var added: Bool
    @State private var blocks = TrendStore.shared().serverBlocks()
    private let casing = TrendStore.shared().casing()

    init(server: DirectoryServer) {
        self.server = server
        _added = State(initialValue: TrendStore.servers.contains(server.host))
    }

    var body: some View {
        List {
            Section {
                if let picture = server.picture.flatMap(URL.init) {
                    AsyncImage(url: picture) { $0.resizable().scaledToFit() } placeholder: { Color.clear.frame(height: 1) }
                        .frame(maxWidth: .infinity, maxHeight: 180)
                        .accessibilityHidden(true)
                }
                if !server.about.isEmpty { Text(server.about).textSelection(.enabled) }
                if !server.listed {
                    Label("This server is not on the joinmastodon.org list of servers that have promised to moderate, make backups and give notice before closing.",
                          systemImage: "info.circle")
                        .font(.subheadline)
                }
                ForEach(blockLines, id: \.self) { line in
                    Label(line, systemImage: "hand.raised").font(.subheadline)
                }
                if !silent.isEmpty {
                    Text("\(silent.formatted(.list(type: .and))) \(silent.count == 1 ? "doesn't" : "don't") publish which servers \(silent.count == 1 ? "it blocks" : "they block").")
                        .font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent("Active in a month", value: server.monthlyActive.formatted())
                LabeledContent("Accounts", value: server.accounts.formatted())
                if !server.languages.isEmpty { LabeledContent("Language", value: server.languages.map(Languages.name).joined(separator: ", ")) }
                if !server.topics.isEmpty { LabeledContent("Topic", value: server.topics.map(DirectoryServer.topicName).joined(separator: ", ")) }
                if !server.region.isEmpty { LabeledContent("Region", value: DirectoryServer.regionName(server.region)) }
                LabeledContent("New accounts", value: server.closed ? "Closed, or by invitation" : server.approval ? "Need approval" : "Join right away")
            }
            Section {
                NavigationLink(value: FeedRef(host: server.host)) { Label("Local timeline", systemImage: "person.3") }
                if let site = URL(string: "https://\(server.host)/about") {
                    Link(destination: site) { Label("Rules and sign-up on its website", systemImage: "safari") }
                }
            } header: {
                Text("Look around")
            } footer: {
                Text("You can read a server's local timeline here for as long as you like before choosing one to join.")
            }
            Section {
                if added {
                    Label("In your sources", systemImage: "checkmark.circle.fill")
                } else if trends?.answer == .shared {
                    Button { add() } label: { Label("Add to Sources", systemImage: "plus.circle") }
                } else if let trends {
                    Text(problem(trends.answer)).foregroundStyle(.secondary)
                    if trends.answer == .unreachable { Button("Try Again") { Task { await load() } } }
                } else {
                    ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Loading trends")
                }
            } footer: {
                if !added, trends?.answer == .shared { Text("Its trends are then counted in the cloud.") }
            }
            if let trends, !trends.tags.isEmpty {
                Section("Trending hashtags") {
                    ForEach(trends.tags, id: \.name) { tag in
                        LabeledContent("#" + casing.display(tag.name, fallback: tag.name), value: accounts(tag.history))
                            .accessibilityElement(children: .combine)
                    }
                }
            }
            if let trends, trends.answer == .shared {
                Section("Trending headlines") {
                    if trends.links.isEmpty { Text("This server doesn't share any headlines now.").foregroundStyle(.secondary) }
                    ForEach(trends.links, id: \.url) { link in
                        if let url = URL(string: link.url) {
                            Link(destination: url) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(link.title).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                                    Text([link.providerName.flatMap { $0.isEmpty ? nil : $0 } ?? url.host() ?? "", accounts(link.history)].joined(separator: " · "))
                                        .font(.caption).foregroundStyle(Color.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(server.host)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { if trends == nil { await load() } }
        .task { await loadBlocks() }
    }

    /// The Mastodon servers that are counted now: their block lists say something about this one.
    private var sources: [String] {
        TrendStore.enabledServers.filter { $0 != server.host && (TrendStore.serverPlatforms[$0] ?? .mastodon) == .mastodon }
    }
    private var blockLines: [String] {
        let own = sources.compactMap { source in blocks.block(of: server.host, by: source).map { ServerBlocks.line(source, $0) } }
        // From the monthly list, unless the source itself answered.
        let others = (server.blockedBy ?? [:]).filter { blocks.lists[$0.key]?.blocks == nil || !sources.contains($0.key) }
        return own + others.sorted { $0.key < $1.key }.map { ServerBlocks.line($0.key, $0.value) }
    }
    private var silent: [String] { sources.filter { blocks.lists[$0].map { $0.blocks == nil } ?? false } }

    /// Each source's block list, once a week.
    private func loadBlocks() async {
        let due = sources.filter { blocks.isDue($0) }
        guard !due.isEmpty else { return }
        await withTaskGroup(of: (String, ServerBlocks.List?).self) { group in
            for source in due {
                let client = AccountStore.shared.client(host: source, account: nil)
                group.addTask { (source, await ServerBlocks.read(client)) }
            }
            for await (source, list) in group { if let list { blocks.lists[source] = list } }
        }
        if !Task.isCancelled { _ = try? TrendStore.shared().save(blocks) }
    }

    private func accounts(_ history: [TrendDay]) -> String {
        let n = ServerTrends.recentAccounts(history)
        return "\(n.formatted()) account\(n == 1 ? "" : "s") in 2 days"
    }

    private func problem(_ answer: ServerTrends.Answer) -> String {
        switch answer {
        case .shared: ""
        case .none: "\(server.host) doesn't share any trending hashtags now, so it can't be added."
        case .login: "\(server.host) doesn't share its trends without a login, so it can't be added."
        case .unreachable: "Couldn't load trends from \(server.host)."
        }
    }

    private func load() async {
        trends = nil
        let new = await ServerTrends.read(server.host)
        if !Task.isCancelled { trends = new }
    }

    private func add() {
        if !TrendStore.servers.contains(server.host) { TrendStore.servers += [server.host] }
        added = true
        AccessibilityNotification.Announcement("Added \(server.host) to your sources").post()
    }
}
