import AVFoundation
import Observation
import SwiftUI

// Keeps the original and the converted video in sync.
@MainActor
@Observable
final class Players {
    let original: AVPlayer
    private(set) var result: AVPlayer?
    private(set) var playing = false
    private(set) var aspect: CGFloat = 16 / 9
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(url: URL) {
        original = AVPlayer(url: url)
        original.actionAtItemEnd = .pause
        observer = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: original.currentItem,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restart() }
        }
        Task { await measure(url) }
    }

    private func measure(_ url: URL) async {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let loaded = try? await track.load(.naturalSize, .preferredTransform) else { return }
        let rect = CGRect(origin: .zero, size: loaded.0).applying(loaded.1)
        if rect.width > 0, rect.height > 0 { aspect = abs(rect.width / rect.height) }
    }

    func setResult(_ url: URL?) {
        result?.pause()
        guard let url else {
            result = nil
            return
        }
        let player = AVPlayer(url: url)
        player.isMuted = true
        player.actionAtItemEnd = .pause
        player.seek(to: original.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
        if playing { player.play() }
        result = player
    }

    func toggle() {
        if playing {
            original.pause()
            result?.pause()
        } else {
            result?.seek(to: original.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
            original.play()
            result?.play()
        }
        playing.toggle()
    }

    func stop() {
        original.pause()
        result?.pause()
        playing = false
    }

    private func restart() {
        original.seek(to: .zero)
        result?.seek(to: .zero)
        if playing {
            original.play()
            result?.play()
        }
    }
}

final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct PlayerLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.videoGravity = .resizeAspect
        view.backgroundColor = .black
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

// Before/after view with a draggable split.
struct CompareView: View {
    let players: Players
    @State private var split: CGFloat = 0.5

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack {
                PlayerLayer(player: players.original)
                if let result = players.result {
                    PlayerLayer(player: result)
                        .mask(alignment: .trailing) {
                            Rectangle().frame(width: width * (1 - split))
                        }
                    Rectangle()
                        .fill(.white)
                        .frame(width: 2)
                        .position(x: width * split, y: proxy.size.height / 2)
                    Image(systemName: "arrow.left.and.right")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .contentShape(.circle)
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("compare"))
                                .onChanged { value in
                                    split = min(max(value.location.x / max(width, 1), 0.02), 0.98)
                                }
                        )
                        .position(x: width * split, y: proxy.size.height / 2)
                        .accessibilityLabel("Comparison split")
                }
            }
            .overlay(alignment: .bottomLeading) {
                if players.result != nil { tag("Original").padding(10) }
            }
            .overlay(alignment: .bottomTrailing) {
                if players.result != nil { tag("HDR10").padding(10) }
            }
            .overlay(alignment: .topTrailing) {
                Button {
                    players.toggle()
                } label: {
                    Image(systemName: players.playing ? "pause.fill" : "play.fill")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .padding(10)
                .accessibilityLabel(players.playing ? "Pause" : "Play")
            }
            .coordinateSpace(.named("compare"))
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassEffect(.regular, in: .capsule)
    }
}
