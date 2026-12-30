import SwiftUI
import TrendsKit

@main
struct TrendCloudApp: App {
    @State private var model = AppModel()

    init() {
        #if DEBUG
        // `-includeReplies YES` / `-includeQuotes YES` set the Posts settings (simulator tests).
        if let v = UserDefaults.standard.object(forKey: "includeReplies") as? String { TrendStore.includeReplies = v == "YES" }
        if let v = UserDefaults.standard.object(forKey: "includeQuotes") as? String { TrendStore.includeQuotes = v == "YES" }
        // `-missingAltOutline.mastodon YES` turns the red outline on for one source (AP; off by default).
        for source in SourceKind.allCases {
            if let v = UserDefaults.standard.object(forKey: TrendStore.missingAltKey(source)) as? String {
                TrendStore.setOutlinesMissingAlt(v == "YES", for: source)
            }
        }
        #endif
        FeedPositions.shared.start()
        AccountStore.shared.endOldLogins()
        Alerts.shared.launch()
        #if os(iOS)
        WatchLink.shared.activate()
        #endif
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environment(model)
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])   // a widget link reuses this window
        }
        #if os(macOS)
        .commands { PostCommands(); TextSizeCommands() }
        #else
        .backgroundTask(.appRefresh(Alerts.task)) { await Alerts.shared.background() }
        #endif
        #if os(macOS)
        // Each post in its own window (BK).
        WindowGroup("Post", for: PostRef.self) { $ref in
            if let ref { PostWindow(ref: ref).environment(model) }
        }
        .defaultSize(width: 560, height: 700)
        .handlesExternalEvents(matching: [])   // widget links go to the main window
        Settings {
            SettingsView()
                .environment(model)
                .followsTextSize()
                .frame(minWidth: 460, minHeight: 560)
        }
        #endif
    }
}

#if os(macOS)
/// A post's window; posts opened from it get their own.
private struct PostWindow: View {
    let ref: PostRef
    @Environment(\.openWindow) private var openWindow
    @State private var actions = PostActions()
    /// Hashtags open in the post's window, with Back.
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            PostView(ref: ref)
                .navigationDestination(for: TagRef.self) { HashtagPage(tag: $0) }
                .navigationDestination(for: ImagesRef.self) { ImagesPage(ref: $0) }
                .navigationDestination(for: Person.self) { ProfileView(person: $0) }
                .navigationDestination(for: PeopleRef.self) { PeopleView(ref: $0) }
        }
            .environment(\.openPost, OpenPostAction { openWindow(value: $0) })
            .environment(\.openTag, OpenTagAction { path.append($0) })
        .environment(\.openImages, OpenImagesAction { path.append($0) })
        .environment(\.openPerson, OpenPersonAction { path.append($0) })
        .environment(\.openPeople, OpenPeopleAction { path.append($0) })
            .postActions(actions)
            .followsTextSize()
            .frame(minWidth: 360, minHeight: 300)
    }
}
#endif

/// The main screen: the cloud or the list (decision R), word pages; settings come next.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var path = NavigationPath()
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    /// The word just hidden, for the Undo banner.
    @State private var justHidden: TrendSnapshot.Item?
    /// Cloud or List, kept per device.
    @AppStorage("mainView") private var savedView: MainView = .cloud
    /// Sources is showing instead of the words; kept apart so Cloud or List is still remembered.
    @AppStorage("showsSources") private var showsSources = false
    /// Picked while the list is automatic (large text, few words): kept for this launch only.
    @State private var autoOverride: MainView?
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("cloudStyle", store: UserDefaults(suiteName: TrendStore.appGroup))
    private var cloudStyle: CloudLayoutEngine.Style = .ranked
    @State private var showingSettings = false
    @State private var actions = PostActions()
    /// The Both/Hashtags/Words and time pickers (AH), kept per device; 6 h from the app's own counts (AX).
    @AppStorage("kinds") private var kinds: TrendSnapshot.Kinds = .both
    @AppStorage("windowHours") private var windowHours = 24
    @AppStorage("blockUnreviewedTags", store: UserDefaults(suiteName: TrendStore.appGroup)) private var blocksUnreviewed = false
    private let speech = CloudSpeech()

    /// What the cloud and list show: the picked window and kinds, without hidden words.
    private var shown: TrendSnapshot? { model.visible?.showing(windowHours: windowHours, kinds: kinds) }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if !showsSources, model.visible.map({ !$0.items.isEmpty }) == true { pickers }
                Group {
                    if showsSources {
                        SourcesView()
                    } else if let snapshot = shown, !snapshot.items.isEmpty {
                        if shownView(snapshot) == .list {
                            list(snapshot)
                        } else {
                            cloud(snapshot).padding()
                        }
                    } else if model.refreshing {
                        ProgressView()
                    } else if windowHours == 6, let visible = model.visible, !visible.items.isEmpty, visible.recent == nil {
                        Text(speech.sixHoursNotReady(from: visible.recentFrom))
                            .foregroundStyle(.secondary)
                            .padding()
                    } else if let snapshot = shown, model.visible.map({ !$0.items.isEmpty }) == true {
                        // Nothing of the picked kind in this window.
                        Text(speech.onlyFew(0, windowHours: snapshot.windowHours, kinds: kinds))
                            .foregroundStyle(.secondary)
                            .padding()
                    } else {
                        Text(speech.noTrends(servers: model.snapshot?.servers ?? []))
                            .foregroundStyle(.secondary)
                            .padding()
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .navigationTitle("Trend Cloud")
            .navigationDestination(for: TrendSnapshot.Item.self) { item in
                WordDetailView(item: item, servers: model.snapshot?.servers ?? []) { hide($0) }
            }
            .navigationDestination(for: FeedRef.self) { FeedView(feed: $0) }
            .navigationDestination(for: BrowseServersRef.self) { _ in BrowseServersView() }
            .navigationDestination(for: DirectoryServer.self) { ServerPage(server: $0) }
            .navigationDestination(for: LeftOutRef.self) { _ in LeftOutView().textSizeButtons() }
            .navigationDestination(for: PostRef.self) { PostView(ref: $0) }
            .navigationDestination(for: TagRef.self) { HashtagPage(tag: $0) { hide($0) } }
            .navigationDestination(for: ImagesRef.self) { ImagesPage(ref: $0) }
            .navigationDestination(for: Person.self) { ProfileView(person: $0) }
            .navigationDestination(for: PeopleRef.self) { PeopleView(ref: $0) }
            .navigationDestination(for: AccountRef.self) { AccountPage(ref: $0) }
            .navigationDestination(for: ActivityRef.self) { ActivityView(ref: $0).id($0) }
            .safeAreaInset(edge: .bottom) {
                if let item = justHidden { undoBanner(item) }
            }
            .toolbar {
                ToolbarItem(placement: .principal) { viewPicker }
                if !showsSources { ToolbarItem(placement: .primaryAction) { refreshButton } }
                #if os(iOS)
                ToolbarItem(placement: .topBarLeading) {
                    Button { showingSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                }
                #endif
            }
            .textSizeButtons()
            .sheet(isPresented: $showingSettings) {
                SettingsView().environment(model)
            }
        }
        .onOpenURL { open($0) }
        .environment(\.openPost, openPost)
        .environment(\.openTag, OpenTagAction { path.append($0) })
        .environment(\.openImages, OpenImagesAction { path.append($0) })
        .environment(\.openPerson, OpenPersonAction { path.append($0) })
        .environment(\.openPeople, OpenPeopleAction { path.append($0) })
        .postActions(actions)
        .followsTextSize()
        .task {
            Task { await Alerts.shared.start() }
            if !AccountStore.isDemo { await model.refreshIfDue() }
            #if DEBUG
            // Debug builds: `-openSettings YES` opens Settings (simulator screenshots).
            if UserDefaults.standard.string(forKey: "openSettings") == "YES" { showingSettings = true }
            // Debug builds: `-openWord <rank>` opens that word's page (simulator screenshots).
            if let i = UserDefaults.standard.object(forKey: "openWord") as? Int ?? Int(UserDefaults.standard.string(forKey: "openWord") ?? ""),
               let items = shown?.top(40), items.indices.contains(i) {
                path.append(items[i])
            }
            // Debug builds: `-openFeed journa.host` opens that server's local timeline,
            // `-openPost journa.host/123` a post (simulator screenshots).
            if let host = UserDefaults.standard.string(forKey: "openFeed") { path.append(FeedRef(host: host)) }
            // `-openHome anna@demo.example` an account's home feed (with `-demo YES`: DemoServer).
            if let account = UserDefaults.standard.string(forKey: "openHome"), let host = account.split(separator: "@").last {
                path.append(FeedRef(host: String(host), account: account))
            }
            // `-openAccount anna@demo.example` an account's page, with `-openActivity notifications` one of its feeds.
            if let account = AccountStore.shared.accounts.first(where: { $0.id == UserDefaults.standard.string(forKey: "openAccount") }) {
                path.append(AccountRef(id: account.id))
                if let kind = UserDefaults.standard.string(forKey: "openActivity").flatMap(ActivityRef.Kind.init) { path.append(ActivityRef(account: account, kind: kind)) }
            }
            if let post = UserDefaults.standard.string(forKey: "openPost")?.split(separator: "/"), post.count == 2 {
                openPost.open(PostRef(host: String(post[0]), id: String(post[1])))
            }
            // `-openPerson gluck.cc/@dana@far.example` a profile as that server shows it.
            if let who = UserDefaults.standard.string(forKey: "openPerson")?.split(separator: "/"), who.count == 2 {
                path.append(Person(server: String(who[0]), handle: String(who[1])))
            }
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refreshIfDue() }; Task { await Alerts.shared.start() } }
            #if os(iOS)
            if phase == .background { Task { await Alerts.shared.schedule() } }
            #endif
        }
        .onChange(of: Alerts.shared.opened, initial: true) { _, account in
            if let account { openNotifications(of: account) }
        }
    }

    /// A tapped alert: the account's notifications, over Sources.
    private func openNotifications(of id: String) {
        Alerts.shared.opened = nil
        guard let account = AccountStore.shared.accounts.first(where: { $0.id == id }) else { return }
        showingSettings = false
        showsSources = true
        path = NavigationPath()
        path.append(AccountRef(id: id))
        path.append(ActivityRef(account: account, kind: .notifications))
    }

    /// A widget's link: a word's page over the cloud or list, or the cloud itself.
    private func open(_ link: URL) {
        if let account = Alerts.account(in: link) { return openNotifications(of: account) }
        guard link.scheme == "trendcloud", link.host() == "word" || link.host() == "cloud" else { return }
        showingSettings = false
        showsSources = false
        path = NavigationPath()
        guard let word = TrendSnapshot.Item(link: link) else { return }
        // The widget may show newer trends than the app has loaded.
        let widget = TrendStore.shared().newestSnapshot()
        let known = (model.snapshot?.items ?? []) + (widget?.items ?? [])
        path.append(known.first { $0.id == word.id } ?? word)
    }

    private var openPost: OpenPostAction {
        #if os(macOS)
        OpenPostAction { openWindow(value: $0) }
        #else
        OpenPostAction { path.append($0) }
        #endif
    }

    private var refreshButton: some View {
        Button {
            Task { await model.refresh() }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .disabled(model.refreshing)
    }

    /// Both/Hashtags/Words and 24 hours/7 days, above the cloud (AH).
    private var pickers: some View {
        HStack(spacing: 8) {
            Picker("Show", selection: $kinds) {
                ForEach(TrendSnapshot.Kinds.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Time span", selection: $windowHours) {
                Text("6 h").tag(6).accessibilityLabel("6 hours")
                Text("24 h").tag(24).accessibilityLabel("24 hours")
                Text("7 days").tag(168)
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    /// The Cloud/List switch (AH).
    private var viewPicker: some View {
        Picker("View", selection: Binding(
            get: { showsSources ? .sources : shown.map(shownView) ?? savedView },
            set: { view in
                showsSources = view == .sources
                if view == .sources { return }
                if let snapshot = shown, listIsAutomatic(snapshot) { autoOverride = view } else { savedView = view }
            })) {
            ForEach(MainView.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .fixedSize()
    }

    /// The list comes automatically at accessibility text sizes and with only a few words (R, AG),
    /// unless Cloud is picked then.
    private func shownView(_ snapshot: TrendSnapshot) -> MainView {
        listIsAutomatic(snapshot) ? autoOverride ?? .list : savedView
    }

    private func listIsAutomatic(_ snapshot: TrendSnapshot) -> Bool {
        typeSize.isAccessibilitySize || snapshot.items.count < 10
    }

    private func list(_ snapshot: TrendSnapshot) -> some View {
        TrendListView(items: snapshot.top(40), windowHours: snapshot.windowHours,
                      intro: intro(snapshot), notes: notes(snapshot),
                      onHide: { hide($0) }, onRefresh: { await model.refresh() },
                      onShowWeek: offersWeek(snapshot) ? { windowHours = 168 } : nil, leftOut: leftOut)
    }

    @ViewBuilder private func cloud(_ snapshot: TrendSnapshot) -> some View {
        let items = snapshot.top(40)
        VStack(spacing: 12) {
            CloudView(items: items, intro: intro(snapshot), minFont: 12 * TextSize.shared.scale, maxFont: 36 * TextSize.shared.scale, style: cloudStyle) { path.append($0) }
            ForEach(notes(snapshot), id: \.self) { note in
                Text(note)
                    .font(.app(.footnote))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)   // already in the intro
            }
            if offersWeek(snapshot) {
                Button(CloudSpeech.showSevenDays) { windowHours = 168 }
                    .font(.app(.footnote).weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if leftOut > 0 {
                NavigationLink(CloudSpeech.leftOut(leftOut), value: LeftOutRef())
                    .font(.app(.footnote).weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// How many tags the "Leave out adult and opt-out tags" setting left out of this refresh.
    private var leftOut: Int { blocksUnreviewed && kinds != .words ? model.snapshot?.adultOrOptOut?.count { !MisskeyClient.alwaysLeftOut.contains($0.id) } ?? 0 : 0 }

    /// Thin 24-hour data offers the 7 days (AG: "Show the last 7 days, button.").
    private func offersWeek(_ snapshot: TrendSnapshot) -> Bool {
        snapshot.items.count < 10 && snapshot.windowHours < 168 && model.visible?.week != nil
    }

    private func hide(_ item: TrendSnapshot.Item) {
        model.hide(item)
        withAnimation { justHidden = item }
        AccessibilityNotification.Announcement(speech.hidden(item)).post()
        Task {
            try? await Task.sleep(for: .seconds(8))
            if justHidden == item { withAnimation { justHidden = nil } }
        }
    }

    /// "Hidden. Hashtag Silent Sunday won't appear again. Undo, button." (AF)
    private func undoBanner(_ item: TrendSnapshot.Item) -> some View {
        HStack {
            Text(speech.hidden(item))
                .font(.app(.subheadline))
            Spacer()
            Button("Undo") {
                model.unhide(item)
                withAnimation { justHidden = nil }
            }
            .accessibilityInputLabels(CloudSpeech.undoInput)
            .fontWeight(.semibold)
        }
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
        .accessibilityElement(children: .contain)
    }

    /// The intro VoiceOver reads on arriving (AD), with any thin or old data note first (AG).
    private func intro(_ snapshot: TrendSnapshot) -> String {
        (notes(snapshot) + [speech.intro(windowHours: snapshot.windowHours, asOf: snapshot.date, kinds: kinds)]).joined(separator: " ")
    }

    private func notes(_ snapshot: TrendSnapshot) -> [String] {
        var notes: [String] = []
        if model.offline {
            notes.append(speech.offline(asOf: snapshot.date))
        } else if CloudSpeech.isStale(snapshot.date) {
            notes.append(speech.stale(since: snapshot.date))
        }
        if snapshot.items.count < 10 {
            notes.append(speech.onlyFew(snapshot.items.count, windowHours: snapshot.windowHours, kinds: kinds))
        }
        return notes
    }
}
