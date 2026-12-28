import AVFoundation
import SwiftUI

// MARK: 音声と画像

struct QuizMediaView: View {
    let client: WebClassClient
    let media: QuizMedia
    @State private var image: UIImage?
    @State private var sound = QuizSound()
    @State private var failed = false
    @State private var loading = false

    var body: some View {
        switch media.kind {
        case .image:
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: image.size.width)
                        .accessibilityLabel("問題の画像")
                } else if failed {
                    Button("画像をもう一度読み込む") { Task { await loadImage() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .task { if image == nil { await loadImage() } }
        case .audio:
            Button { Task { await toggle() } } label: {
                Label {
                    Text(failed ? "音声を読み込めません。もう一度試す" : sound.isPlaying ? "音声を止める" : "音声を再生")
                } icon: {
                    if loading { ProgressView() } else { OpticalSymbol(sound.isPlaying ? "stop.fill" : "play.fill") }
                }
            }
            .disabled(loading)
            .onDisappear { sound.stop() }
        case .video: if let url = URL(string: media.url) { LessonMediaView(url: url, kind: .video) }
        case .embed: if let url = URL(string: media.url) { EmbedView(url: url, base: Site.root) }
        }
    }

    private func file() async throws -> URL {
        guard let url = URL(string: media.url) else { throw ClientError.unsupported }
        return try await client.file(url, name: url.lastPathComponent)
    }

    private func loadImage() async {
        failed = false
        image = (try? await file()).flatMap { UIImage(contentsOfFile: $0.path()) }
        failed = image == nil
    }

    private func toggle() async {
        if sound.isPlaying { return sound.stop() }
        failed = false
        loading = true
        defer { loading = false }
        do {
            if !sound.isLoaded { try sound.load(await file()) }
            sound.play()
        } catch { failed = true }
    }
}

@Observable
final class QuizSound: NSObject, AVAudioPlayerDelegate {
    private(set) var isPlaying = false
    @ObservationIgnored private var player: AVAudioPlayer?
    var isLoaded: Bool { player != nil }

    func load(_ url: URL) throws {
        // 消音モードでも、聞き取りの問題を聞けるようにする
        try AVAudioSession.sharedInstance().setCategory(.playback, options: .duckOthers)
        player = try AVAudioPlayer(contentsOf: url)
        player?.delegate = self
    }
    func play() { isPlaying = player?.play() ?? false }
    func stop() {
        player?.stop()
        player?.currentTime = 0
        isPlaying = false
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in isPlaying = false }
    }
}
