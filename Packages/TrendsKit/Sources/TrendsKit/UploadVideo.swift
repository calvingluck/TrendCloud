import AVFoundation
import Foundation

public enum VideoProblem: Error { case unreadable, tooBig, refused }

/// A photo or a video to send with a post.
public enum UploadMedia: Sendable {
    case image(UploadImage), video(UploadVideo)
}

/// A video ready to upload: an MP4 without the place it was filmed, the camera or any other hidden details,
/// small enough for the server. The file is temporary; whoever made it deletes it.
public struct UploadVideo: Sendable {
    public let file: URL
    public let bytes: Int
    public let seconds: Double

    #if !os(watchOS)
    /// Up to 1080p, or smaller when it would be over `maxBytes`. Takes a while for long videos.
    @concurrent public static func prepare(_ original: URL, maxBytes: Int) async throws -> UploadVideo {
        let asset = AVURLAsset(url: original)
        guard let picture = try? await asset.loadTracks(withMediaType: .video).first,
              let (transform, rate) = try? await picture.load(.preferredTransform, .nominalFrameRate),
              let duration = try? await asset.load(.duration), duration.seconds > 0 else { throw VideoProblem.unreadable }
        // Only picture and sound are copied, so the location and other details in the file stay behind.
        let clean = AVMutableComposition(), whole = CMTimeRange(start: .zero, duration: duration)
        guard let to = clean.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw VideoProblem.unreadable }
        try to.insertTimeRange(whole, of: picture, at: .zero)
        to.preferredTransform = transform
        if let sound = try? await asset.loadTracks(withMediaType: .audio).first,
           let to = clean.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try to.insertTimeRange(whole, of: sound, at: .zero)
        }
        // Slow motion is filmed at up to 240 pictures a second; Mastodon refuses more than 120.
        var calmer: AVVideoComposition?
        if rate > 61 {
            var slower = try await AVVideoComposition.Configuration(for: clean)
            slower.frameDuration = CMTime(value: 1, timescale: 60)
            slower.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid   // else the film's own rate wins
            calmer = AVVideoComposition(configuration: slower)
        }

        let sizes = [AVAssetExportPreset1920x1080, AVAssetExportPreset1280x720, AVAssetExportPreset960x540, AVAssetExportPreset640x480]
        for size in sizes {
            try Task.checkCancellation()
            guard let export = AVAssetExportSession(asset: clean, presetName: size) else { continue }
            export.metadata = []
            export.metadataItemFilter = .forSharing()
            export.shouldOptimizeForNetworkUse = true
            export.videoComposition = calmer
            if size != sizes.last, let guess = try? await export.estimatedOutputFileLengthInBytes, guess > maxBytes { continue }
            let file = URL.temporaryDirectory.appending(path: "video-\(UUID().uuidString).mp4")
            do {
                try await export.export(to: file, as: .mp4)
            } catch {
                try? FileManager.default.removeItem(at: file)
                if Task.isCancelled { throw CancellationError() }
                throw VideoProblem.unreadable
            }
            let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if bytes > 0, bytes <= maxBytes { return UploadVideo(file: file, bytes: bytes, seconds: duration.seconds) }
            try? FileManager.default.removeItem(at: file)
        }
        throw VideoProblem.tooBig
    }
    #endif
}
