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
    public init() {}
    public init(_ info: InstanceInfo) {
        let s = info.configuration?.statuses
        characters = s?.maxCharacters ?? characters
        perLink = s?.charactersReservedPerURL ?? perLink
        images = s?.maxMediaAttachments ?? images
        altText = info.configuration?.mediaAttachments?.descriptionLimit ?? altText
    }
}

/// A post to send.
public struct NewPost: Sendable, Encodable, Equatable {
    public var text: String
    public var warning: String?
    public var visibility: String
    public var replyTo: String?
    public var mediaIDs: [String]

    public init(text: String, warning: String? = nil, visibility: PostVisibility, replyTo: String? = nil, mediaIDs: [String] = []) {
        self.text = text; self.warning = warning; self.visibility = visibility.rawValue; self.replyTo = replyTo; self.mediaIDs = mediaIDs
    }
    enum CodingKeys: String, CodingKey {
        case text = "status", warning = "spoiler_text", visibility, replyTo = "in_reply_to_id", mediaIDs = "media_ids"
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

    /// Uploads a photo and waits until the server has processed it; returns its ID.
    public func upload(_ image: UploadImage, alt: String) async throws -> String {
        struct Media: Decodable { let id: String; let url: String? }
        let boundary = "trendcloud-" + UUID().uuidString
        var body = Data()
        if !alt.isEmpty {
            body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"description\"\r\n\r\n\(alt)\r\n".utf8)
        }
        body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(image.fileName)\"\r\nContent-Type: \(image.type)\r\n\r\n".utf8)
        body += image.data
        body += Data("\r\n--\(boundary)--\r\n".utf8)
        var media: Media = try await send("/api/v2/media", body: body, type: "multipart/form-data; boundary=\(boundary)")
        for _ in 0..<30 where media.url == nil {
            try await Task.sleep(for: .seconds(1))
            media = try await get("/api/v1/media/\(media.id)", [:])
        }
        guard media.url != nil else { throw ClientError.http(504) }
        return media.id
    }
}
