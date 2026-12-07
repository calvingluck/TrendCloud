import SwiftUI
import TrendsKit

/// The page a word opens (decision AK): the details line, Open in, headlines and posts.
struct WordDetailView: View {
    let item: TrendSnapshot.Item
    var servers: [String]
    var onHide: (TrendSnapshot.Item) -> Void

    @State private var posts: [ListedPost]? = nil
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    private let speech = CloudSpeech()

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(CloudText.drawn(item))
                        .font(.title.weight(.semibold))
                        .foregroundStyle(CloudColors.color(item.direction))
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                // One stop, read first: the details line (AD).
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(speech.details(item, posts: posts?.count))
                .accessibilityAddTraits(.isHeader)

                if item.kind == .hashtag, let url = tagURL {
                    Button("Open in Browser") { openURL(url) }
                        .accessibilityInputLabels(["Open", "Open in Browser"])
                }
            }

            if !item.headlines.isEmpty {
                Section("Headlines (\(item.headlines.count))") {
                    ForEach(item.headlines, id: \.self) { headline in
                        Button {
                            if let url = URL(string: headline.url) { openURL(url) }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(headline.title).foregroundStyle(.primary)
                                Text(byline(headline)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)   // text colors, not the tint
                    }
                }
            }

            if item.kind == .hashtag {
                Section(posts.map { "Posts (\($0.count))" } ?? "Posts") {
                    if let posts {
                        if posts.isEmpty {
                            Text("No posts to show.").foregroundStyle(.secondary)
                        }
                        ForEach(posts) { post in
                            Button {
                                if let s = post.status.url, let url = URL(string: s) { openURL(url) }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(post.author) · \(post.status.createdAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(post.status.previewText)
                                        .foregroundStyle(.primary)
                                        .lineLimit(6)
                                    if let note = post.status.mediaNote {
                                        Label(note, systemImage: "photo.on.rectangle")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Menu("Copy", systemImage: "doc.on.doc") { copyButtons(post) }
                            }
                            .accessibilityActions { copyButtons(post) }
                        }
                    } else {
                        ProgressView()
                    }
                }
            }
        }
        .navigationTitle(item.shown)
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
            guard item.kind == .hashtag, posts == nil else { return }
            posts = await WordPosts.load(hashtag: item.key, servers: servers, counter: WordCounter())
        }
    }

    /// "1,366 accounts on 4 servers · rising fast"
    private var summary: String {
        var s = "\(item.accounts.formatted()) \(item.accounts == 1 ? "account" : "accounts") on \(item.servers) \(item.servers == 1 ? "server" : "servers")"
        switch item.direction {
        case .rising: s += " · rising fast"
        case .falling: s += " · falling"
        case .steady: break
        }
        return s
    }

    private func byline(_ headline: TrendSnapshot.Headline) -> String {
        guard let published = headline.published else { return headline.source }
        return headline.source + " · " + published.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    }

    /// The hashtag's page on the first server (until the "Open in" chooser exists).
    private var tagURL: URL? {
        guard let host = servers.first else { return nil }
        return URL(string: "https://\(host)/tags/\(item.key)")
    }

    /// Copy → "Copy Text", "Copy Link to Post", "Copy Link to Profile" (user, 2026-12-06).
    @ViewBuilder private func copyButtons(_ post: ListedPost) -> some View {
        Button("Copy Text") { copy(post.status.previewText) }
        if let link = post.status.url { Button("Copy Link to Post") { copy(link) } }
        if let profile = post.status.account.url { Button("Copy Link to Profile") { copy(profile) } }
    }

    private func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
