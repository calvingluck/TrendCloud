import SwiftUI
import TrendsKit

/// A post's page (BK): earlier posts of the thread above it, all its details, then its replies.
struct PostView: View {
    let ref: PostRef
    @State private var post: ListedPost?
    @State private var thread: ThreadContext?
    @State private var problem: String?
    @State private var tries = 0
    @Environment(\.openTag) private var openTag
    @Environment(PostActions.self) private var actions
    private let states = PostStates.shared

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach((thread?.ancestors ?? []).filter { !states.hides(listed($0)) }, id: \.id) { PostRow(post: listed($0)) }
                let post = post.map(states.current)
                if let post, states.deleted.contains(post.id) {
                    Text("This post was deleted.").foregroundStyle(.secondary).id(ref.id)
                } else if let post {
                    VStack(alignment: .leading, spacing: 10) {
                        PostRow(post: post, full: true)
                        details(post.status)
                        PostActionBar(post: post)
                    }
                    .padding(.vertical, 6)
                    .id(ref.id)
                    .listRowBackground(Color.accentColor.opacity(0.08))
                }
                if let thread {
                    let replies = FeedThreads.nested(thread.descendants + states.sent(on: ref.host), under: ref.id)
                    ForEach(replies.filter { !states.hides(listed($0.status)) }) { ReplyRow(post: listed($0.status), depth: $0.depth) }
                    if thread.descendants.count >= ThreadContext.publicDescendants,
                       AccountStore.shared.reader(host: ref.host, account: ref.account) == nil, let link = post?.status.url.flatMap(URL.init) {
                        Link("There may be more replies on \(ref.host)", destination: link)
                    }
                }
                if let problem {
                    Text(problem).foregroundStyle(.secondary)
                    Button("Try Again") { tries += 1 }
                } else if thread == nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .listStyle(.plain)
            .onChange(of: states.sent.count) {
                Task {   // the count on the Reply button
                    if let fresh = try? await AccountStore.shared.client(host: ref.host, account: ref.account).status(ref.id) { post = listed(fresh) }
                }
            }
            .task(id: tries) {
                guard thread == nil else { return }
                await load()
                #if DEBUG
                // Debug builds: `-tapTag YES` opens the post's first hashtag (simulator screenshots).
                if UserDefaults.standard.string(forKey: "tapTag") == "YES",
                   let name = post?.status.richText.runs.compactMap(\.link).compactMap(Status.hashtag).first {
                    openTag.open(TagRef(name: name, host: ref.host))
                }
                #endif
                guard thread?.ancestors.isEmpty == false else { return }
                try? await Task.sleep(for: .milliseconds(100))   // after the earlier posts are in the list
                proxy.scrollTo(ref.id, anchor: .top)
            }
        }
        .textSizeButtons()
        .navigationTitle(post.map { "Post by \($0.status.account.name)" } ?? "Post")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func listed(_ status: Status) -> ListedPost {
        PostStates.shared.current(ListedPost(status: status, server: ref.host, account: AccountStore.shared.reader(host: ref.host, account: ref.account)?.id))
    }

    private func details(_ s: Status) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(s.createdAt.formatted(date: .long, time: .shortened))
            if let edited = s.editedAt { Text("Edited \(edited.formatted(date: .long, time: .shortened))") }
            let extra = [Self.visibility(s.visibility), s.application.map { "Posted with \($0.name)" },
                         s.language.flatMap { Locale.current.localizedString(forLanguageCode: $0) }].compactMap { $0 }
            if !extra.isEmpty { Text(extra.joined(separator: " · ")) }
        }
        .font(.app(.subheadline))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    private static func visibility(_ value: String?) -> String? {
        switch value {
        case "public": "Public"
        case "unlisted": "Quiet public"
        case "private": "Followers only"
        case "direct": "Private mention"
        default: nil
        }
    }

    private func load() async {
        problem = nil
        let client = AccountStore.shared.client(host: ref.host, account: ref.account)
        do {
            if post == nil { post = PostCache[ref] }
            let known = post != nil
            if !known { post = listed(try await client.status(ref.id)) }
            let whole = try await client.context(ref.id)
            thread = ThreadContext(ancestors: whole.ancestors.filter { !$0.isHidden(in: "thread") },
                                   descendants: whole.descendants.filter { !$0.isHidden(in: "thread") })
            // The counts may be old, and posts saved with a word lack some details.
            if let post { Task { await actions.loadRelationship(post.person) } }
            if known, let fresh = try? await client.status(ref.id) { post = listed(fresh) }
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch ClientError.http(404) {
            problem = "This post isn't on \(ref.host) any more."
        } catch ClientError.http(let code) where [401, 403, 422].contains(code) {
            problem = "\(ref.host) only shows this to people who are logged in."
        } catch {
            problem = "Couldn't load this from \(ref.host)."
        }
    }
}
