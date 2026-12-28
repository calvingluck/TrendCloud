import AVKit
import SwiftUI
import TrendsKit

/// Marks a video's still picture.
struct PlaySymbol: View {
    var size: CGFloat = 52
    var body: some View {
        Image(systemName: "play.circle.fill")
            .font(.system(size: size))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, .black.opacity(0.55))
            .accessibilityHidden(true)
    }
}

/// A video on the images page, as wide as the page but never taller than the window. Only the one that
/// was tapped starts by itself.
struct WideVideo: View {
    let video: PostImage
    let place: String
    let starts: Bool
    let maxHeight: CGFloat
    @State private var player: AVPlayer?
    @State private var looper: AVPlayerLooper?
    @State private var still: CGImage?
    @State private var failed = false
    /// What the reader's server said instead of giving the video.
    @State private var problem: ImageLoader.Problem?
    /// Plays the video from the server it was posted on.
    @State private var usesSource = false
    @AppStorage(SourceChoice.key) private var always = false
    private var allowed: Bool { SourceChoice.shared.allows(video, always: always) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            film
            if let problem, player == nil {
                SourceNote(problem: problem, sources: [video.source]) {
                    SourceChoice.shared.allow([video])
                    usesSource = true
                    play()
                }
                .padding(.horizontal)
                .padding(.vertical, 4)
            }
        }
    }

    private var film: some View {
        let shape = video.aspect ?? 16 / 9
        return ZStack {
            Rectangle().fill(.black)
            if failed {
                VStack(spacing: 10) {
                    Text("This video can't be played here.").foregroundStyle(.white)
                    Link("Open in Browser", destination: video.full).buttonStyle(.borderedProminent)
                }
                .padding()
            } else if let player {
                PlayerView(player: player)
                    .accessibilityLabel(place + video.spoken)
            } else {
                Button(action: play) {
                    ZStack {
                        if let still { Image(decorative: still, scale: 1).resizable().scaledToFit() }
                        PlaySymbol(size: 64)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play. " + place + video.spoken)
                .accessibilityValue(video.length ?? "")
            }
        }
        .aspectRatio(shape, contentMode: .fit)
        .frame(maxWidth: maxHeight * shape)
        .frame(maxWidth: .infinity)
        .task {
            if starts { play() } else if !video.lacksPreview { still = await ImageLoader.load(video.url, or: allowed ? video.sourcePreview : nil, maxPixels: 2000).image }
        }
        .task(id: player.map(ObjectIdentifier.init)) {
            // WebM and damaged files: say so instead of showing a black box.
            while let player, !Task.isCancelled {
                if player.currentItem?.status == .failed {
                    var said = await ImageLoader.problem(at: usesSource ? video.source ?? video.full : video.full)
                    guard !Task.isCancelled else { return }
                    if usesSource { said?.offersSource = false }
                    let again = said != nil && !usesSource && allowed && video.source != nil
                    problem = said
                    failed = said == nil
                    self.player = nil
                    if again { usesSource = true; play() }
                    return
                }
                if player.currentItem?.status == .readyToPlay { return }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    private func play() {
        guard player == nil else { return }
        let item = AVPlayerItem(url: address)
        let loops = video.video?.loops == true
        #if os(iOS)
        // A video that was tapped is heard even with the ringer off; a GIF doesn't stop music.
        try? AVAudioSession.sharedInstance().setCategory(loops ? .ambient : .playback)
        #endif
        if loops {
            let queue = AVQueuePlayer()
            queue.isMuted = true
            looper = AVPlayerLooper(player: queue, templateItem: item)
            player = queue
        } else {
            player = AVPlayer(playerItem: item)
        }
        player?.play()
    }

    private var address: URL {
        #if DEBUG
        // The pretend server's videos: the player doesn't ask DemoServer.
        if AccountStore.isDemo, let path = UserDefaults.standard.string(forKey: "demoVideo") { return URL(filePath: path) }
        #endif
        return usesSource ? video.source ?? video.full : video.full
    }
}

/// The system's player with its own controls, full screen included. Stops when its page closes, but not
/// when it goes full screen.
#if os(iOS)
private struct PlayerView: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let view = AVPlayerViewController()
        view.player = player
        return view
    }
    func updateUIViewController(_ view: AVPlayerViewController, context: Context) {}
    static func dismantleUIViewController(_ view: AVPlayerViewController, coordinator: ()) {
        view.player?.pause()
        view.player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
#else
private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.showsFullScreenToggleButton = true
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
#endif
