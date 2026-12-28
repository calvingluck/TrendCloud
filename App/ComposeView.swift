import AVFoundation
import PhotosUI
import SwiftUI
import TrendsKit
import UniformTypeIdentifiers

/// Writes a reply (BL) or a new post, or changes a post: text, language, subject / warning, who sees it, and photos or a video with alt text, or a poll.
struct ComposeView: View {
    let request: PostActions.ComposeRequest
    let actions: PostActions
    @Environment(\.dismiss) private var dismiss

    /// A photo or video.
    struct Photo: Identifiable {
        let id = UUID()
        /// nil for one the edited post has already.
        var file: UploadMedia?
        var preview: CGImage?
        var alt = ""
        /// Its ID on the server, for one the edited post has already, and what it is there.
        var attached: String?
        var attachedType = ""
        var video: UploadVideo? { if case .video(let video) = file { video } else { nil } }
        var isFilm: Bool { video != nil || ["video", "gifv"].contains(attachedType) }
        /// Goes alone in a post: a video or a sound.
        var isAlone: Bool { isFilm || attachedType == "audio" }
        var noun: String { isFilm ? "video" : attachedType == "audio" ? "recording" : "photo" }
    }

    @State private var account: SavedAccount
    @State private var text = ""
    @State private var cursor: TextSelection?
    /// The @names filled in at the start, replaced when another account is picked; for a new post its hashtag.
    @State private var names = ""
    @State private var hasWarning = false
    @State private var warning = ""
    @State private var visibility: PostVisibility
    /// Picked by hand, so the account's own default doesn't replace it.
    @State private var pickedVisibility = false
    /// A new post waits for the account's default, so it's never sent more openly than that.
    @State private var knowsVisibility: Bool
    @State private var language = PostLanguages.device
    /// The draft being continued, and the others to pick from.
    @State private var draft: Draft?
    @State private var drafts: [Draft] = []
    private var isReply: Bool { request.post != nil }
    private var editing: PostActions.Editing? { request.editing }
    /// The edited post's photos are covered until tapped.
    @State private var sensitive = false
    @State private var started = false
    /// The last post sent of a thread that stopped partway: the text goes on from there.
    @State private var continues: ListedPost?
    /// How many of its posts are out.
    @State private var sentPosts = 0
    @State private var asksThread = false
    @State private var showsThread = false
    /// What's sent: one post, or a thread when the text is too long for one. Empty when that can't work.
    private var posts: [String] {
        (left >= 0 && continues == nil) || editing != nil ? [text]
            : PostThread.split(text, warning: usedWarning, limits: limits, sent: sentPosts, namesInEach: visibility == .mentioned)
    }
    @State private var photos: [Photo] = []
    @State private var poll: PollForm?
    private var oldPoll: Poll? { editing?.status.poll }
    @State private var asksAboutVotes = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var limits = PostLimits()
    @State private var choosingFile = false
    @State private var asksAboutAlt = false
    @State private var asksToDiscard = false
    @State private var sending: String?
    @State private var sendTask: Task<Void, Never>?
    /// A picked video being made ready.
    @State private var preparing: Task<Void, Never>?
    private enum Field: Hashable { case text, alt(UUID) }
    @FocusState private var writing: Field?

    init(request: PostActions.ComposeRequest, actions: PostActions) {
        self.request = request
        self.actions = actions
        _account = State(initialValue: request.account)
        // A reply starts as visible as the post it answers.
        _visibility = State(initialValue: (request.post?.status ?? request.editing?.status)?.visibility.flatMap(PostVisibility.init) ?? .everyone)
        _knowsVisibility = State(initialValue: request.post != nil || request.editing != nil)
        if let editing = request.editing {
            _hasWarning = State(initialValue: !editing.source.warning.isEmpty)
            _warning = State(initialValue: editing.source.warning)
            _language = State(initialValue: editing.status.language ?? PostLanguages.device)
            _sensitive = State(initialValue: editing.status.sensitive)
            _photos = State(initialValue: Self.attached(editing.status))
            _poll = State(initialValue: editing.status.poll.map(PollForm.init))
        }
    }

    private var usedWarning: String { hasWarning ? warning.trimmingCharacters(in: .whitespacesAndNewlines) : "" }
    private var left: Int { limits.characters - ReplyText.length(text, warning: usedWarning, limits: limits) }
    private var hasVideo: Bool { photos.contains(where: \.isAlone) }
    private var changed: Bool {
        guard let editing else { return written }
        let before = Self.attached(editing.status)
        return text != names || preparing != nil || usedWarning != editing.source.warning || language != (editing.status.language ?? PostLanguages.device)
            || sensitive != editing.status.sensitive || photos.map(\.attached) != before.map(\.attached) || photos.map(\.alt) != before.map(\.alt)
            || !(poll?.isSame(as: oldPoll.map(PollForm.init)) ?? (oldPoll == nil))
    }
    private static func attached(_ status: Status) -> [Photo] {
        status.media.compactMap { one in one.id.map { Photo(alt: one.description ?? "", attached: $0, attachedType: one.type) } }
    }
    private var written: Bool { text != names || !photos.isEmpty || preparing != nil || !usedWarning.isEmpty || poll != nil }
    /// Votes that saving would erase: the server starts over when the choices change or the poll goes.
    private var lostVotes: Int {
        guard let oldPoll, poll.map({ $0.ready(old: oldPoll).erasesVotes(of: oldPoll) }) ?? true else { return 0 }
        return oldPoll.votes
    }
    private var empty: Bool {
        photos.isEmpty && ((text == names && editing == nil) || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    private var undescribed: Int { photos.count { $0.alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let post = request.post {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Replying to \(post.author)").font(.app(.subheadline).weight(.semibold))
                            Text(post.status.previewText).font(.app(.subheadline)).lineLimit(3).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    } else if editing == nil, !drafts.isEmpty, !changed {
                        NavigationLink {
                            DraftsView(drafts: $drafts) { restore($0) }
                        } label: { LabeledContent("Drafts", value: drafts.count.formatted()) }
                    }
                    if AccountStore.shared.accounts.count > 1, editing == nil, continues == nil {
                        Picker("From", selection: $account) {
                            ForEach(AccountStore.shared.accounts) { Text($0.handle).tag($0) }
                        }
                    } else {
                        LabeledContent("From", value: account.handle)
                    }
                }
                Section {
                    TextEditor(text: $text, selection: $cursor)
                        .frame(minHeight: 130)
                        .focused($writing, equals: .text)
                        .accessibilityLabel(isReply ? "Your reply" : "Your post")
                } header: {
                    if continues != nil { Text("The rest of your thread") }
                } footer: {
                    let count = left < 0 && editing == nil ? posts.count : 0
                    Text(left >= 0 ? "\(left.formatted()) characters left"
                         : count > 0 ? "\((-left).formatted()) characters more than fit in one post. It can be posted as a thread of \(count)."
                         : "\((-left).formatted()) characters too many")
                        .foregroundStyle(left < 0 && count == 0 ? Color.red : .secondary)
                }
                Section {
                    Toggle("Subject / warning", isOn: $hasWarning)
                    if hasWarning { TextField(isReply ? "What the reply is about" : "What the post is about", text: $warning) }
                    if editing?.status.sensitive == true, usedWarning.isEmpty, !photos.isEmpty {
                        Toggle(hasVideo ? "Cover the video until it's tapped" : "Cover the photos until they're tapped", isOn: $sensitive)
                    }
                }
                Section {
                    if editing != nil {
                        LabeledContent("Who can see it", value: visibility.name)
                    } else if knowsVisibility {
                        Picker("Who can see it", selection: Binding(get: { visibility }, set: { visibility = $0; pickedVisibility = true })) {
                            ForEach(PostVisibility.allCases, id: \.self) { Text($0.name).tag($0) }
                        }
                    } else {
                        LabeledContent("Who can see it") { ProgressView().controlSize(.small) }
                    }
                } footer: {
                    if editing != nil {
                        Text("This can't be changed after posting. Others can see that a post was edited, and what it said before.")
                    } else if knowsVisibility { Text(visibility.note) }
                }
                Section {
                    Picker("Language", selection: $language) {
                        // An edited post can have one that's in neither list ("zh-TW").
                        if !PostLanguages.near.contains(language), !PostLanguages.others.contains(language) { Text(Languages.name(language)).tag(language) }
                        ForEach(PostLanguages.near, id: \.self) { Text(Languages.name($0)).tag($0) }
                        Divider()
                        ForEach(PostLanguages.others, id: \.self) { Text(Languages.name($0)).tag($0) }
                    }
                    #if os(iOS)
                    .pickerStyle(.navigationLink)
                    #endif
                }
                PollSection(poll: $poll, limits: limits, old: oldPoll)
                // A post takes photos or a poll; one that has both already keeps them.
                if poll == nil || !photos.isEmpty { photoSection }
            }
            .formStyle(.grouped)
            .disabled(sending != nil)
            .overlay {
                if let sending {
                    VStack(spacing: 14) {
                        ProgressView(sending).monospacedDigit()
                        if photos.contains(where: { $0.video != nil }), sending != PostActions.sendingText(reply: isReply), sending != PostActions.savingText { Button("Stop") { sendTask?.cancel() }.buttonStyle(.bordered) }
                    }
                    .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .navigationTitle(editing != nil ? "Edit Post" : isReply ? "Reply" : "New Post")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if changed { asksToDiscard = true } else { dismiss() } }
                        .disabled(sending != nil)
                        .confirmationDialog(editing != nil ? "Discard your changes?" : isReply ? "Keep this reply as a draft?" : "Keep this post as a draft?", isPresented: $asksToDiscard, titleVisibility: .visible) {
                            if editing == nil { Button("Save Draft") { if saveDraft() { dismiss() } } }
                            Button(editing != nil ? "Discard Changes" : draft == nil ? "Discard" : "Delete Draft", role: .destructive) {
                                if let draft { Drafts.folder.delete(draft.id) }
                                dismiss()
                            }
                            Button(editing != nil ? "Keep Editing" : "Keep Writing", role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing != nil ? "Save" : isReply ? "Send" : "Post") { if undescribed > 0 { asksAboutAlt = true } else { sendOrAsk() } }
                        .disabled(empty || (editing != nil && !changed) || (left < 0 && (editing != nil || posts.isEmpty)) || sending != nil || preparing != nil || !knowsVisibility || poll?.problem(limits) != nil)
                        .confirmationDialog(undescribed == 1 ? "1 \(photos.first?.noun ?? "photo") has no alt text" : "\(undescribed) photos have no alt text",
                                            isPresented: $asksAboutAlt, titleVisibility: .visible) {
                            Button(editing != nil ? "Save Without Alt Text" : isReply ? "Send Without Alt Text" : "Post Without Alt Text") { sendOrAsk(after: .milliseconds(500)) }
                            Button("Add Alt Text") { describeNext() }
                        } message: {
                            Text(hasVideo ? "People who can't see the video won't know what it shows." : "People who can't see the photos won't know what they show.")
                        }
                }
            }
            .confirmationDialog("This is too long for one post. Post it as a thread?", isPresented: $asksThread, titleVisibility: .visible) {
                Button("Post Thread of \(posts.count)") { send() }
                Button("Show the Posts First") { showsThread = true }
                Button("Keep Writing", role: .cancel) {}
            } message: { Text(threadNote) }
            .confirmationDialog(lostVotes == 1 ? "This erases the vote so far." : "This erases the \(lostVotes.formatted()) votes so far.", isPresented: $asksAboutVotes, titleVisibility: .visible) {
                Button("Save and Erase Votes", role: .destructive) { send() }
                Button("Keep Editing", role: .cancel) {}
            } message: { Text(poll == nil ? "You removed the poll." : "The poll starts over because its choices changed.") }
            .navigationDestination(isPresented: $showsThread) {
                ThreadPreview(posts: posts, warning: usedWarning, limits: limits, note: threadNote,
                              visibility: { $0 == 0 && continues == nil ? visibility : visibility.continued }, media: poll != nil ? "With the poll" : photos.isEmpty ? nil : hasVideo ? "With the video" : photos.count == 1 ? "With the photo" : "With the \(photos.count) photos") {
                    showsThread = false
                    send()
                }
            }
            .alert("That didn't work", isPresented: Binding(get: { actions.problem != nil }, set: { if !$0 { actions.problem = nil } })) {
                Button("OK") {}
            } message: { Text(actions.problem ?? "") }
        }
        .interactiveDismissDisabled(changed || sending != nil)
        .onAppear {
            guard !started else { return }   // back from a page of its own
            started = true
            fillNames()
            if let editing {
                loadPreviews(editing.status)
                writing = .text
                return
            }
            drafts = Drafts.folder.all()
            if let post = request.post {
                // A reply to this post that was put aside.
                if let saved = drafts.first(where: { $0.answers == post.id }) { restore(saved) }
            } else { drafts.removeAll { $0.answers != nil } }
            writing = .text
        }
        .onDisappear {
            preparing?.cancel()
            photos.forEach(deleteFile)
        }
        .task(id: account) {
            fillNames()
            if !isReply, editing == nil, !pickedVisibility {
                knowsVisibility = false
                let found = await actions.defaults(of: account)
                guard !Task.isCancelled else { return }
                if !pickedVisibility { visibility = found?.visibility ?? .everyone }
                knowsVisibility = true
            }
            limits = await actions.limits(of: account.host)
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            // A Live Photo offers a film too; it's sent as a photo.
            let films = items.filter { item in !item.supportedContentTypes.contains { $0.conforms(to: .image) } }
            addAll(films: films, photos: items.filter { !films.contains($0) }) { item, maxBytes in
                guard let film = try await item.loadTransferable(type: PickedFilm.self) else { throw VideoProblem.unreadable }
                defer { try? FileManager.default.removeItem(at: film.file) }
                return try await UploadVideo.prepare(film.file, maxBytes: maxBytes)
            } photo: { try? await $0.loadTransferable(type: Data.self) }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: takesVideo ? [.image, .movie] : [.image], allowsMultipleSelection: true) { result in
            guard let files = try? result.get() else { return }
            let films = files.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .movie) == true }
            addAll(films: films, photos: files.filter { !films.contains($0) }) { file, maxBytes in
                let open = file.startAccessingSecurityScopedResource()
                defer { if open { file.stopAccessingSecurityScopedResource() } }
                return try await UploadVideo.prepare(file, maxBytes: maxBytes)
            } photo: { file in
                let open = file.startAccessingSecurityScopedResource()
                defer { if open { file.stopAccessingSecurityScopedResource() } }
                return try? Data(contentsOf: file)
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #endif
    }

    @ViewBuilder private var photoSection: some View {
        Section {
            ForEach($photos) { $photo in
                HStack(alignment: .top, spacing: 12) {
                    Group {
                        if let preview = photo.preview { Image(decorative: preview, scale: 1).resizable().scaledToFill() } else { Rectangle().fill(.quaternary) }
                    }
                    .frame(width: 72, height: 72)
                    .overlay { if photo.isFilm { PlaySymbol(size: 28) } }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Alt text: describe the \(photo.noun)", text: $photo.alt, axis: .vertical)
                            .lineLimit(2...8)
                            .focused($writing, equals: .alt(photo.id))
                            .onChange(of: photo.alt) { _, new in if new.count > limits.altText { photo.alt = String(new.prefix(limits.altText)) } }
                        if photo.alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Label("No alt text yet", systemImage: "exclamationmark.triangle").font(.app(.caption)).foregroundStyle(.secondary)
                        }
                        if let video = photo.video {
                            Text("\(Duration.seconds(video.seconds.rounded()).formatted(.time(pattern: .minuteSecond))) · \(video.bytes.formatted(.byteCount(style: .file)))")
                                .font(.app(.caption)).foregroundStyle(.secondary)
                        }
                        Button("Remove \(photo.noun.capitalized)", role: .destructive) {
                            deleteFile(photo)
                            photos.removeAll { $0.id == photo.id }
                        }
                            .font(.app(.caption)).buttonStyle(.borderless)
                    }
                }
            }
            if let preparing {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Preparing the video…")
                    Spacer()
                    Button("Stop") { preparing.cancel() }.buttonStyle(.borderless)
                }
            } else if photos.count < limits.images, !hasVideo, poll == nil {
                let label = takesVideo ? "Add Photos or Video" : "Add Photos"
                PhotosPicker(selection: $picked, maxSelectionCount: limits.images - photos.count,
                             selectionBehavior: .ordered,   // sent in the order they were tapped (user)
                             matching: takesVideo ? .any(of: [.images, .videos]) : .images, preferredItemEncoding: .current) {
                    Label(label, systemImage: "photo.badge.plus")
                }
                Button("Choose Files…", systemImage: "folder") { choosingFile = true }
                if photos.isEmpty, continues == nil { Button("Add Poll", systemImage: "chart.bar.xaxis") { poll = PollForm() } }
            }
        } header: {
            Text(limits.videoBytes > 0 ? "Photos, video or poll" : "Photos or poll")
        } footer: {
            Text(limits.videoBytes > 0 ? "Up to \(limits.images) photos, one video, or a poll. The place they were taken isn't sent."
                 : "Up to \(limits.images) photos, or a poll. The place a photo was taken isn't sent.")
        }
    }

    /// To the alt text field of the first photo without one, which the keyboard would hide otherwise.
    private func describeNext() {
        guard let next = photos.first(where: { $0.alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(400))   // after the picker or question has closed
            writing = .alt(next.id)
        }
    }

    private func fillNames() {
        let new = request.post.map { actions.names(in: $0, from: account) } ?? request.start
        guard new != names || text.isEmpty, text.hasPrefix(names) else { return }
        text = new + text.dropFirst(names.count)
        names = new
        cursor = TextSelection(insertionPoint: isReply || editing != nil ? text.endIndex : text.startIndex)   // before a new post's hashtag
    }

    /// Asks first when it takes several posts. `after`: once another question has closed.
    private func sendOrAsk(after pause: Duration = .zero) {
        guard posts.count > 1 || lostVotes > 0 else { return send() }
        Task {
            try? await Task.sleep(for: pause)
            if lostVotes > 0 { asksAboutVotes = true } else { asksThread = true }
        }
    }

    private var threadNote: String {
        "\(account.host) takes up to \(limits.characters.formatted()) characters in a post. Each post ends with a whole sentence and its number. "
            + (continues != nil || visibility != .everyone ? "They're all \(visibility.continued.name.lowercased())." : "The first is public, the others are quiet public.")
    }

    /// Keeps everything written so far on this device.
    private func saveDraft() -> Bool {
        let new = Draft(id: draft?.id ?? UUID(), answers: continues?.id ?? request.post?.id, account: account.id, text: text, warning: usedWarning,
                        visibility: visibility, language: language, poll: poll?.ready())
        do {
            try Drafts.folder.save(new, media: photos.compactMap { one in one.file.map { ($0, one.alt) } })
            return true
        } catch {
            actions.problem = "This device couldn't save the draft. It may be full."
            return false
        }
    }

    private func restore(_ saved: Draft) {
        draft = saved
        if let own = AccountStore.shared.accounts.first(where: { $0.id == saved.account }) { account = own }
        names = request.post.map { actions.names(in: $0, from: account) } ?? request.start
        text = saved.text
        cursor = TextSelection(insertionPoint: text.endIndex)
        hasWarning = !saved.warning.isEmpty
        warning = saved.warning
        visibility = PostVisibility(rawValue: saved.visibility) ?? visibility
        pickedVisibility = true
        knowsVisibility = true
        language = saved.language
        poll = saved.poll.map(PollForm.init)
        photos.forEach(deleteFile)
        photos = Drafts.folder.media(of: saved).map { Photo(file: $0.file, preview: nil, alt: $0.alt) }
        Task {
            for photo in photos {
                let preview: CGImage? = switch photo.file {
                case .image(let image): await Self.small(image.data)
                case .video(let video): await Self.still(of: video.file)
                case nil: nil
                }
                if let i = photos.firstIndex(where: { $0.id == photo.id }) { photos[i].preview = preview }
            }
        }
    }

    /// Small pictures of what the edited post has already.
    private func loadPreviews(_ status: Status) {
        for one in status.media {
            guard let id = one.id, let link = one.image?.url else { continue }
            Task {
                let preview = await ImageLoader.load(link, maxPixels: 300).image
                if let i = photos.firstIndex(where: { $0.attached == id }) { photos[i].preview = preview }
            }
        }
    }

    /// A post takes photos or one video, never both.
    private var takesVideo: Bool { limits.videoBytes > 0 && photos.isEmpty }

    private func addAll<Source: Sendable>(films: [Source], photos sources: [Source], film: @escaping (Source, Int) async throws -> UploadVideo,
                                photo: @escaping (Source) async -> Data?) {
        let mixed = !films.isEmpty && films.count + sources.count + photos.count > 1
        if films.count == 1, sources.isEmpty, photos.isEmpty {
            let maxBytes = limits.videoBytes
            preparing = Task {
                do {
                    let video = try await film(films[0], maxBytes)
                    if Task.isCancelled { try? FileManager.default.removeItem(at: video.file) } else {
                        photos.append(Photo(file: .video(video), preview: await Self.still(of: video.file)))
                        describeNext()
                    }
                } catch {
                    if Task.isCancelled {
                    } else if case VideoProblem.tooBig = error {
                        actions.problem = "This video is too long: \(account.host) takes up to \(Int64(maxBytes).formatted(.byteCount(style: .memory))). Shorten it and try again."
                    } else {
                        actions.problem = "Trend Cloud couldn't read that video."
                    }
                }
                preparing = nil
            }
        } else {
            Task {
                for one in sources { await add(await photo(one)) }
                guard mixed else { return describeNext() }
                // Once the picker has closed, which would take the message with it.
                try? await Task.sleep(for: .milliseconds(800))
                actions.problem = "A post can have photos or one video, not both." + (sources.isEmpty ? " Pick one video." : " Only the photos were added.")
            }
        }
    }

    private func deleteFile(_ photo: Photo) {
        if let video = photo.video { try? FileManager.default.removeItem(at: video.file) }
    }

    @concurrent nonisolated private static func still(of file: URL) async -> CGImage? {
        let maker = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 300, height: 300)
        return try? await maker.image(at: .zero).image
    }

    private func add(_ data: Data?) async {
        guard photos.count < limits.images else { return }
        guard let data, let (image, preview) = await Self.prepare(data) else {
            actions.problem = "Trend Cloud couldn't read that photo."
            return
        }
        photos.append(Photo(file: .image(image), preview: preview))
    }

    @concurrent nonisolated private static func prepare(_ data: Data) async -> (UploadImage, CGImage?)? {
        guard let image = UploadImage(data) else { return nil }
        return (image, await small(image.data))
    }

    @concurrent nonisolated private static func small(_ data: Data) async -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap {
            CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 300] as CFDictionary)
        }
    }

    private func send() {
        let posts = posts
        sending = "Sending…"
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = hasVideo   // a locked phone stops the upload
        #endif
        sendTask = Task {
            let media = photos.map { PostActions.Media(id: $0.id, file: $0.file, attached: $0.attached, alt: $0.alt.trimmingCharacters(in: .whitespacesAndNewlines)) }
            let sent: Bool
            if let editing {
                // A warning covers the photos by itself, so without either there's nothing left to cover.
                let covered = !usedWarning.isEmpty || (photos.isEmpty ? editing.status.sensitive && editing.source.warning.isEmpty : sensitive)
                sent = await actions.save(editing, as: account, text: text, warning: usedWarning, sensitive: covered,
                                          language: language == (editing.status.language ?? PostLanguages.device) ? nil : language,
                                          media: media, poll: poll) { if sending != nil { sending = $0 } }
            } else {
                let outcome = await actions.send(request, from: account, texts: posts, after: continues, warning: usedWarning, visibility: visibility,
                                                 language: language, media: media, poll: poll?.ready()) { if sending != nil { sending = $0 } }
                if case .sent = outcome { sent = true } else { sent = false }
                if case .partly(let last, let rest) = outcome {
                    continues = last
                    names = ""
                    sentPosts += posts.count - rest.count
                    text = rest.map(PostThread.unnumbered).joined(separator: "\n\n")
                    visibility = visibility.continued
                    pickedVisibility = true
                    photos.forEach(deleteFile)   // sent with the first post
                    photos = []
                    poll = nil
                }
            }
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = false
            #endif
            sending = nil
            if sent {
                if let draft { Drafts.folder.delete(draft.id) }
                dismiss()
            }
        }
    }
}

/// The posts a long text becomes, before they're sent.
private struct ThreadPreview: View {
    let posts: [String]
    let warning: String
    let limits: PostLimits
    let note: String
    let visibility: (Int) -> PostVisibility
    /// "With the photo", under the first.
    let media: String?
    let send: () -> Void

    var body: some View {
        List {
            Section {
                ForEach(Array(posts.enumerated()), id: \.offset) { n, text in
                    VStack(alignment: .leading, spacing: 6) {
                        if !warning.isEmpty { Text(warning).font(.app(.headline)) }
                        Text(text)
                        Text(["\(n + 1) of \(posts.count)", visibility(n).name, "\(ReplyText.length(text, warning: warning, limits: limits).formatted()) characters", n == 0 ? media : nil]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.app(.caption)).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }
            } footer: { Text(note) }
        }
        .navigationTitle("Thread of \(posts.count)")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Post Thread", action: send) } }
    }
}

/// A video picked from Photos, copied to a file of our own: the picker deletes its copy right away.
nonisolated private struct PickedFilm: Transferable {
    let file: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let copy = URL.temporaryDirectory.appending(path: "picked-\(UUID().uuidString).\(received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedFilm(file: copy)
        }
    }
}

/// Unfinished posts, on this device only (BY).
enum Drafts {
    static let folder = DraftFolder(URL.applicationSupportDirectory.appending(path: AccountStore.isDemo ? "DemoDrafts" : "Drafts", directoryHint: .isDirectory))
}

/// Picks a draft to continue; swipe to delete one.
private struct DraftsView: View {
    @Binding var drafts: [Draft]
    let open: (Draft) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(drafts) { draft in
                Button { open(draft); dismiss() } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        Text(text.isEmpty ? "No text yet" : text).lineLimit(3)
                        Text(["@" + draft.account, media(draft), draft.saved.formatted(date: .abbreviated, time: .shortened)]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.app(.caption)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { Button("Delete Draft", systemImage: "trash", role: .destructive) { delete(draft) } }
            }
            .onDelete { for i in $0.map({ drafts[$0] }) { delete(i) } }
        }
        .navigationTitle("Drafts")
        .onChange(of: drafts.isEmpty) { _, none in if none { dismiss() } }
    }

    private func delete(_ draft: Draft) {
        Drafts.folder.delete(draft.id)
        drafts.removeAll { $0.id == draft.id }
    }

    private func media(_ draft: Draft) -> String? {
        let n = draft.media.count
        return n == 0 ? nil : draft.media.contains { $0.seconds != nil } ? "1 video" : n == 1 ? "1 photo" : "\(n) photos"
    }
}

/// Languages for a post (CB): the device's first.
enum PostLanguages {
    static let device = Locale.preferredLanguages.first.flatMap { Locale(identifier: $0).language.languageCode?.identifier } ?? "en"
    /// The device's languages and the ones Trend Cloud supports well.
    static let near: [String] = {
        var seen: Set<String> = []
        return (Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier } + Languages.offered)
            .filter { seen.insert($0).inserted }
    }()
    static let others = Locale.LanguageCode.isoLanguageCodes.map(\.identifier)
        .filter { $0.count == 2 && !near.contains($0) && Languages.name($0) != $0 }
        .sorted { Languages.name($0).localizedCaseInsensitiveCompare(Languages.name($1)) == .orderedAscending }
}
