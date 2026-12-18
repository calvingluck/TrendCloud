import SwiftUI
import TrendsKit
#if os(macOS)
import ServiceManagement
#endif

private let group = UserDefaults(suiteName: TrendStore.appGroup)

/// Settings (decision AS): one scrolling page with section headings; only lists get their own page
/// (Add a server, Languages, Hidden words). A sheet from the gear on iPhone and iPad, the Settings
/// window on the Mac. Changes that affect the words refresh the trends when Settings closes.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var servers = TrendStore.servers
    @State private var disabled = TrendStore.disabledServers
    @AppStorage("guessCapitals", store: group) private var guessCapitals = true
    @AppStorage("cloudStyle", store: group) private var cloudStyle: CloudLayoutEngine.Style = .ranked
    @AppStorage("includeReplies", store: group) private var includeReplies = false
    @AppStorage("includeQuotes", store: group) private var includeQuotes = false
    @AppStorage("listNonIndexable", store: group) private var listNonIndexable = false
    @AppStorage(TrendStore.missingAltKey(.mastodon), store: group) private var outlineFediverse = false
    @AppStorage(TrendStore.missingAltKey(.bluesky), store: group) private var outlineBluesky = false
    @State private var openFediverse = OpenApp.chosen(for: .mastodon)
    #if os(macOS)
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    #endif

    var body: some View {
        NavigationStack {
            Form {
                sources
                Section {
                    NavigationLink {
                        LanguagesView()
                    } label: {
                        LabeledContent("Languages", value: Languages.summary(TrendStore.languages))
                    }
                    Toggle("Guess hashtag capitals", isOn: $guessCapitals)
                } header: {
                    Text("Words")
                } footer: {
                    Text("For hashtags nobody writes with capitals, Trend Cloud guesses where the words start, so #silentsunday shows as #SilentSunday and screen readers say it right.")
                }

                Section("Cloud") {
                    Picker("Style", selection: $cloudStyle) {
                        Text("Ranked").tag(CloudLayoutEngine.Style.ranked)
                        Text("Centered").tag(CloudLayoutEngine.Style.centered)
                    }
                }

                Section {
                    Toggle("Include replies", isOn: $includeReplies)
                    Toggle("Include quote posts", isOn: $includeQuotes)
                    Toggle("List posts from accounts that opted out of search", isOn: $listNonIndexable)
                } header: {
                    Text("Posts")
                } footer: {
                    Text("Words from accounts that opted out of search are always counted; their posts are listed only when this is on.")
                }

                Section {
                    Toggle(SourceKind.mastodon.displayName, isOn: $outlineFediverse)
                    Toggle(SourceKind.bluesky.displayName, isOn: $outlineBluesky)
                } header: {
                    Text("Red outline for missing alt text")
                }

                Section {
                    Picker("Fediverse posts", selection: $openFediverse) {
                        Text("Ask").tag(OpenApp?.none)
                        ForEach(OpenApp.installed(for: .mastodon)) { Text($0.name).tag(OpenApp?.some($0)) }
                    }
                    .onChange(of: openFediverse) { _, app in OpenApp.choose(app, for: .mastodon) }
                } header: {
                    Text("Open in")
                } footer: {
                    Text("Headlines always open in the browser.")
                }

                Section("Hidden words") {
                    NavigationLink {
                        HiddenWordsView()
                    } label: {
                        LabeledContent("Hidden words", value: model.hidden.count.formatted())
                    }
                }

                #if os(macOS)
                Section("Mac") {
                    Toggle("Open at login", isOn: $openAtLogin)
                        .onChange(of: openAtLogin) { _, on in
                            do {
                                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            } catch {
                                openAtLogin = SMAppService.mainApp.status == .enabled
                            }
                        }
                }
                #endif
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            #endif
        }
        .onDisappear { Task { await model.refreshIfSettingsChanged() } }
    }

    private var sources: some View {
        Section {
            ForEach(servers, id: \.self) { host in
                Toggle(host, isOn: Binding(
                    get: { !disabled.contains(host) },
                    set: { on in
                        if on { disabled.remove(host) } else { disabled.insert(host) }
                        TrendStore.disabledServers = disabled
                    }))
                .disabled(!disabled.contains(host) && servers.count - disabled.count <= 1)   // keep one on
            }
            .onDelete { offsets in
                let removed = offsets.map { servers[$0] }
                servers.remove(atOffsets: offsets)
                disabled.subtract(removed)
                TrendStore.servers = servers
                TrendStore.disabledServers = disabled
            }
            .deleteDisabled(servers.count <= 1)
            NavigationLink(CloudSpeech.addServer + "…") {
                AddServerView { host in
                    guard !servers.contains(host) else { return }
                    servers.append(host)
                    TrendStore.servers = servers
                }
            }
        } header: {
            Text("Sources")
        } footer: {
            Text("Trends are merged from the servers that are on.")
        }
    }
}

/// Word languages: the device's language by default, or a chosen set.
enum Languages {
    /// Languages the word rules and capital guesses support well.
    static let offered = ["en", "de", "fr", "es", "it", "pt"]

    static func name(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    static func summary(_ chosen: Set<String>?) -> String {
        guard let chosen else { return "Device language" }
        return chosen.sorted().map(name).joined(separator: ", ")
    }
}

struct LanguagesView: View {
    @State private var chosen = TrendStore.languages

    var body: some View {
        Form {
            Section {
                Toggle("Use the device's language", isOn: Binding(
                    get: { chosen == nil },
                    set: { chosen = $0 ? nil : WordCounter.deviceLanguages(); TrendStore.languages = chosen }))
            } footer: {
                Text("Words are counted from posts in these languages. Hashtags come from every language.")
            }
            if let current = chosen {
                Section("Languages") {
                    ForEach(Array(Set(Languages.offered).union(current)).sorted(by: { Languages.name($0) < Languages.name($1) }), id: \.self) { code in
                        Toggle(Languages.name(code), isOn: Binding(
                            get: { current.contains(code) },
                            set: { on in
                                var next = current
                                if on { next.insert(code) } else { next.remove(code) }
                                guard !next.isEmpty else { return }   // keep one
                                chosen = next
                                TrendStore.languages = next
                            }))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Languages")
    }
}

/// Hidden words (decision F): swipe or tap Show to bring a word back.
struct HiddenWordsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if model.hidden.isEmpty {
                Text("No hidden words. Hide a word from its page or with a swipe in the list.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.hidden.sorted(), id: \.self) { key in
                HStack {
                    Text(key)
                    Spacer()
                    Button("Show") { model.unhide(key: key) }
                        .accessibilityLabel("Show \(key) again")
                }
            }
            .onDelete { offsets in
                let keys = model.hidden.sorted()
                for i in offsets { model.unhide(key: keys[i]) }
            }
        }
        .navigationTitle("Hidden Words")
    }
}

/// Add a server: runs the feasibility test (one ~200–400 KB check) and adds it if trends are public.
struct AddServerView: View {
    var onAdd: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var checking = false
    @State private var report: FeasibilityReport?

    private var cleaned: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "^https?://", with: "", options: .regularExpression)
            .replacingOccurrences(of: "^@?[^@]*@", with: "", options: .regularExpression)   // @user@host → host
            .split(separator: "/").first.map(String.init) ?? ""
    }

    var body: some View {
        Form {
            Section {
                TextField("Server, like mastodon.social", text: $host)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .onSubmit(check)
                Button(checking ? "Checking…" : "Check server", action: check)
                    .disabled(cleaned.isEmpty || checking)
            } footer: {
                Text("Trend Cloud checks that the server shares its trends without a login. Nothing is posted.")
            }
            if let report {
                Section("Result") {
                    Text(summary(report))
                    if report.tagTrends == true {
                        Button("Add \(report.host)") {
                            onAdd(report.host)
                            dismiss()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(CloudSpeech.addServer)
    }

    private func check() {
        let target = cleaned
        guard !target.isEmpty, !checking else { return }
        checking = true
        report = nil
        Task {
            let result = await FeasibilityTester(counter: TrendStore.counter()).check(target)
            report = result
            checking = false
            AccessibilityNotification.Announcement(summary(result)).post()
        }
    }

    /// NodeInfo software names as people write them.
    static func platform(_ software: String) -> String {
        let names = ["peertube": "PeerTube", "pixelfed": "Pixelfed", "misskey": "Misskey", "sharkey": "Sharkey",
                     "akkoma": "Akkoma", "pleroma": "Pleroma", "gotosocial": "GoToSocial", "friendica": "Friendica",
                     "lemmy": "Lemmy", "mbin": "Mbin", "kbin": "kbin", "hubzilla": "Hubzilla", "iceshrimp": "Iceshrimp",
                     "firefish": "Firefish", "wordpress": "WordPress", "writefreely": "WriteFreely", "bookwyrm": "BookWyrm",
                     "funkwhale": "Funkwhale", "hometown": "Hometown", "snac": "snac"]
        return names[software.lowercased()] ?? software
    }

    private func summary(_ r: FeasibilityReport) -> String {
        guard r.tagTrends == true else {
            if r.software == "unknown" {
                return "Trend Cloud couldn't reach \(r.host), or it isn't a fediverse server. Check the name and try again."
            }
            if r.software != "mastodon" {
                return "\(r.host) runs \(Self.platform(r.software)), which Trend Cloud can't read trends from yet."
            }
            return "\(r.host) doesn't share its trends without a login, so it can't be added."
        }
        var lines = ["\(r.host) shares its trends."]
        switch r.badge {
        case .full: lines.append("Its posts can be read too.")
        case .sampled: lines.append("It's busy, so its posts will be sampled.")
        case .login, .trendsOnly: lines.append("Its posts need a login, so only its trends will be used.")
        }
        if let n = r.monthlyActive { lines.append("\(n.formatted()) active accounts this month.") }
        return lines.joined(separator: " ")
    }
}
