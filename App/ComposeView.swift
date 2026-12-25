import AVFoundation
import PhotosUI
import SwiftUI
import TrendsKit
import UniformTypeIdentifiers

/// Writes a reply (BL) or a new post: text, language, content warning, who sees it, and photos or a video with alt text.
struct ComposeView: View {
    let request: PostActions.ComposeRequest
    let actions: PostActions
    @Environment(\.dismiss) private var dismiss

    /// A photo or video.
    struct Photo: Identifiable {
        let id = UUID()
        let file: UploadMedia
        var preview: CGImage?
        var alt = ""
        var video: UploadVideo? { if case .video(let video) = file { video } else { nil } }
        var noun: String { video == nil ? "photo" : "video" }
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
    @State private var photos: [Photo] = []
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
        _visibility = State(initialValue: request.post?.status.visibility.flatMap(PostVisibility.init) ?? .everyone)
        _knowsVisibility = State(initialValue: request.post != nil)
    }

    private var usedWarning: String { hasWarning ? warning.trimmingCharacters(in: .whitespacesAndNewlines) : "" }
    private var left: Int { limits.characters - ReplyText.length(text, warning: usedWarning, limits: limits) }
    private var hasVideo: Bool { photos.contains { $0.video != nil } }
    private var changed: Bool { text != names || !photos.isEmpty || preparing != nil || !usedWarning.isEmpty }
    private var empty: Bool {
        photos.isEmpty && (text == names || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    private var undescribed: Int { photos.count { $0.alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let post = request.post {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Replying to \(post.author)").font(.subheadline.weight(.semibold))
                            Text(post.status.previewText).font(.subheadline).lineLimit(3).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    } else if !drafts.isEmpty, !changed {
                        NavigationLink {
                            DraftsView(drafts: $drafts) { restore($0) }
                        } label: { LabeledContent("Drafts", value: drafts.count.formatted()) }
                    }
                    if AccountStore.shared.accounts.count > 1 {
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
                } footer: {
                    Text(left >= 0 ? "\(left.formatted()) characters left" : "\((-left).formatted()) characters too many")
                        .foregroundStyle(left < 0 ? Color.red : .secondary)
                }
                Section {
                    Toggle("Content warning", isOn: $hasWarning)
                    if hasWarning { TextField(isReply ? "What the reply is about" : "What the post is about", text: $warning) }
                }
                Section {
                    if knowsVisibility {
                        Picker("Who can see it", selection: Binding(get: { visibility }, set: { visibility = $0; pickedVisibility = true })) {
                            ForEach(PostVisibility.allCases, id: \.self) { Text($0.name).tag($0) }
                        }
                    } else {
                        LabeledContent("Who can see it") { ProgressView().controlSize(.small) }
                    }
                } footer: {
                    if knowsVisibility { Text(visibility.note) }
                }
                Section {
                    Picker("Language", selection: $language) {
                        ForEach(PostLanguages.near, id: \.self) { Text(Languages.name($0)).tag($0) }
                        Divider()
                        ForEach(PostLanguages.others, id: \.self) { Text(Languages.name($0)).tag($0) }
                    }
                    #if os(iOS)
                    .pickerStyle(.navigationLink)
                    #endif
                }
                photoSection
            }
            .formStyle(.grouped)
            .disabled(sending != nil)
            .overlay {
                if let sending {
                    VStack(spacing: 14) {
                        ProgressView(sending).monospacedDigit()
                        if hasVideo, sending != PostActions.sendingText(reply: isReply) { Button("Stop") { sendTask?.cancel() }.buttonStyle(.bordered) }
                    }
                    .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .navigationTitle(isReply ? "Reply" : "New Post")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if changed { asksToDiscard = true } else { dismiss() } }
                        .disabled(sending != nil)
                        .confirmationDialog(isReply ? "Keep this reply as a draft?" : "Keep this post as a draft?", isPresented: $asksToDiscard, titleVisibility: .visible) {
                            Button("Save Draft") { if saveDraft() { dismiss() } }
                            Button(draft == nil ? "Discard" : "Delete Draft", role: .destructive) {
                                if let draft { Drafts.folder.delete(draft.id) }
                                dismiss()
                            }
                            Button("Keep Writing", role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isReply ? "Send" : "Post") { if undescribed > 0 { asksAboutAlt = true } else { send() } }
                        .disabled(empty || left < 0 || sending != nil || preparing != nil || !knowsVisibility)
                        .confirmationDialog(undescribed == 1 ? "1 \(hasVideo ? "video" : "photo") has no alt text" : "\(undescribed) photos have no alt text",
                                            isPresented: $asksAboutAlt, titleVisibility: .visible) {
                            Button(isReply ? "Send Without Alt Text" : "Post Without Alt Text") { send() }
                            Button("Add Alt Text") { describeNext() }
                        } message: {
                            Text(hasVideo ? "People who can't see the video won't know what it shows." : "People who can't see the photos won't know what they show.")
                        }
                }
            }
            .alert("That didn't work", isPresented: Binding(get: { actions.problem != nil }, set: { if !$0 { actions.problem = nil } })) {
                Button("OK") {}
            } message: { Text(actions.problem ?? "") }
        }
        .interactiveDismissDisabled(changed || sending != nil)
        .onAppear {
            guard names.isEmpty, text.isEmpty else { return }   // back from a page of its own
            fillNames()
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
            if !isReply, !pickedVisibility {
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
                    .overlay { if photo.video != nil { PlaySymbol(size: 28) } }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Alt text: describe the \(photo.noun)", text: $photo.alt, axis: .vertical)
                            .lineLimit(2...8)
                            .focused($writing, equals: .alt(photo.id))
                            .onChange(of: photo.alt) { _, new in if new.count > limits.altText { photo.alt = String(new.prefix(limits.altText)) } }
                        if photo.alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Label("No alt text yet", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
                        }
                        if let video = photo.video {
                            Text("\(Duration.seconds(video.seconds.rounded()).formatted(.time(pattern: .minuteSecond))) · \(video.bytes.formatted(.byteCount(style: .file)))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Button("Remove \(photo.noun.capitalized)", role: .destructive) {
                            deleteFile(photo)
                            photos.removeAll { $0.id == photo.id }
                        }
                            .font(.caption).buttonStyle(.borderless)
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
            } else if photos.count < limits.images, !hasVideo {
                let label = takesVideo ? "Add Photos or Video" : "Add Photos"
                PhotosPicker(selection: $picked, maxSelectionCount: limits.images - photos.count,
                             selectionBehavior: .ordered,   // sent in the order they were tapped (user)
                             matching: takesVideo ? .any(of: [.images, .videos]) : .images, preferredItemEncoding: .current) {
                    Label(label, systemImage: "photo.badge.plus")
                }
                Button("Choose Files…", systemImage: "folder") { choosingFile = true }
            }
        } header: {
            Text(limits.videoBytes > 0 ? "Photos or video" : "Photos")
        } footer: {
            Text(limits.videoBytes > 0 ? "Up to \(limits.images) photos, or one video. The place they were taken isn't sent."
                 : "Up to \(limits.images). The place a photo was taken isn't sent.")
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
        cursor = TextSelection(insertionPoint: isReply ? text.endIndex : text.startIndex)   // before a new post's hashtag
    }

    /// Keeps everything written so far on this device.
    private func saveDraft() -> Bool {
        let new = Draft(id: draft?.id ?? UUID(), answers: request.post?.id, account: account.id, text: text, warning: usedWarning,
                        visibility: visibility, language: language)
        do {
            try Drafts.folder.save(new, media: photos.map { ($0.file, $0.alt) })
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
        photos.forEach(deleteFile)
        photos = Drafts.folder.media(of: saved).map { Photo(file: $0.file, preview: nil, alt: $0.alt) }
        Task {
            for photo in photos {
                let preview: CGImage? = switch photo.file {
                case .image(let image): await Self.small(image.data)
                case .video(let video): await Self.still(of: video.file)
                }
                if let i = photos.firstIndex(where: { $0.id == photo.id }) { photos[i].preview = preview }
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
        sending = "Sending…"
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = hasVideo   // a locked phone stops the upload
        #endif
        sendTask = Task {
            let sent = await actions.send(request, from: account, text: text, warning: usedWarning, visibility: visibility, language: language,
                                           media: photos.map { ($0.id, $0.file, $0.alt.trimmingCharacters(in: .whitespacesAndNewlines)) }) { if sending != nil { sending = $0 } }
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
                            .font(.caption).foregroundStyle(.secondary)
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
