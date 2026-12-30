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

    @State private var platforms = TrendStore.serverPlatforms
    @AppStorage(SourceChoice.key) private var loadsFromSource = false
    @AppStorage("blockUnreviewedTags", store: group) private var blockUnreviewedTags = false
    @AppStorage("lemmyOn", store: group) private var lemmyOn = false
    @AppStorage("lemmyServer", store: group) private var lemmyServer = LemmyClient.defaultServer
    @AppStorage("guessCapitals", store: group) private var guessCapitals = true
    @AppStorage("cloudStyle", store: group) private var cloudStyle: CloudLayoutEngine.Style = .ranked
    @AppStorage("includeReplies", store: group) private var includeReplies = false
    @AppStorage("includeQuotes", store: group) private var includeQuotes = false
    @AppStorage(TrendStore.feedKey("replies", home: true), store: group) private var homeReplies = true
    @AppStorage(TrendStore.feedKey("quotes", home: true), store: group) private var homeQuotes = true
    @AppStorage(TrendStore.feedKey("boosts", home: true), store: group) private var homeBoosts = true
    @AppStorage(TrendStore.feedKey("followedTags", home: true), store: group) private var homeFollowedTags = true
    @AppStorage(TrendStore.feedKey("bots", home: true), store: group) private var homeBots = true
    @AppStorage(TrendStore.feedKey("bots", home: false), store: group) private var localBots = true
    @AppStorage(TrendStore.feedKey("replies", home: false), store: group) private var localReplies = true
    @AppStorage(TrendStore.feedKey("quotes", home: false), store: group) private var localQuotes = true
    @AppStorage(TrendStore.feedKey("warnings", home: true), store: group) private var homeWarnings = false
    @AppStorage(TrendStore.feedKey("sensitive", home: true), store: group) private var homeSensitive = false
    @AppStorage(TrendStore.feedKey("muted", home: true), store: group) private var homeMuted = false
    @AppStorage(TrendStore.feedKey("warnings", home: false), store: group) private var localWarnings = false
    @AppStorage(TrendStore.feedKey("sensitive", home: false), store: group) private var localSensitive = false
    @AppStorage(TrendStore.feedKey("muted", home: false), store: group) private var localMuted = false
    @AppStorage("feedOrder", store: group) private var feedOrder: FeedOrder = .newestFirst
    @AppStorage("listNonIndexable", store: group) private var listNonIndexable = false
    @AppStorage(TrendStore.missingAltKey(.mastodon), store: group) private var outlineFediverse = false
    @AppStorage(TrendStore.missingAltKey(.bluesky), store: group) private var outlineBluesky = false
    @State private var openFediverse = OpenApp.setting(for: .mastodon)
    /// Debug builds: `-openHiddenWords YES` (with `-openSettings YES`) opens Hidden words (screenshots).
    @State private var showingHiddenWords = UserDefaults.standard.string(forKey: "openHiddenWords") == "YES"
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

                if !AccountStore.shared.accounts.isEmpty {
                    Section {
                        Picker("Default account", selection: Binding(
                            get: { AccountStore.shared.defaultAccount?.id ?? "" }, set: { AccountStore.shared.defaultID = $0 })) {
                            ForEach(AccountStore.shared.accounts) { Text($0.handle).tag($0.id) }
                        }
                        NavigationLink { HiddenPeopleView() } label: {
                            LabeledContent("Muted and blocked", value: PostStates.shared.hidden.count.formatted())
                        }
                    } header: {
                        Text("Accounts")
                    } footer: {
                        Text("The default account boosts, favorites and follows on servers where you have no account. Press and hold a button to pick another.")
                    }
                }

                if !AccountStore.shared.accounts.isEmpty { AlertSettings() }

                Section {
                    Picker("Order", selection: $feedOrder) {
                        Text("Newest first").tag(FeedOrder.newestFirst)
                        Text("Oldest first").tag(FeedOrder.oldestFirst)
                    }
                } header: {
                    Text("Feeds")
                } footer: {
                    Text("Oldest first continues where you left off, also on your other devices with iCloud. Replies are always below the post they answer, oldest first.")
                }

                Section {
                    Toggle("Replies", isOn: $includeReplies)
                    Toggle("Quote posts", isOn: $includeQuotes)
                    Toggle("Posts from accounts that opted out of search", isOn: $listNonIndexable)
                } header: {
                    Text("Include in Cloud")
                } footer: {
                    Text("For the words in Cloud and List and the posts on their pages. Words from accounts that opted out of search are always counted; their posts are listed only when this is on.")
                }

                Section {
                    Toggle("Boosts", isOn: $homeBoosts)
                    Toggle("Replies", isOn: $homeReplies)
                    Toggle("Quote posts", isOn: $homeQuotes)
                    Toggle("Followed hashtags", isOn: $homeFollowedTags)
                    Toggle("Posts from bots", isOn: $homeBots)
                    reveals($homeWarnings, $homeSensitive, $homeMuted)
                } header: {
                    Text("Include in Home Feeds")
                } footer: {
                    Text("Followed hashtags are posts by people you don't follow, there because of a hashtag you do. " + Self.revealsNote)
                }

                Section {
                    Toggle("Replies", isOn: $localReplies)
                    Toggle("Quote posts", isOn: $localQuotes)
                    Toggle("Posts from bots", isOn: $localBots)
                    reveals($localWarnings, $localSensitive, $localMuted)
                } header: {
                    Text("Include in Local Timelines")
                } footer: {
                    Text("Replies below the post they answer are always shown. " + Self.revealsNote)
                }

                Section {
                    Toggle(SourceKind.mastodon.displayName, isOn: $outlineFediverse)
                    Toggle(SourceKind.bluesky.displayName, isOn: $outlineBluesky)
                } header: {
                    Text("Red outline for missing alt text")
                }

                Section {
                    Picker("Fediverse posts", selection: $openFediverse) {
                        Text("Ask Once").tag("")
                        Text("Ask Always").tag(OpenApp.askAlwaysValue)
                        ForEach(OpenApp.installed(for: .mastodon)) { Text($0.name).tag($0.rawValue) }
                    }
                    .onChange(of: openFediverse) { _, value in OpenApp.setSetting(value, for: .mastodon) }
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

                Section {
                    Toggle("Load automatically from the original server", isOn: $loadsFromSource)
                } header: {
                    Text("Photos and videos your server doesn't have")
                } footer: {
                    Text("Your server deletes its copies of older posts' photos and videos after a while, and can refuse to fetch them again. With this on, Trend Cloud then loads them from the server they were posted on, without asking. Privacy Warning: \(SourceChoice.warning)")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Settings")
            .navigationDestination(isPresented: $showingHiddenWords) { HiddenWordsView() }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            #endif
        }
        .onAppear { platforms = TrendStore.serverPlatforms }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
            if platforms != TrendStore.serverPlatforms { platforms = TrendStore.serverPlatforms }
        }
        .onDisappear { Task { await model.refreshIfSettingsChanged() } }
    }

    /// Reasons a feed covers a post or part of it (user, 2026-12-25).
    @ViewBuilder private func reveals(_ warnings: Binding<Bool>, _ sensitive: Binding<Bool>, _ muted: Binding<Bool>) -> some View {
        Toggle("Posts with a subject / warning", isOn: warnings)
        Toggle("Sensitive images", isOn: sensitive)
        Toggle("Muted words", isOn: muted)
    }
    private static let revealsNote = "Posts with a subject / warning and sensitive images are always listed; when these are off, they're covered until you tap them. Muted words are the filters of your account on its server, which cover posts or leave them out."

    /// The added platforms whose trends nobody reviews.
    private var unreviewed: String {
        [(ServerPlatform.friendica, "Friendica"), (.misskey, "Misskey")].filter { platforms.values.contains($0.0) }.map(\.1).joined(separator: " and ")
    }

    private var sources: some View {
        Section {
            Toggle(isOn: $lemmyOn) {
                VStack(alignment: .leading) {
                    Text("Lemmy")
                    Text("Top posts of the day from \(lemmyServer)").font(.app(.caption)).foregroundStyle(.secondary)
                }
            }
            if lemmyOn {
                TextField("Lemmy server", text: $lemmyServer)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
            }
            if !unreviewed.isEmpty {
                Toggle("Leave out adult and opt-out tags from \(unreviewed) trends", isOn: $blockUnreviewedTags)
                NavigationLink("Tags This Leaves Out") { LeftOutView(linksTags: false) }
            }
        } header: {
            Text("Other sources")
        } footer: {
            Text("Servers are in the Sources view, next to Cloud and List."
                 + (platforms.values.contains(.misskey) ? " Misskey servers count the last 3 hours." : "")
                 + (unreviewed.isEmpty ? "" : " Nobody reviews \(unreviewed) trends."))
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
            ForEach(keys, id: \.self) { key in
                HStack {
                    Text(shown(key))
                        .accessibilityLabel(spoken(key))
                    Spacer()
                    Button("Show") { model.unhide(key: key) }
                        .accessibilityLabel("Show \(spoken(key)) again")
                }
            }
            .onDelete { offsets in
                let keys = keys
                for i in offsets { model.unhide(key: keys[i]) }
            }
        }
        .navigationTitle("Hidden Words")
    }

    /// Sorted as shown, ignoring case and "#".
    private var keys: [String] {
        model.hidden.sorted {
            let a = shown($0).trimmingCharacters(in: ["#"]), b = shown($1).trimmingCharacters(in: ["#"])
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
    }

    /// As drawn when it was hidden ("#SilentSunday", "Chuck Schumer"); older entries show their key.
    private func shown(_ key: String) -> String { model.hiddenName(key) }

    /// "Hashtag Silent Sunday", "Chuck Schumer" (AD).
    private func spoken(_ key: String) -> String {
        let text = shown(key)
        guard text.hasPrefix("#") else { return text }
        let name = String(text.dropFirst())
        return CloudSpeech().label(TrendSnapshot.Item(key: key, kind: .hashtag, name: name, score: 0, accounts: 0, servers: 0))
    }
}

/// Add a server: runs the feasibility test (Mastodon ~200–400 KB; Misskey family trends only, ~2 KB) and adds it if trends are public.
struct AddServerView: View {
    var onAdd: (String, ServerPlatform) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var checking = false
    @State private var report: FeasibilityReport?
    @State private var misskey: MisskeyReport?
    /// A Friendica server's trends.
    @State private var friendica: (host: String, answer: ServerTrends.Answer)?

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
                            onAdd(report.host, .mastodon)
                            dismiss()
                        }
                    }
                }
            }
            if let misskey {
                Section("Result") {
                    Text(summary(misskey))
                    if misskey.trends == .everyone {
                        Button("Add \(misskey.host)") {
                            onAdd(misskey.host, .misskey)
                            dismiss()
                        }
                    }
                }
            }
            if let friendica {
                Section("Result") {
                    Text(summary(friendica))
                    if friendica.answer == .shared {
                        Button("Add \(friendica.host)") {
                            onAdd(friendica.host, .friendica)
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
        misskey = nil
        friendica = nil
        Task {
            // The platform first (decision AT): Misskey and its relatives have their own test.
            let node = try? await MastodonClient(host: target).nodeInfo()
            if node?.software.name.lowercased() == Friendica.software {
                let result = (target, await ServerTrends.read(target).answer)
                friendica = result
                checking = false
                AccessibilityNotification.Announcement(summary(result)).post()
                return
            }
            if let node, MisskeyClient.family.contains(node.software.name.lowercased()) {
                let result = await MisskeyTester().check(target, software: node.software.name, version: node.software.version,
                                                          registrations: "unknown", timelines: false)
                misskey = result
                checking = false
                AccessibilityNotification.Announcement(summary(result)).post()
                return
            }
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

    private func summary(_ r: (host: String, answer: ServerTrends.Answer)) -> String {
        switch r.answer {
        case .shared: "\(r.host) runs Friendica and shares its trending hashtags and headlines. They cover the last 24 hours, so they aren't in the 6-hour view, and nobody reviews them; Settings can leave out adult and opt-out tags."
        case .none: "\(r.host) runs Friendica, but shares no trending hashtags now, so it can't be added."
        case .login: "\(r.host) runs Friendica, but doesn't share its trends without a login, so it can't be added."
        case .unreachable: "\(r.host) runs Friendica, but its trends couldn't be loaded. Try again later."
        }
    }

    private func summary(_ r: MisskeyReport) -> String {
        let name = Self.platform(r.software)
        guard r.trends == .everyone else {
            return "\(r.host) runs \(name), but doesn't share its trends without a login, so it can't be added."
        }
        return "\(r.host) runs \(name) and shares its trending hashtags. They cover the last 3 hours, and nobody reviews them; Settings can leave out adult and opt-out tags."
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
