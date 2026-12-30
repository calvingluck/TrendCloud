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

/// Hashtags and people in a text open their page in Trend Cloud; other links as usual.
private struct InnerLinks: ViewModifier {
    let host: String
    let person: (URL) -> Person?
    @Environment(\.openTag) private var openTag
    @Environment(\.openPerson) private var openPerson

    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            if let person = person(url) { openPerson.open(person); return .handled }
            guard let name = Status.hashtag(in: url) else { return .systemAction }
            openTag.open(TagRef(name: name, host: host))
            return .handled
        })
    }
}

extension View {
    /// A post's text.
    func opensLinks(of post: ListedPost) -> some View { modifier(InnerLinks(host: post.server) { post.person(in: $0) }) }
    /// A profile's text, read where `reader` says.
    func opensLinks(seenBy reader: Person) -> some View {
        modifier(InnerLinks(host: reader.server) { link in
            Status.mention(in: link).flatMap { Person(link: $0, server: reader.server, account: reader.account) }
        })
    }

    /// A post's text area: a tap opens the post, a tap on a link in it opens the link. (In a button,
    /// links can't be tapped.) VoiceOver: one button.
    /// `inside`: takes taps on the author's name; a tap area of its own there would reach into the text below.
    func opensOnTap(inside: @escaping (CGPoint) -> Bool = { _ in false }, _ open: @escaping () -> Void) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .named("post")) { if !inside($0) { open() } }
            .coordinateSpace(.named("post"))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, open)
            // Voice Control and Switch Control tap here: the author's name inside opens the profile instead.
            .accessibilityActivationPoint(UnitPoint(x: 0.98, y: 0.98))
    }
}

extension EnvironmentValues {
    @Entry var openTag = OpenTagAction()
    @Entry var openPost = OpenPostAction()
}

extension EnvironmentValues {
    /// What posts show without a tap (Settings, or "Show all posts").
    @Entry var reveals = FeedFilter.Reveals()
}

/// A post in a feed or thread. Texts with a subject / warning are folded behind it and sensitive images
/// covered until tapped (BN), unless `reveals` says otherwise. Tapping the post opens its page.
struct PostRow: View {
    let post: ListedPost
    /// The post page's own post: larger, full text with links, not a button.
    var full = false
    /// Where the reader's server filters are checked: "home", "public" or "thread".
    var context = "thread"
    /// Who boosted it, in a home feed.
    var boostedBy: Account?
    /// The followed hashtags it's in a home feed for, when its author isn't followed (user, 2026-12-24).
    var followedTags: [String] = []
    @State private var revealed = false
    @Environment(\.reveals) private var reveals
    @Environment(\.openPost) private var openPost
    @Environment(\.openPerson) private var openPerson

    /// Where the author's picture and name, and who boosted it, are drawn.
    @State private var nameArea = CGRect.null
    @State private var boosterArea = CGRect.null

    private func opensPerson(at point: CGPoint) -> Bool {
        if let boostedBy, boosterArea.contains(point) { openPerson.open(post.person(boostedBy)); return true }
        guard nameArea.contains(point) else { return false }
        openPerson.open(post.person)
        return true
    }

    private var status: Status { post.status }
    /// The subject / warning, and the names of the reader's own filters that fold it.
    private var warning: String {
        let filters = reveals.muted ? [] : status.warnings(in: context)
        return [status.spoilerText, filters.isEmpty ? "" : "Filtered: " + filters.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: "\n")
    }
    private var warned: Bool { !warning.isEmpty }
    /// Something folds the text until it's tapped.
    private var folds: Bool { !status.spoilerText.isEmpty && !reveals.warnings || !reveals.muted && !status.warnings(in: context).isEmpty }
    private var covers: Bool { status.sensitive && !reveals.sensitive || !reveals.muted && !status.blurs(in: context).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The buttons have their own press and hold, so they're outside this menu.
            content.contextMenu { PostMenuItems(post: post, whole: !full) }
            if !full { PostActionBar(post: post, compact: true) }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            if full {
                VStack(alignment: .leading, spacing: 6) {
                    header
                    if warned { Text(warning).font(.app(.headline)) }
                    if folds { warningButton }
                    if !folds || revealed {
                        if let title = status.title { Text(title).font(.app(.title2).bold()).textSelection(.enabled) }
                        Text(status.richText).font(.app(.title3)).textSelection(.enabled)
                            .opensLinks(of: post)
                    }
                }
                .onTapGesture(coordinateSpace: .named("post")) { _ = opensPerson(at: $0) }
                .coordinateSpace(.named("post"))
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    header
                    if warned { Text(warning).font(.app(.headline)) }
                    if !folds || revealed {
                        if let title = status.title { Text(title).font(.app(.headline)) }
                        Text(status.richText).lineLimit(12).opensLinks(of: post)
                    }
                }
                .opensOnTap(inside: opensPerson) { openPost(post) }
                .accessibilityAction(named: "Profile") { openPerson.open(post.person) }
                if folds { warningButton }
            }
            if !folds || revealed { attachments }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The author's name, with "Automated" after it for accounts marked as bots: the ones "Posts from Bots" hides.
    /// One text, so it wraps like a long name.
    private var authorName: Text {
        let name = Text(status.account.name)
        guard status.account.bot == true else { return name }
        let mark = Text("\(Image(systemName: "cpu"))\u{A0}Automated").font(.app(.caption)).foregroundStyle(.secondary)
        return Text("\(name)  \(mark)")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            if !followedTags.isEmpty {
                Label { Text(FollowedTags.line(followedTags)).opensLinks(of: post) } icon: { Image(systemName: "number") }
                    .font(.app(.caption)).foregroundStyle(.secondary)
            }
            if let boostedBy {
                Label("Boosted by \(boostedBy.name)" + (boostedBy.bot == true ? " · Automated" : ""), systemImage: "arrow.2.squarepath")
                    .font(.app(.caption)).foregroundStyle(.secondary)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("post")) } action: { boosterArea = $0 }
            }
            HStack(alignment: .top, spacing: 8) {
                AsyncImage(url: status.account.avatar.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: {
                    Rectangle().fill(.quaternary)
                }
                .frame(width: full ? 48 : 36, height: full ? 48 : 36)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    authorName.font(.app(.subheadline).weight(.semibold))
                        .accessibilityLabel(status.account.bot == true ? "\(status.account.name), automated account" : status.account.name)
                    Text(full ? post.author : "\(post.author) · \(status.createdAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))")
                        .font(.app(.caption)).foregroundStyle(.secondary)
                }
                .modifier(NameButton(on: full) { openPerson.open(post.person) })
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("post")) } action: { nameArea = $0 }
            if status.visibility == "direct" {
                Label("Private mention", systemImage: "envelope").font(.app(.caption)).foregroundStyle(.secondary)
            }
            if status.isReply {
                Label(CloudSpeech.replyLine(post.repliedTo), systemImage: "arrowshape.turn.up.left")
                    .font(.app(.caption)).foregroundStyle(.secondary)
                    .accessibilityLabel(CloudSpeech.spokenReplyLine(post.repliedTo))
            }
        }
    }

    private var warningButton: some View {
        Button(revealed ? "Hide post" : "Show post") { revealed.toggle() }
            .buttonStyle(.bordered)
            .font(.app(.subheadline))
            .accessibilityHint("Subject / warning: \(warning)")
    }

    @ViewBuilder private var attachments: some View {
        if !status.images.isEmpty {
            if covers && !revealed {
                Button { revealed = true } label: {
                    Label(status.images.count == 1 ? "Show sensitive \(PostImage.count(status.images).dropFirst(2))" : "Show sensitive content: \(PostImage.count(status.images))",
                          systemImage: "eye.slash")
                        .frame(maxWidth: 560, minHeight: 120)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            } else {
                PostImages(images: status.images, outlineMissingAlt: TrendStore.outlinesMissingAlt(post.source))
            }
        }
        if let note = status.otherMediaNote {
            Label(note, systemImage: "paperclip").font(.app(.caption)).foregroundStyle(.secondary)
        }
        if status.isQuote {
            VStack(alignment: .leading, spacing: 3) {
                Label(CloudSpeech.quoteLine(post.quoted), systemImage: "quote.opening")
                    .font(.app(.caption)).foregroundStyle(.secondary)
                    .accessibilityLabel(CloudSpeech.spokenQuoteLine(post.quoted))
                if let text = status.quote?.quotedRichText ?? status.quote?.quotedText.map({ AttributedString($0) }), !text.characters.isEmpty {
                    Text(text).opensLinks(of: post).font(.app(.subheadline)).lineLimit(full ? nil : 4)
                }
            }
            .padding(8)
            .frame(maxWidth: 560, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
        }
        if let poll = status.poll { PollView(post: post, read: poll) }
        if let card = status.card, !card.title.isEmpty, let url = URL(string: card.url), ["https", "http"].contains(url.scheme) {
            Link(destination: url) {
                Label(card.title, systemImage: "link").font(.app(.subheadline)).lineLimit(2).multilineTextAlignment(.leading)
            }
            .buttonStyle(.borderless)
        }
    }
}

/// VoiceOver: a button of its own on the post's page. In a feed the whole text is one button that opens
/// the post, and a button inside would take over its tap; "Profile" is one of its actions there.
private struct NameButton: ViewModifier {
    let on: Bool
    let open: () -> Void
    func body(content: Content) -> some View {
        if on {
            content.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityHint("Opens the profile.")
                .accessibilityAction(.default, open)
        } else { content }
    }
}

/// The "…" menu of a post.
struct PostMenuItems: View {
    let post: ListedPost
    /// With Reply, Boost and Favorite: when a post is pressed and held, not beside those buttons.
    var whole = false
    @Environment(\.openPerson) private var openPerson
    @Environment(PostActions.self) private var actions: PostActions?

    private var link: URL? { post.status.url.flatMap(URL.init) }

    var body: some View {
        if let actions {
            if whole { ReactItems(post: post, actions: actions) }
        }
        Button("Profile", systemImage: "person.crop.circle") { openPerson.open(post.person) }
        if let actions { FollowItems(person: post.person, actions: actions) }
        if let link {
            ShareLink("Share Link", item: link)
            Button("Copy Link", systemImage: "link") { Pasteboard.copy(link.absoluteString) }
        }
        Button("Copy Text", systemImage: "doc.on.doc") { Pasteboard.copy(post.status.previewText) }
        if let profile = post.status.account.url {
            Button("Copy Link to Profile", systemImage: "person.crop.square") { Pasteboard.copy(profile) }
        }
        if let link {
            OpenInMenu(source: post.source, target: .post(link))
        }
        if let actions {
            SafetyItems(person: post.person, post: post, actions: actions)
            if let mine = AccountStore.shared.author(of: post) {
                Button("Edit Post…", systemImage: "pencil") { actions.edit(post, as: mine) }
                Button("Delete Post…", systemImage: "trash", role: .destructive) { actions.deleting = .init(post: post, account: mine) }
            }
        }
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
