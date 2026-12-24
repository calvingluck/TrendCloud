import PhotosUI
import SwiftUI
import TrendsKit
import UniformTypeIdentifiers

/// Writes a reply (BL): text, content warning, who sees it, and photos with alt text.
struct ReplyView: View {
    let request: PostActions.ReplyRequest
    let actions: PostActions
    @Environment(\.dismiss) private var dismiss

    struct Photo: Identifiable {
        let id = UUID()
        let image: UploadImage
        let preview: CGImage?
        var alt = ""
    }

    @State private var account: SavedAccount
    @State private var text = ""
    @State private var cursor: TextSelection?
    /// The @names filled in at the start; replaced when another account is picked.
    @State private var names = ""
    @State private var hasWarning = false
    @State private var warning = ""
    @State private var visibility: PostVisibility
    @State private var photos: [Photo] = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var limits = PostLimits()
    @State private var choosingFile = false
    @State private var asksAboutAlt = false
    @State private var asksToDiscard = false
    @State private var sending: String?
    private enum Field: Hashable { case text, alt(UUID) }
    @FocusState private var writing: Field?

    init(request: PostActions.ReplyRequest, actions: PostActions) {
        self.request = request
        self.actions = actions
        _account = State(initialValue: request.account)
        // Starts as visible as the post it answers.
        _visibility = State(initialValue: request.post.status.visibility.flatMap(PostVisibility.init) ?? .everyone)
    }

    private var usedWarning: String { hasWarning ? warning.trimmingCharacters(in: .whitespacesAndNewlines) : "" }
    private var left: Int { limits.characters - ReplyText.length(text, warning: usedWarning, limits: limits) }
    private var changed: Bool { text != names || !photos.isEmpty || !usedWarning.isEmpty }
    private var empty: Bool {
        photos.isEmpty && (text == names || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    private var undescribed: Int { photos.count { $0.alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Replying to \(request.post.author)").font(.subheadline.weight(.semibold))
                        Text(request.post.status.previewText).font(.subheadline).lineLimit(3).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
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
                        .accessibilityLabel("Your reply")
                } footer: {
                    Text(left >= 0 ? "\(left.formatted()) characters left" : "\((-left).formatted()) characters too many")
                        .foregroundStyle(left < 0 ? Color.red : .secondary)
                }
                Section {
                    Toggle("Content warning", isOn: $hasWarning)
                    if hasWarning { TextField("What the reply is about", text: $warning) }
                }
                Section {
                    Picker("Who can see it", selection: $visibility) {
                        ForEach(PostVisibility.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                } footer: {
                    Text(visibility.note)
                }
                photoSection
            }
            .formStyle(.grouped)
            .disabled(sending != nil)
            .overlay {
                if let sending {
                    ProgressView(sending).padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .navigationTitle("Reply")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if changed { asksToDiscard = true } else { dismiss() } }
                        .disabled(sending != nil)
                        .confirmationDialog("Discard this reply?", isPresented: $asksToDiscard, titleVisibility: .visible) {
                            Button("Discard", role: .destructive) { dismiss() }
                            Button("Keep Writing", role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { if undescribed > 0 { asksAboutAlt = true } else { send() } }
                        .disabled(empty || left < 0 || sending != nil)
                        .confirmationDialog(undescribed == 1 ? "1 photo has no alt text" : "\(undescribed) photos have no alt text",
                                            isPresented: $asksAboutAlt, titleVisibility: .visible) {
                            Button("Send Without Alt Text") { send() }
                            Button("Add Alt Text") { describeNext() }
                        } message: { Text("People who can't see the photos won't know what they show.") }
                }
            }
            .alert("That didn't work", isPresented: Binding(get: { actions.problem != nil }, set: { if !$0 { actions.problem = nil } })) {
                Button("OK") {}
            } message: { Text(actions.problem ?? "") }
        }
        .interactiveDismissDisabled(changed || sending != nil)
        .onAppear { fillNames(); writing = .text }
        .task(id: account) {
            fillNames()
            limits = await actions.limits(of: account.host)
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task {
                for item in items { await add(try? await item.loadTransferable(type: Data.self)) }
                describeNext()
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            guard let files = try? result.get() else { return }
            Task {
                for file in files {
                    let open = file.startAccessingSecurityScopedResource()
                    defer { if open { file.stopAccessingSecurityScopedResource() } }
                    await add(try? Data(contentsOf: file))
                }
                describeNext()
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
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Alt text: describe the photo", text: $photo.alt, axis: .vertical)
                            .lineLimit(2...8)
                            .focused($writing, equals: .alt(photo.id))
                            .onChange(of: photo.alt) { _, new in if new.count > limits.altText { photo.alt = String(new.prefix(limits.altText)) } }
                        if photo.alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Label("No alt text yet", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
                        }
                        Button("Remove Photo", role: .destructive) { photos.removeAll { $0.id == photo.id } }
                            .font(.caption).buttonStyle(.borderless)
                    }
                }
            }
            if photos.count < limits.images {
                PhotosPicker(selection: $picked, maxSelectionCount: limits.images - photos.count,
                             selectionBehavior: .ordered, matching: .images) {   // sent in the order they were tapped (user)
                    Label("Add Photos", systemImage: "photo.badge.plus")
                }
                Button("Choose Files…", systemImage: "folder") { choosingFile = true }
            }
        } header: {
            Text("Photos")
        } footer: {
            Text("Up to \(limits.images). The place a photo was taken isn't sent.")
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
        let new = actions.names(in: request.post, from: account)
        guard new != names || text.isEmpty, text.hasPrefix(names) else { return }
        text = new + text.dropFirst(names.count)
        names = new
        cursor = TextSelection(insertionPoint: text.endIndex)
    }

    private func add(_ data: Data?) async {
        guard photos.count < limits.images else { return }
        guard let data, let (image, preview) = await Self.prepare(data) else {
            actions.problem = "Trend Cloud couldn't read that photo."
            return
        }
        photos.append(Photo(image: image, preview: preview))
    }

    @concurrent nonisolated private static func prepare(_ data: Data) async -> (UploadImage, CGImage?)? {
        guard let image = UploadImage(data) else { return nil }
        let small = CGImageSourceCreateWithData(image.data as CFData, nil).flatMap {
            CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 300] as CFDictionary)
        }
        return (image, small)
    }

    private func send() {
        sending = "Sending…"
        Task {
            let sent = await actions.reply(request, from: account, text: text, warning: usedWarning, visibility: visibility,
                                           photos: photos.map { ($0.id, $0.image, $0.alt.trimmingCharacters(in: .whitespacesAndNewlines)) }) { sending = $0 }
            sending = nil
            if sent { dismiss() }
        }
    }
}
