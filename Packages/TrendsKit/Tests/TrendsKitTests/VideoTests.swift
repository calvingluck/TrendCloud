import AVFoundation
import Foundation
import Testing
@testable import TrendsKit

/// A short upright clip (filmed sideways, like a phone's) that says where it was made.
private func clip(seconds: Int = 2, rate: Int32 = 30) async throws -> URL {
    let file = URL.temporaryDirectory.appending(path: "clip-\(UUID().uuidString).mov")
    let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
    let place = AVMutableMetadataItem()
    place.identifier = .quickTimeMetadataLocationISO6709
    place.dataType = kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String
    place.value = "+45.0000-122.0000/" as NSString
    writer.metadata = [place]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360])
    input.transform = CGAffineTransform(rotationAngle: .pi / 2)
    let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360])
    writer.add(input)
    writer.startWriting(); writer.startSession(atSourceTime: .zero)
    for n in 0..<(seconds * Int(rate)) {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pixels.pixelBufferPool!, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        memset(CVPixelBufferGetBaseAddress(buffer!), Int32(n % 255), CVPixelBufferGetDataSize(buffer!))
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        pixels.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: rate))
    }
    input.markAsFinished()
    await writer.finishWriting()
    return file
}

@Test func videosLoseTheirLocation() async throws {
    let original = try await clip()
    defer { try? FileManager.default.removeItem(at: original) }
    #expect(try Data(contentsOf: original).range(of: Data("+45.0000-122.0000".utf8)) != nil)
    let ready = try await UploadVideo.prepare(original, maxBytes: 50_000_000)
    defer { try? FileManager.default.removeItem(at: ready.file) }
    let data = try Data(contentsOf: ready.file)
    #expect(data.range(of: Data("+45.0000-122.0000".utf8)) == nil)
    #expect(data[4..<8] == Data("ftyp".utf8) && data.count == ready.bytes && abs(ready.seconds - 2) < 0.1)
    let track = try #require(try await AVURLAsset(url: ready.file).loadTracks(withMediaType: .video).first)
    let (size, turn) = try await track.load(.naturalSize, .preferredTransform)
    let shown = size.applying(turn)
    #expect(abs(shown.height) > abs(shown.width))   // still upright
}

@Test func slowMotionIsSlowedToWhatServersTake() async throws {
    let original = try await clip(seconds: 1, rate: 240)
    defer { try? FileManager.default.removeItem(at: original) }
    let ready = try await UploadVideo.prepare(original, maxBytes: 50_000_000)
    defer { try? FileManager.default.removeItem(at: ready.file) }
    let track = try #require(try await AVURLAsset(url: ready.file).loadTracks(withMediaType: .video).first)
    #expect(try await track.load(.nominalFrameRate) <= 61)
}

@Test func videosThatCantBeSent() async throws {
    let original = try await clip()
    let text = URL.temporaryDirectory.appending(path: "no-\(UUID().uuidString).mp4")
    try Data("no".utf8).write(to: text)
    defer { for f in [original, text] { try? FileManager.default.removeItem(at: f) } }
    await #expect(throws: VideoProblem.tooBig) { try await UploadVideo.prepare(original, maxBytes: 100) }
    await #expect(throws: VideoProblem.unreadable) { try await UploadVideo.prepare(text, maxBytes: 50_000_000) }
}

@Test func uploadFileIsAForm() async throws {
    let content = URL.temporaryDirectory.appending(path: "c-\(UUID().uuidString)")
    try Data(repeating: 7, count: 2_500_000).write(to: content)
    let form = UploadForm(alt: "Waves", fileName: "video.mp4", type: "video/mp4")
    let file = try await form.file(around: content)
    defer { for f in [content, file] { try? FileManager.default.removeItem(at: f) } }
    #expect(try Data(contentsOf: file) == form.head + Data(repeating: 7, count: 2_500_000) + form.tail)
    #expect(String(decoding: form.head, as: UTF8.self).contains("name=\"description\"\r\n\r\nWaves\r\n--"))
}

@Test func videoLimitsComeFromTheServer() throws {
    func limits(_ media: String) throws -> PostLimits {
        PostLimits(try JSONDecoder().decode(InstanceInfo.self, from: Data(#"{"configuration":{"media_attachments":\#(media)}}"#.utf8)))
    }
    #expect(try limits(#"{"video_size_limit":1000,"supported_mime_types":["image/png","video/mp4"]}"#).videoBytes == 1000)
    #expect(try limits(#"{"supported_mime_types":["image/png"]}"#).videoBytes == 0)
    #expect(try limits("{}").videoBytes == 103_809_024)
}
