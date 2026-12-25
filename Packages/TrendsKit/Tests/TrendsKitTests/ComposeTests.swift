import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TrendsKit

@Test func replyMentionsEveryoneButMe() {
    func text(_ author: String, _ mentions: [String], on server: String, from me: String) -> String {
        ReplyText.mentions(answering: Status(id: "1", createdAt: .now, language: nil, content: "", account: Account(id: "a", acct: author),
                                             mentions: mentions.map { Mention(id: $0, acct: $0) }), on: server, from: me)
    }
    #expect(text("dana@far.example", ["anna", "ben", "Dana@far.example"], on: "demo.example", from: "anna@demo.example") == "@dana@far.example @ben ")
    // Read on another server: its local names get their server, mine lose it.
    #expect(text("carl", ["anna@demo.example", "ben@demo.example"], on: "far.example", from: "anna@demo.example") == "@carl@far.example @ben ")
    #expect(text("anna", [], on: "demo.example", from: "anna@demo.example") == "")
}

@Test func charactersCountLikeMastodon() {
    #expect(ReplyText.length("@dana@far.example Hi 👩‍👩‍👧") == "@dana Hi x".count)
    #expect(ReplyText.length("See https://example.com/a/very/long/address?with=many&parts=1 ok", warning: "abc") == 4 + 23 + 3 + 3)
    #expect(ReplyText.length("mail a@b.example") == 16)
}

@Test func limitsComeFromTheServer() throws {
    let info = try JSONDecoder().decode(InstanceInfo.self, from: Data(#"{"configuration":{"statuses":{"max_characters":5000,"max_media_attachments":8},"media_attachments":{"description_limit":900}}}"#.utf8))
    let limits = PostLimits(info)
    #expect(limits.characters == 5000 && limits.images == 8 && limits.perLink == 23 && limits.altText == 900)
}

@Test func newPostIsWhatMastodonExpects() throws {
    let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
    let post = NewPost(text: "Hi", warning: nil, visibility: .quiet, replyTo: "7", mediaIDs: ["m1"])
    #expect(String(decoding: try encoder.encode(post), as: UTF8.self) == #"{"in_reply_to_id":"7","media_ids":["m1"],"status":"Hi","visibility":"unlisted"}"#)
}

@Test func uploadsLoseTheirLocation() throws {
    func picture(_ w: Int, _ h: Int, _ type: UTType) -> Data {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 1, green: 0.5, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let out = NSMutableData(), to = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(to, c.makeImage()!, [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 45.0, kCGImagePropertyGPSLatitudeRef: "N"],
                                                       kCGImagePropertyOrientation: 6] as CFDictionary)
        CGImageDestinationFinalize(to)
        return out as Data
    }
    func properties(_ data: Data) -> [CFString: Any] {
        CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil) as! [CFString: Any]
    }
    let original = picture(5000, 1000, .jpeg)
    #expect(properties(original)[kCGImagePropertyGPSDictionary] != nil)
    let ready = try #require(UploadImage(original)), p = properties(ready.data)
    #expect(ready.type == "image/jpeg" && p[kCGImagePropertyGPSDictionary] == nil)
    #expect(p[kCGImagePropertyPixelHeight] as? Int == 3840 && p[kCGImagePropertyPixelWidth] as? Int == 768)   // turned upright
    let small = try #require(UploadImage(picture(300, 200, .png)))
    #expect(small.type == "image/png" && properties(small.data)[kCGImagePropertyPixelWidth] as? Int == 300)
    #expect(UploadImage(Data("no".utf8)) == nil)
}

@Test func editIsTheWholePost() throws {
    let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
    let edit = PostEdit(text: "Hi", sensitive: true, mediaIDs: ["7", "m1"], altTexts: [.init(id: "7", description: "A cat")])
    // An empty warning is sent, or the old one would stay; no language keeps the post's own.
    #expect(String(decoding: try encoder.encode(edit), as: UTF8.self)
            == #"{"media_attributes":[{"description":"A cat","id":"7"}],"media_ids":["7","m1"],"sensitive":true,"spoiler_text":"","status":"Hi"}"#)
    let source = try JSONDecoder().decode(PostSource.self, from: Data(#"{"id":"1","text":"Hi @ben","spoiler_text":"cw"}"#.utf8))
    #expect(source == PostSource(text: "Hi @ben", warning: "cw"))
    #expect(try JSONDecoder().decode(MediaAttachment.self, from: Data(#"{"id":"7","type":"image","url":null}"#.utf8)).id == "7")
}
