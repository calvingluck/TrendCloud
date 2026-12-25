import SwiftUI
import TrendsKit

/// The page a word opens (decision AK): the details line, Open in, headlines and posts.
struct WordDetailView: View {
    let item: TrendSnapshot.Item
    var servers: [String]
    var onHide: (TrendSnapshot.Item) -> Void

    @State private var posts: [ListedPost]? = nil
    /// Headlines unfolded, and who shared each (loaded on unfolding).
    @State private var unfolded: Set<String> = []
    @State private var sharers: [String: WordPosts.Sharers] = [:]
    @State private var sharerTries: [String: Int] = [:]
    @Environment(\.openURL) private var openURL
    /// A post or hashtag waiting for the "Open in" choice (first tap asks, decision H).
    @State private var openRequest: OpenRequest?
    /// Re-read when the page appears, so a change in Settings shows.
    @State private var tagApp = OpenApp.current(for: .mastodon)
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPost) private var openPost
    @Environment(PostActions.self) private var actions: PostActions?
    private let speech = CloudSpeech()

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(CloudText.drawn(item))
                        .font(.app(.title).weight(.semibold))
                        .foregroundStyle(CloudColors.color(item.direction))
                    Text(speech.summary(item))
                        .font(.app(.subheadline))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                // One stop, read first: the details line (AD).
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(speech.details(item, posts: posts?.count))
                .accessibilityAddTraits(.isHeader)

                if item.kind == .hashtag, let host = servers.first(where: { (TrendStore.serverPlatforms[$0] ?? .mastodon) == .mastodon }) ?? servers.first {
                    let title = tagApp.map { CloudSpeech.openIn($0.name) } ?? "Open in…"
                    Button(title) { open(OpenRequest(source: .mastodon, target: .tag(item.key, host: host))) }
                        .accessibilityInputLabels(CloudSpeech.openInput + [title])
                }
                if item.kind == .hashtag, let actions {
                    Button("Post with #\(item.name)") { actions.newPost(tag: item.name) }
                }
            }

            let articles = item.headlines.filter { !$0.isLemmy }
            if !articles.isEmpty {
                Section("Headlines (\(articles.count))") {
                    ForEach(articles, id: \.self) { headline in
                        Button {
                            if let url = URL(string: headline.url) { openURL(url) }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(headline.title).foregroundStyle(.primary)
                                Text(byline(headline)).font(.app(.caption)).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)   // text colors, not the tint
                        if headline.accounts > 0 { sharedBy(headline) }
                    }
                }
            }

            // Lemmy posts (AV): title, community, votes and comments; open like other fediverse posts (H).
            let lemmy = item.headlines.filter(\.isLemmy)
            if !lemmy.isEmpty {
                Section("Lemmy (\(lemmy.count))") {
                    ForEach(lemmy, id: \.self) { post in
                        Button {
                            if let url = URL(string: post.url) { open(OpenRequest(source: .mastodon, target: .post(url))) }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(post.title).foregroundStyle(.primary)
                                Text(lemmyLine(post)).font(.app(.caption)).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if item.kind == .hashtag || posts?.isEmpty == false || unlistedNote != nil {
                Section(posts.map { "Posts (\($0.count))" } ?? "Posts") {
                    if let posts {
                        if posts.isEmpty && unlistedNote == nil {
                            Text("No posts to show.").foregroundStyle(.secondary)
                        }
                        ForEach(posts.filter { !PostStates.shared.hides($0) }.map(PostStates.shared.current)) { post in
                            VStack(alignment: .leading, spacing: 4) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(post.author) · \(post.status.createdAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))")
                                        .font(.app(.caption))
                                        .foregroundStyle(.secondary)
                                    if post.status.isReply {
                                        Label(CloudSpeech.replyLine(post.repliedTo), systemImage: "arrowshape.turn.up.left")
                                            .font(.app(.caption))
                                            .foregroundStyle(.secondary)
                                            .accessibilityLabel(CloudSpeech.spokenReplyLine(post.repliedTo))
                                    }
                                    if post.status.isQuote {
                                        Label(CloudSpeech.quoteLine(post.quoted), systemImage: "quote.opening")
                                            .font(.app(.caption))
                                            .foregroundStyle(.secondary)
                                            .accessibilityLabel(CloudSpeech.spokenQuoteLine(post.quoted))
                                    }
                                    Text(post.status.richText)
                                        .opensLinks(of: post)
                                        .foregroundStyle(.primary)
                                        .lineLimit(6)
                                }
                                .opensOnTap { open(post) }
                                .accessibilityActions { copyButtons(post) }
                                if !post.status.images.isEmpty {
                                    PostImages(images: post.status.images, outlineMissingAlt: TrendStore.outlinesMissingAlt(post.source)).padding(.top, 4)
                                }
                                if let note = post.status.otherMediaNote {
                                    Label(note, systemImage: "paperclip")
                                        .font(.app(.caption))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .contextMenu {
                                PostMenuItems(post: post, whole: true)
                            }
                        }
                        if let unlistedNote {
                            Text(unlistedNote).font(.app(.callout)).foregroundStyle(.secondary)
                        }
                    } else {
                        ProgressView()
                    }
                }
            }
        }
        .textSizeButtons()
        .navigationTitle(item.shown)
        .openIn($openRequest)
        .onAppear { tagApp = OpenApp.current(for: .mastodon) }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            Menu {
                Button(CloudSpeech.hide, systemImage: "eye.slash") {
                    onHide(item)
                    dismiss()
                }
                .accessibilityInputLabels(CloudSpeech.hideInput + [CloudSpeech.hide])
                Button("Copy", systemImage: "doc.on.doc") { copy(item.shown) }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
        .task {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "unfoldHeadlines") { unfolded = Set(item.headlines.map(\.url)) }
            #endif
            guard posts == nil else { return }
            // Words from posts (AZ): the sampled posts saved with the last refresh (the Mac, BA).
            guard item.kind == .hashtag else {
                posts = TrendStore.shared().wordPosts(TrendMerger.matchKey(item.key))
                return
            }
            let counter = TrendStore.counter()
            var loaded = await WordPosts.load(hashtag: item.key, servers: servers, platforms: TrendStore.serverPlatforms,
                                              counter: counter)
            // A short list asks the switched-off servers too (BG).
            let fallback = TrendStore.fallbackServers.filter { !servers.contains($0) }
            if loaded.count < TrendStore.shortPostList, !fallback.isEmpty {
                let more = await WordPosts.load(hashtag: item.key, servers: fallback, platforms: TrendStore.serverPlatforms,
                                                counter: counter)
                loaded = WordPosts.filter(loaded + more, counter: counter, skipCheck: false)
            }
            posts = loaded
            #if DEBUG
            // Debug builds: `-openMisskeyFound YES` opens the first post found through a Misskey server.
            if UserDefaults.standard.string(forKey: "openMisskeyFound") == "YES",
               let post = loaded.first(where: { TrendStore.serverPlatforms[$0.server] == .misskey && $0.origin != nil }) {
                print("found on", post.server, "opens", post.status.url ?? "")
                open(post)
            }
            #endif
        }
    }

    /// Counted in recent posts but not listed: their authors opted out of search (words from posts only).
    private var unlistedNote: String? {
        guard item.kind == .word, let accounts = item.postAccounts, let posts else { return nil }
        return CloudSpeech.unlistedPostsNote(accounts: accounts, listed: Set(posts.map(\.author)).count,
                                             capped: posts.count >= PostWords.postsPerWord,
                                             listingOptedOut: TrendStore.listNonIndexable)
    }

    /// "Shared by 42 accounts", folded; unfolding lists up to 10 sharers, each opening their post (AL).
    @ViewBuilder private func sharedBy(_ headline: TrendSnapshot.Headline) -> some View {
        let open = Binding(
            get: { unfolded.contains(headline.url) },
            set: { if $0 { unfolded.insert(headline.url) } else { unfolded.remove(headline.url) } })
        DisclosureGroup(isExpanded: open) {
            if let result = sharers[headline.url] {
                let list = result.posts
                ForEach(list) { post in
                    Button { self.open(post) } label: {
                        HStack {
                            // Wraps rather than cutting the name.
                            Text("\(post.author) \(Text("· " + post.status.createdAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))).foregroundStyle(.secondary))")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        .font(.app(.subheadline))
                    }
                    .buttonStyle(.plain)
                }
                let more = headline.accounts - list.count
                if let problem = result.problem {
                    Text(CloudSpeech.sharersProblem(problem)).font(.app(.subheadline)).foregroundStyle(.secondary)
                    if case .slow = problem {
                        Button("Try Again") {
                            sharers[headline.url] = nil
                            sharerTries[headline.url, default: 0] += 1
                        }
                        .font(.app(.subheadline))
                    }
                } else if more > 0 {
                    Text("and \(more) more").font(.app(.subheadline)).foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
            }
        } label: {
            Text(speech.sharedBy(headline.accounts)).font(.app(.subheadline)).foregroundStyle(.secondary)
        }
        .task(id: "\(open.wrappedValue) \(sharerTries[headline.url] ?? 0)") {
            guard open.wrappedValue, sharers[headline.url] == nil else { return }
            // The servers the link trends on (BF); older snapshots: every Mastodon server in the list.
            let hosts = headline.servers ?? servers.filter { (TrendStore.serverPlatforms[$0] ?? .mastodon) == .mastodon }
            // The switched-off servers (BG) are asked when the others haven't answered within 5 s or
            // list nobody. The first list to arrive is shown at once (a slow server can take 30 s);
            // the rest is cancelled. Without any list, the trending servers' reason is shown.
            let fallback = TrendStore.fallbackServers.filter { !hosts.contains($0) && (TrendStore.serverPlatforms[$0] ?? .mastodon) == .mastodon }
            let url = headline.url
            let result = await withTaskGroup(of: (primary: Bool, result: WordPosts.Sharers?).self) { group in
                group.addTask { (true, await WordPosts.sharers(of: url, servers: hosts, counter: TrendStore.counter())) }
                if !fallback.isEmpty {
                    group.addTask {
                        guard (try? await Task.sleep(for: .seconds(5))) != nil else { return (false, nil) }
                        return (false, await WordPosts.sharers(of: url, servers: fallback, counter: TrendStore.counter()))
                    }
                }
                var first: WordPosts.Sharers?
                for await answer in group {
                    guard let r = answer.result else { continue }
                    if !r.posts.isEmpty { group.cancelAll(); return r }
                    if answer.primary { first = r }
                }
                return first ?? WordPosts.Sharers(posts: [], problem: .notListed)
            }
            if !Task.isCancelled { sharers[headline.url] = result }
        }
    }

    /// "1,366 accounts · rising fast"
    /// "politics@lemmy.world · 895 votes · 125 comments · 3h"
    private func lemmyLine(_ post: TrendSnapshot.Headline) -> String {
        var parts = [post.community ?? "Lemmy"]
        if let v = post.votes { parts.append("\(v.formatted()) \(v == 1 ? "vote" : "votes")") }
        if let c = post.comments { parts.append("\(c.formatted()) \(c == 1 ? "comment" : "comments")") }
        if let p = post.published { parts.append(p.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))) }
        return parts.joined(separator: " · ")
    }

    private func byline(_ headline: TrendSnapshot.Headline) -> String {
        let source = headline.source + (headline.onFriendica == true ? " · on Friendica" : "")
        guard let published = headline.published else { return source }
        return source + " · " + published.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    }

    /// Mastodon posts open on their own page (BQ). One found through a Misskey server is read from the
    /// server it was written on. Posts written on Misskey open in the chosen app until that source is added.
    private func open(_ post: ListedPost) {
        if post.source == .mastodon, (TrendStore.serverPlatforms[post.server] ?? .mastodon) == .mastodon {
            openPost(post)
        } else if post.source == .mastodon, let origin = post.origin {
            openPost(post, as: PostRef(host: origin.host, id: origin.id))
        } else if let url = post.status.url.flatMap(URL.init) {
            open(OpenRequest(source: post.source, target: .post(url)))
        }
    }

    /// Opens in the chosen app, or asks first (decision H).
    private func open(_ request: OpenRequest) {
        if let app = OpenApp.current(for: request.source) {
            OpenInModifier.open(request, in: app, with: openURL)
        } else {
            openRequest = request
        }
        tagApp = OpenApp.current(for: .mastodon)
    }

    /// Copy → "Copy Text", "Copy Link to Post", "Copy Link to Profile" (user, 2026-12-06).
    @ViewBuilder private func copyButtons(_ post: ListedPost) -> some View {
        Button("Copy Text") { copy(post.status.previewText) }
        if let link = post.status.url { Button("Copy Link to Post") { copy(link) } }
        if let profile = post.status.account.url { Button("Copy Link to Profile") { copy(profile) } }
    }

    private func copy(_ text: String) { Pasteboard.copy(text) }
}
