import SwiftUI
import TrendsKit

/// A post to open on its own page: where it was read, and its ID there.
nonisolated struct PostRef: Codable, Hashable, Sendable {
    var host: String
    var id: String
    /// The account it was read with, so followers-only posts open too.
    var account: String?
}

/// Posts already on screen somewhere, so their page shows at once while it loads the thread.
enum PostCache {
    private static var posts: [PostRef: ListedPost] = [:]
    static subscript(ref: PostRef) -> ListedPost? { posts[ref] }
    /// `ref`: where the page reads the post, when that isn't the server it was found on.
    static func keep(_ post: ListedPost, as ref: PostRef? = nil) -> PostRef {
        let ref = ref ?? PostRef(host: post.server, id: post.status.id, account: post.account)
        if posts.count > 200 { posts.removeAll() }
        posts[ref] = post
        return ref
    }
}

/// Opens a post's page (BK): a page on iPhone and iPad, a window on the Mac.
nonisolated struct OpenPostAction: Sendable {
    var open: @MainActor @Sendable (PostRef) -> Void = { _ in }
    @MainActor func callAsFunction(_ post: ListedPost, as ref: PostRef? = nil) { open(PostCache.keep(post, as: ref)) }
}

/// A hashtag tapped in a post, and the server the post was read from.
nonisolated struct TagRef: Hashable, Sendable {
    var name: String
    var host: String
}

/// Opens a hashtag's page in Trend Cloud.
nonisolated struct OpenTagAction: Sendable {
    var open: @MainActor @Sendable (TagRef) -> Void = { _ in }
}

/// A hashtag's page from a post: the cloud's entry when it has one, else its posts alone.
struct HashtagPage: View {
    let tag: TagRef
    @Environment(AppModel.self) private var model
    var onHide: ((TrendSnapshot.Item) -> Void)?

    var body: some View {
        let key = tag.name.lowercased()
        let known = ((model.snapshot?.items ?? []) + (model.snapshot?.week ?? [])).first { $0.kind == .hashtag && $0.key == key }
        let servers = model.snapshot?.servers ?? TrendStore.enabledServers
        // The post's server too: it surely knows the hashtag.
        WordDetailView(item: known ?? TrendSnapshot.Item(key: key, kind: .hashtag, name: tag.name, score: 0, accounts: 0, servers: 0),
                       servers: servers.contains(tag.host) ? servers : servers + [tag.host]) { item in
            if let onHide { onHide(item) } else { model.hide(item) }
        }
    }
}

/// Hashtags in a post's text open their page in Trend Cloud; other links as usual.
private struct HashtagLinks: ViewModifier {
    let host: String
    @Environment(\.openTag) private var openTag

    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            guard let name = Status.hashtag(in: url) else { return .systemAction }
            openTag.open(TagRef(name: name, host: host))
            return .handled
        })
    }
}

extension View {
    func opensHashtags(host: String) -> some View { modifier(HashtagLinks(host: host)) }

    /// A post's text area: a tap opens the post, a tap on a link in it opens the link. (In a button,
    /// links can't be tapped.) VoiceOver: one button.
    func opensOnTap(_ open: @escaping () -> Void) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, open)
    }
}

extension EnvironmentValues {
    @Entry var openTag = OpenTagAction()
    @Entry var openPost = OpenPostAction()
}

/// A post in a feed or thread. Content warnings are folded behind their text and sensitive images
/// covered until tapped (BN). Tapping the post opens its page.
struct PostRow: View {
    let post: ListedPost
    /// The post page's own post: larger, full text with links, not a button.
    var full = false
    /// Where the reader's server filters are checked: "home", "public" or "thread".
    var context = "thread"
    /// Who boosted it, in a home feed.
    var boostedBy: String?
    @State private var revealed = false
    @Environment(\.openPost) private var openPost

    private var status: Status { post.status }
    /// The content warning, or the names of the reader's own filters it matches.
    private var warning: String {
        if !status.spoilerText.isEmpty { return status.spoilerText }
        let filters = status.warnings(in: context)
        return filters.isEmpty ? "" : "Filtered: " + filters.joined(separator: ", ")
    }
    private var warned: Bool { !warning.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if full {
                header
                if warned { Text(warning).font(.headline); warningButton }
                if !warned || revealed {
                    Text(status.richText).font(.title3).textSelection(.enabled)
                        .opensHashtags(host: post.server)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    header
                    if warned { Text(warning).font(.headline) }
                    if !warned || revealed { Text(status.richText).lineLimit(12).opensHashtags(host: post.server) }
                }
                .opensOnTap { openPost(post) }
                if warned { warningButton }
            }
            if !warned || revealed { attachments }
            if !full, status.replies + status.boosts + status.favorites > 0 { counts }
        }
        .contextMenu { PostMenuItems(post: post) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let boostedBy {
                Label("Boosted by \(boostedBy)", systemImage: "arrow.2.squarepath")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 8) {
                AsyncImage(url: status.account.avatar.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: {
                    Rectangle().fill(.quaternary)
                }
                .frame(width: full ? 48 : 36, height: full ? 48 : 36)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(status.account.name).font(.subheadline.weight(.semibold))
                    Text(full ? post.author : "\(post.author) · \(status.createdAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if status.isReply {
                Label(CloudSpeech.replyLine(post.repliedTo), systemImage: "arrowshape.turn.up.left")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityLabel(CloudSpeech.spokenReplyLine(post.repliedTo))
            }
        }
    }

    private var warningButton: some View {
        Button(revealed ? "Hide post" : "Show post") { revealed.toggle() }
            .buttonStyle(.bordered)
            .font(.subheadline)
            .accessibilityHint("Content warning: \(warning)")
    }

    @ViewBuilder private var attachments: some View {
        if !status.images.isEmpty {
            if status.sensitive && !revealed {
                let n = status.images.count
                Button { revealed = true } label: {
                    Label(n == 1 ? "Show sensitive photo" : "Show \(n) sensitive photos", systemImage: "eye.slash")
                        .frame(maxWidth: 560, minHeight: 120)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            } else {
                PostImages(images: status.images, outlineMissingAlt: TrendStore.outlinesMissingAlt(post.source))
            }
        }
        if let note = status.otherMediaNote {
            Label(note, systemImage: "photo.on.rectangle").font(.caption).foregroundStyle(.secondary)
        }
        if status.isQuote {
            VStack(alignment: .leading, spacing: 3) {
                Label(CloudSpeech.quoteLine(post.quoted), systemImage: "quote.opening")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityLabel(CloudSpeech.spokenQuoteLine(post.quoted))
                if let text = status.quote?.quotedRichText ?? status.quote?.quotedText.map({ AttributedString($0) }), !text.characters.isEmpty {
                    Text(text).opensHashtags(host: post.server).font(.subheadline).lineLimit(full ? nil : 4)
                }
            }
            .padding(8)
            .frame(maxWidth: 560, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
        }
        if let poll = status.poll {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(poll.options.enumerated()), id: \.offset) { _, option in
                    LabeledContent(option.title, value: option.votes.map { $0.formatted() } ?? "")
                }
                Text("\(poll.votes.formatted()) \(poll.votes == 1 ? "vote" : "votes")\(poll.expired ? " · Poll ended" : "")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .frame(maxWidth: 560)
        }
        if let card = status.card, !card.title.isEmpty, let url = URL(string: card.url), ["https", "http"].contains(url.scheme) {
            Link(destination: url) {
                Label(card.title, systemImage: "link").font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
            }
            .buttonStyle(.borderless)
        }
    }

    /// "2 replies · 1 boost · 5 favorites", without zeros.
    private var counts: some View {
        Text(Self.countsLine(status)).font(.caption).foregroundStyle(.secondary)
    }

    static func countsLine(_ s: Status) -> String {
        [(s.replies, "reply", "replies"), (s.boosts, "boost", "boosts"), (s.favorites, "favorite", "favorites")]
            .filter { $0.0 > 0 }.map { "\($0.0.formatted()) \($0.0 == 1 ? $0.1 : $0.2)" }.joined(separator: " · ")
    }
}

/// The "…" menu of a post. Profile comes later.
struct PostMenuItems: View {
    let post: ListedPost
    @Environment(\.openURL) private var openURL

    @Environment(PostActions.self) private var actions: PostActions?

    private var link: URL? { post.status.url.flatMap(URL.init) }

    var body: some View {
        if let actions { FollowItems(post: post, actions: actions) }
        if let link {
            ShareLink("Share Link", item: link)
            Button("Copy Link", systemImage: "link") { Pasteboard.copy(link.absoluteString) }
        }
        Button("Copy Text", systemImage: "doc.on.doc") { Pasteboard.copy(post.status.previewText) }
        if let profile = post.status.account.url {
            Button("Copy Link to Profile", systemImage: "person.crop.circle") { Pasteboard.copy(profile) }
        }
        if let link {
            Menu("Open in", systemImage: "arrow.up.forward.app") {
                ForEach(OpenApp.installed(for: post.source)) { app in
                    Button(app.name) {
                        OpenInModifier.open(OpenRequest(source: post.source, target: .post(link)), in: app, with: openURL)
                    }
                }
            }
        }
        if let actions { SafetyItems(post: post, actions: actions) }
    }
}

enum Pasteboard {
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
