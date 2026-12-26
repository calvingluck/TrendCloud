import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Who sees a post; the raw value is Mastodon's name for it.
public enum PostVisibility: String, Sendable, CaseIterable {
    case everyone = "public", quiet = "unlisted", followers = "private", mentioned = "direct"

    public var name: String {
        switch self {
        case .everyone: "Public"
        case .quiet: "Quiet public"
        case .followers: "Followers only"
        case .mentioned: "Private mention"
        }
    }
    public var note: String {
        switch self {
        case .everyone: "Anyone can see it."
        case .quiet: "Anyone can see it, but it's left out of public timelines, trends and search."
        case .followers: "Only your followers and the people you mention can see it."
        case .mentioned: "Only the people you mention can see it."
        }
    }
}

/// What a server allows in one post; Mastodon's usual numbers until it answers.
public struct PostLimits: Sendable, Equatable {
    public var characters = 500
    public var perLink = 23
    public var images = 4
    public var altText = 1500
    /// The largest video in bytes; 0 when the server takes none.
    public var videoBytes = 99 * 1_048_576
    public var pollOptions = 4
    public var pollCharacters = 50
    /// How long a poll can run: 5 minutes to a month.
    public var pollSeconds = 300...2_629_746
    public init() {}
    public init(_ info: InstanceInfo) {
        let polls = info.configuration?.polls
        pollOptions = polls?.maxOptions ?? pollOptions
        pollCharacters = polls?.maxCharacters ?? pollCharacters
        if let shortest = polls?.shortest, let longest = polls?.longest, shortest <= longest { pollSeconds = shortest...longest }
        let s = info.configuration?.statuses
        characters = s?.maxCharacters ?? characters
        perLink = s?.charactersReservedPerURL ?? perLink
        images = s?.maxMediaAttachments ?? images
        altText = info.configuration?.mediaAttachments?.descriptionLimit ?? altText
        videoBytes = info.configuration?.mediaAttachments?.videoSizeLimit ?? videoBytes
        if let types = info.configuration?.mediaAttachments?.supportedTypes, !types.contains("video/mp4") { videoBytes = 0 }
    }
}

/// What an account's new posts start with, from its settings on the server.
public struct PostDefaults: Sendable, Equatable, Decodable {
    public var visibility: PostVisibility
    public init(visibility: PostVisibility) { self.visibility = visibility }

    private enum Keys: String, CodingKey { case source, privacy }
    public init(from decoder: Decoder) throws {
        let source = try decoder.container(keyedBy: Keys.self).nestedContainer(keyedBy: Keys.self, forKey: .source)
        visibility = PostVisibility(rawValue: try source.decode(String.self, forKey: .privacy)) ?? .everyone
    }
}

/// An unfinished post, kept on this device (BY). Its photos and videos are files next to it.
public struct Draft: Codable, Sendable, Identifiable, Equatable {
    public struct Media: Codable, Sendable, Equatable {
        public var file: String
        public var type: String
        public var alt: String
        /// Length of a video; nil for photos.
        public var seconds: Double?
        public init(file: String, type: String, alt: String, seconds: Double? = nil) {
            self.file = file; self.type = type; self.alt = alt; self.seconds = seconds
        }
    }
    public var id: UUID
    public var saved: Date
    /// The web address of the post it answers; nil for a new post.
    public var answers: String?
    public var account: String
    public var text: String
    public var warning: String
    public var visibility: String
    public var language: String
    public var media: [Media]
    public var poll: NewPoll?

    public init(id: UUID = UUID(), saved: Date = .now, answers: String? = nil, account: String, text: String, warning: String = "",
                visibility: PostVisibility, language: String, media: [Media] = [], poll: NewPoll? = nil) {
        self.id = id; self.saved = saved; self.answers = answers; self.account = account; self.text = text; self.warning = warning
        self.visibility = visibility.rawValue; self.language = language; self.media = media; self.poll = poll
    }
}

/// Drafts in a folder, each in its own folder with its photos or video.
public struct DraftFolder: Sendable {
    let folder: URL
    public init(_ folder: URL) { self.folder = folder }

    private func place(_ id: UUID) -> URL { folder.appending(path: id.uuidString, directoryHint: .isDirectory) }
    public func file(_ media: Draft.Media, of draft: Draft) -> URL { place(draft.id).appending(path: media.file) }

    /// Newest first.
    public func all() -> [Draft] {
        let places = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return places.compactMap { try? JSONDecoder().decode(Draft.self, from: Data(contentsOf: $0.appending(path: "draft.json"))) }
            .sorted { $0.saved > $1.saved }
    }

    /// Replaces the draft with the same ID. `media`: what to keep with it, in order. The old draft stays
    /// until the new one is complete.
    public func save(_ draft: Draft, media: [(file: UploadMedia, alt: String)]) throws {
        var draft = draft
        draft.media = []
        let fresh = folder.appending(path: "new-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
        do {
            for (n, one) in media.enumerated() {
                switch one.file {
                case .image(let image):
                    let name = "\(n)-" + image.fileName
                    try image.data.write(to: fresh.appending(path: name))
                    draft.media.append(.init(file: name, type: image.type, alt: one.alt))
                case .video(let video):
                    try FileManager.default.copyItem(at: video.file, to: fresh.appending(path: "\(n)-video.mp4"))
                    draft.media.append(.init(file: "\(n)-video.mp4", type: "video/mp4", alt: one.alt, seconds: video.seconds))
                }
            }
            try JSONEncoder().encode(draft).write(to: fresh.appending(path: "draft.json"))
            try? FileManager.default.removeItem(at: place(draft.id))
            try FileManager.default.moveItem(at: fresh, to: place(draft.id))
        } catch {
            try? FileManager.default.removeItem(at: fresh)
            throw error
        }
    }

    /// A draft's photos or video, ready to send; a video is a copy the caller deletes.
    public func media(of draft: Draft) -> [(file: UploadMedia, alt: String)] {
        draft.media.compactMap { one in
            let file = file(one, of: draft)
            if let seconds = one.seconds {
                let copy = URL.temporaryDirectory.appending(path: "video-\(UUID().uuidString).mp4")
                guard (try? FileManager.default.copyItem(at: file, to: copy)) != nil else { return nil }
                let bytes = (try? copy.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return (.video(UploadVideo(file: copy, bytes: bytes, seconds: seconds)), one.alt)
            }
            guard let data = try? Data(contentsOf: file) else { return nil }
            return (.image(UploadImage(data: data, type: one.type, fileName: one.type == "image/png" ? "photo.png" : "photo.jpg")), one.alt)
        }
    }

    public func delete(_ id: UUID) { try? FileManager.default.removeItem(at: place(id)) }
}

/// A post to send.
public struct NewPost: Sendable, Encodable, Equatable {
    public var text: String
    public var warning: String?
    public var visibility: String
    public var replyTo: String?
    public var mediaIDs: [String]
    /// "en"; nil leaves it to the server.
    public var language: String?
    public var poll: NewPoll?

    public init(text: String, warning: String? = nil, visibility: PostVisibility, replyTo: String? = nil, mediaIDs: [String] = [], language: String? = nil, poll: NewPoll? = nil) {
        self.language = language; self.poll = poll
        self.text = text; self.warning = warning; self.visibility = visibility.rawValue; self.replyTo = replyTo; self.mediaIDs = mediaIDs
    }
    enum CodingKeys: String, CodingKey {
        case text = "status", warning = "spoiler_text", visibility, replyTo = "in_reply_to_id", mediaIDs = "media_ids", language, poll
    }
}

/// A post's text as it was typed, for editing.
public struct PostSource: Sendable, Decodable, Equatable {
    public var text: String
    public var warning: String
    enum CodingKeys: String, CodingKey { case text, warning = "spoiler_text" }
}

/// An edited post. The server takes this as the whole post: photos that aren't listed are removed, the
/// sensitive mark goes when it isn't repeated, and so does a poll with its votes.
/// Who can see it can't be changed.
public struct PostEdit: Sendable, Encodable, Equatable {
    public struct AltText: Sendable, Encodable, Equatable {
        public var id: String
        public var description: String
        public init(id: String, description: String) { self.id = id; self.description = description }
    }
    public var text: String
    public var warning: String
    public var sensitive: Bool
    /// nil keeps the post's language.
    public var language: String?
    public var mediaIDs: [String]
    /// For the photos the post had before; new ones got theirs with the upload.
    public var altTexts: [AltText]
    public var poll: NewPoll?

    public init(text: String, warning: String = "", sensitive: Bool, language: String? = nil, mediaIDs: [String] = [], altTexts: [AltText] = [], poll: NewPoll? = nil) {
        self.text = text; self.warning = warning; self.sensitive = sensitive; self.language = language
        self.mediaIDs = mediaIDs; self.altTexts = altTexts; self.poll = poll
    }
    enum CodingKeys: String, CodingKey {
        case text = "status", warning = "spoiler_text", sensitive, language, mediaIDs = "media_ids", altTexts = "media_attributes", poll
    }
}

public enum ReplyText {
    /// "@dana@far.example @ben ": the author and everyone they mentioned, without the person replying.
    /// `server`: where the post was read; `account`: who replies, as "anna@demo.example".
    public static func mentions(answering post: Status, on server: String, from account: String) -> String {
        let home = account.split(separator: "@").last.map(String.init) ?? ""
        var seen: Set<String> = [account.lowercased()]
        var out = ""
        for acct in [post.account.acct] + post.mentions.map(\.acct) {
            let whole = acct.contains("@") ? acct : acct + "@" + server
            guard seen.insert(whole.lowercased()).inserted else { continue }
            let local = whole.lowercased().hasSuffix("@" + home.lowercased())
            out += "@" + (local ? String(whole.prefix { $0 != "@" }) : whole) + " "
        }
        return out
    }

    /// Characters as Mastodon counts them: links count the same whatever their length, and of
    /// "@dana@far.example" only "@dana".
    public static func length(_ text: String, warning: String = "", limits: PostLimits = .init()) -> Int {
        let short = text
            .replacing(/https?:\/\/[^\s]+/, with: String(repeating: "x", count: limits.perLink))
            .replacing(/(^|[^\w\/])(@\w[\w.\-]*)@[\w.\-]*\w/) { "\($0.output.1)\($0.output.2)" }
        return short.count + warning.count
    }
}

/// A photo ready to upload: at most 3,840 pixels on the long side, without the place it was taken,
/// the camera or any other hidden details.
public struct UploadImage: Sendable {
    public let data: Data
    public let type: String
    public let fileName: String

    /// A photo that was made ready before (drafts).
    init(data: Data, type: String, fileName: String) { self.data = data; self.type = type; self.fileName = fileName }

    public init?(_ original: Data) {
        guard let source = CGImageSourceCreateWithData(original as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3840] as CFDictionary) else { return nil }
        func encode(_ type: UTType) -> Data? {
            let out = NSMutableData()
            guard let to = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
            return CGImageDestinationFinalize(to) ? out as Data : nil
        }
        // Screenshots and drawings stay sharp as PNG, unless that gets too big.
        if CGImageSourceGetType(source) as String? == UTType.png.identifier, let png = encode(.png), png.count < 8_000_000 {
            (data, type, fileName) = (png, "image/png", "photo.png")
        } else if let jpeg = encode(.jpeg) {
            (data, type, fileName) = (jpeg, "image/jpeg", "photo.jpg")
        } else { return nil }
    }
}

extension MastodonClient {
    /// Sends the post. The same `key` again (after a lost connection) doesn't post it twice.
    public func publish(_ new: NewPost, key: String) async throws -> Status {
        try await send("/api/v1/statuses", body: try JSONEncoder().encode(new), type: "application/json", headers: ["Idempotency-Key": key])
    }

    public func source(of id: String) async throws -> PostSource { try await get("/api/v1/statuses/\(id)/source", [:]) }

    public func edit(_ id: String, to edit: PostEdit) async throws -> Status {
        try await send("/api/v1/statuses/\(id)", method: "PUT", body: try JSONEncoder().encode(edit), type: "application/json")
    }

    public func postDefaults() async throws -> PostDefaults { try await get("/api/v1/accounts/verify_credentials", [:]) }

    /// Uploads a photo and waits until the server has processed it; returns its ID.
    public func upload(_ image: UploadImage, alt: String) async throws -> String {
        let form = UploadForm(alt: alt, fileName: image.fileName, type: image.type)
        let media: UploadedMedia = try await send("/api/v2/media", body: form.head + image.data + form.tail, type: form.type)
        return try await processed(media, tries: 30, every: .seconds(1))
    }

    /// Uploads a video from its file, then waits while the server converts it, which can take minutes.
    /// `progress`: the part sent so far, 0 to 1.
    public func upload(_ video: UploadVideo, alt: String, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        let form = UploadForm(alt: alt, fileName: "video.mp4", type: "video/mp4")
        let body = try await form.file(around: video.file)
        defer { try? FileManager.default.removeItem(at: body) }
        do {
            let media: UploadedMedia = try await send("/api/v2/media", file: body, type: form.type, progress: progress)
            return try await processed(media, tries: 300, every: .seconds(3))
        } catch ClientError.http(422) {
            throw VideoProblem.refused
        }
    }

    private struct UploadedMedia: Decodable { let id: String; let url: String? }

    private func processed(_ sent: UploadedMedia, tries: Int, every pause: Duration) async throws -> String {
        var media = sent
        for _ in 0..<tries where media.url == nil {
            try await Task.sleep(for: pause)
            media = try await get("/api/v1/media/\(media.id)", [:])
        }
        guard media.url != nil else { throw ClientError.http(504) }
        return media.id
    }
}

/// The parts of an upload before and after the file.
struct UploadForm {
    private let boundary = "trendcloud-" + UUID().uuidString
    let head: Data
    var tail: Data { Data("\r\n--\(boundary)--\r\n".utf8) }
    var type: String { "multipart/form-data; boundary=\(boundary)" }

    init(alt: String, fileName: String, type: String) {
        var head = ""
        if !alt.isEmpty { head += "--\(boundary)\r\nContent-Disposition: form-data; name=\"description\"\r\n\r\n\(alt)\r\n" }
        head += "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\nContent-Type: \(type)\r\n\r\n"
        self.head = Data(head.utf8)
    }

    /// The whole upload as a file, so a large video never has to fit in memory.
    @concurrent func file(around content: URL) async throws -> URL {
        let out = URL.temporaryDirectory.appending(path: "upload-\(UUID().uuidString)")
        try head.write(to: out)
        do {
            let from = try FileHandle(forReadingFrom: content), to = try FileHandle(forWritingTo: out)
            defer { try? from.close(); try? to.close() }
            try to.seekToEnd()
            while let part = try from.read(upToCount: 1 << 20), !part.isEmpty { try to.write(contentsOf: part) }
            try to.write(contentsOf: tail)
        } catch {
            try? FileManager.default.removeItem(at: out)
            throw error
        }
        return out
    }
}
