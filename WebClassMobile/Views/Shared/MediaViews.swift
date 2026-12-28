import AVKit
import SwiftUI
import WebKit

enum MediaKind: String, Decodable, Hashable {
    case video, audio

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "mp4", "m4v", "mov", "m3u8": self = .video
        case "mp3", "m4a", "wav", "aac": self = .audio
        default: return nil
        }
    }
}

/// 動画や音声を読み込みながら再生する。WebClass のファイルは、ログインしたまま読む
@Observable
final class LessonMedia {
    private(set) var player: AVPlayer?
    private(set) var failed = false
    private(set) var isPlaying = false
    private(set) var time = 0.0
    private(set) var duration = 0.0
    private(set) var aspect: CGFloat = 16 / 9
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var ticker: Any?

    func load(_ url: URL) async {
        failed = false
        // 消音モードでも、授業の音声を聞けるようにする
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        let store = WKWebsiteDataStore.default().httpCookieStore
        let host = url.host() ?? ""
        let cookies = await store.allCookies().filter { host == $0.domain || host.hasSuffix($0.domain.hasPrefix(".") ? $0.domain : ".\($0.domain)") }
        if await open(AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: cookies])) { return }
        guard !Task.isCancelled else { return }
        // 途中から読めないサーバーでは、全体を保存してから再生する
        if let file = await Self.download(url, cookies: cookies), await open(AVURLAsset(url: file)) { return }
        failed = !Task.isCancelled
    }

    private func open(_ asset: AVURLAsset) async -> Bool {
        guard let (length, playable) = try? await asset.load(.duration, .isPlayable), playable else { return false }
        // 途中から読めないサーバーでは長さがわからず、位置も動かせない。全体を保存する方法に切り替える
        if !asset.url.isFileURL, asset.url.pathExtension.lowercased() != "m3u8", !(length.seconds.isFinite && length.seconds > 0) { return false }
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) {
            let shown = size.applying(transform)
            if shown.height != 0 { aspect = max(0.5, abs(shown.width / shown.height)) }
        }
        let item = AVPlayerItem(asset: asset), player = AVPlayer(playerItem: item)
        duration = length.seconds.isFinite ? length.seconds : 0
        observers = [player.observe(\.timeControlStatus) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor [weak self] in self?.isPlaying = playing }
        }]
        ticker = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] now in
            Task { @MainActor [weak self] in self?.time = now.seconds }
        }
        self.player = player
        return true
    }

    private static func download(_ url: URL, cookies: [HTTPCookie]) async -> URL? {
        let config = URLSessionConfiguration.ephemeral
        for cookie in cookies { config.httpCookieStorage?.setCookie(cookie) }
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        guard let (file, response) = try? await session.download(from: url), (response as? HTTPURLResponse)?.statusCode == 200,
              response.mimeType != "text/html" else { return nil }
        let name = response.suggestedFilename ?? url.lastPathComponent
        guard let target = try? LocalStore.newFile(name) else { return nil }
        guard (try? FileManager.default.moveItem(at: file, to: target)) != nil else { return nil }
        LocalStore.protect(target)
        return target
    }

    func toggle() {
        guard let player else { return }
        if isPlaying { player.pause() } else {
            if duration > 0, time >= duration - 0.3 { player.seek(to: .zero) }
            player.play()
        }
    }
    func seek(_ seconds: Double) {
        time = seconds
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    func pause() { player?.pause() }
}

/// 一覧の中や1画面に置く再生部品
struct LessonMediaView: View {
    let url: URL
    let kind: MediaKind
    var title = ""
    /// 画面いっぱいに置く
    var fills = false
    @State private var media = LessonMedia()

    var body: some View {
        Group {
            if media.failed {
                Button("再生できませんでした。もう一度試す") { Task { await media.load(url) } }
            } else if let player = media.player {
                if kind == .video {
                    PlayerController(player: player)
                        .aspectRatio(fills ? nil : media.aspect, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: fills ? 0 : 12))
                        .accessibilityLabel(title.isEmpty ? "動画" : title)
                } else { sound }
            } else {
                ProgressView(kind == .video ? "動画を読み込んでいます" : "音声を読み込んでいます").frame(maxWidth: .infinity, minHeight: kind == .video ? 160 : 44)
            }
        }
        .task { if media.player == nil { await media.load(url) } }
    }

    private var sound: some View {
        HStack(spacing: 12) {
            Button { media.toggle() } label: {
                OpticalSymbol(media.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(media.isPlaying ? "一時停止" : "再生")
            VStack(alignment: .leading, spacing: 0) {
                if !title.isEmpty { Text(title) }
                Slider(value: Binding { min(media.time, media.duration) } set: { media.seek($0) }, in: 0...max(media.duration, 0.1))
                    .accessibilityLabel("再生位置").accessibilityValue(Self.clock(media.time))
                Text("\(Self.clock(media.time)) / \(Self.clock(media.duration))").font(.footnote).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .frame(maxHeight: fills ? .infinity : nil)
        .padding(fills ? 24 : 0)
        .onDisappear { media.pause() }
    }

    private static func clock(_ seconds: Double) -> String {
        let value = seconds.isFinite ? Int(seconds) : 0
        return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) : String(format: "%d:%02d", value / 60, value % 60)
    }
}

/// iOS 標準の再生画面。全画面表示と、ほかのアプリの上での再生も使える
private struct PlayerController: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        return controller
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: ()) { controller.player?.pause() }
}

// MARK: ほかのサイトの埋め込み

/// YouTube やフォームなど、ほかのサイトの部品。その部分だけを画面の中に置く
struct EmbedView: View {
    let url: URL
    let base: URL?
    var title = ""
    var size = CGSize(width: 16, height: 9)
    @State private var expanded = false

    /// 動画のサイトは全画面のボタンを自分で持っている
    private var isVideo: Bool { (url.host() ?? "").contains(/youtube|youtu\.be|vimeo|nicovideo/) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty { Text(title) }
            EmbedPage(url: url, base: base)
                .aspectRatio(max(0.75, min(2.4, size.width / max(size.height, 1))), contentMode: .fit)
                .clipShape(.rect(cornerRadius: 12))
            if !isVideo {
                Button("大きく表示", systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }.buttonStyle(.borderless)
            }
        }
        .fullScreenCover(isPresented: $expanded) {
            NavigationStack {
                EmbedPage(url: url, base: nil).ignoresSafeArea(edges: .bottom)
                    .navigationTitle(title.isEmpty ? "埋め込みの内容" : title)
                    .navigationSubtitle(url.host() ?? "")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる", systemImage: "xmark", role: .close) { expanded = false } } }
            }
        }
    }
}

private struct EmbedPage: UIViewRepresentable {
    let url: URL
    /// 埋め込まれていたページ。埋め込み先が、許されたページからの表示かを確かめるために使う
    let base: URL?

    func makeCoordinator() -> Popups { Popups() }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.preferences.isElementFullscreenEnabled = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.uiDelegate = context.coordinator
        // 「javascript:」などを、WebClass のページとして動かさない
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { return view }
        if let base {
            let address = url.absoluteString.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            view.scrollView.isScrollEnabled = false
            view.loadHTMLString("""
            <!DOCTYPE html><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">\
            <style>html,body{margin:0;height:100%;overflow:hidden}iframe{border:0;width:100%;height:100%;display:block}</style>\
            <iframe src="\(address)" allow="autoplay; fullscreen; encrypted-media; picture-in-picture" allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe>
            """, baseURL: base)
        } else { view.load(URLRequest(url: url)) }
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Popups: NSObject, WKUIDelegate {
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url, ["http", "https"].contains(url.scheme) { UIApplication.shared.open(url) }
            return nil
        }
    }
}

// MARK: 動く教材

/// 裏で動かしているページを、そのまま画面に出す。ページの状態は変わらない。
/// 幅が狭いと WebClass が別のページに移すので、広いまま縮めて表示する
struct LiveHost: UIViewRepresentable {
    let view: WKWebView
    /// 画面の幅でそのまま組ませる
    var fits = false

    func makeUIView(context: Context) -> Host { Host(view, fits: fits) }
    func updateUIView(_ host: Host, context: Context) {}
    static func dismantleUIView(_ host: Host, coordinator: ()) { host.release() }

    final class Host: UIScrollView, UIScrollViewDelegate {
        private let web: WKWebView
        private var fitted = CGSize.zero

        private let fits: Bool

        init(_ web: WKWebView, fits: Bool) {
            (self.web, self.fits) = (web, fits)
            super.init(frame: .zero)
            delegate = self
            contentInsetAdjustmentBehavior = .never
            backgroundColor = .systemBackground
            addSubview(web)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != fitted, bounds.width > 0 else { return }
            fitted = bounds.size
            let width = fits ? bounds.width : max(800, bounds.width), scale = bounds.width / width
            zoomScale = 1
            // 画面の幅で組んだページは、ページ自身が拡大できる
            maximumZoomScale = fits ? scale : 1.5
            minimumZoomScale = scale
            web.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height / scale)
            contentSize = web.frame.size
            zoomScale = scale
        }
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { web }

        func release() {
            guard web.superview === self else { return }
            web.transform = .identity
            web.removeFromSuperview()
            web.frame = CGRect(x: 0, y: 0, width: 1024, height: 1024)
        }
    }
}

/// ページの中で動く図や模型を、その部分だけ大きく開く
struct LiveRegionRow: View {
    let id: String
    let title: String
    var least: CGFloat = 0
    let view: () -> WKWebView?
    @State private var isOpen = false

    private var name: String { title.isEmpty ? "動く教材" : title }

    var body: some View {
        Button { isOpen = true } label: {
            HStack {
                Label { Text("\(name)を開く").foregroundStyle(Color.primary) } icon: { OpticalSymbol("hand.tap") }
                Spacer()
                OpticalSymbol("chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Color(.tertiaryLabel)).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .fullScreenCover(isPresented: $isOpen) {
            NavigationStack {
                Group { if let web = view() { FocusedPage(view: web, id: id, least: least) } }
                    .navigationTitle(name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる", systemImage: "xmark", role: .close) { isOpen = false } } }
            }
        }
    }
}

/// ページの一部だけを見せる。`id` が空なら SCORM などの教材の枠
struct FocusedPage: View {
    let view: WKWebView
    var id = ""
    /// false なら、周りの目次なども含めて見せる
    var least: CGFloat = 0
    var isFocused = true
    /// 教材だけの別画面。WebClass の枠がないので、画面の幅に合わせて組める
    var isWindow = false

    var body: some View {
        GeometryReader { proxy in
            LiveHost(view: view, fits: isWindow || !id.isEmpty)
                .task(id: "\(isFocused)|\(Int(proxy.size.width))|\(ObjectIdentifier(view))") {
                    if isWindow {
                        while !Task.isCancelled {
                            _ = try? await view.callAsyncJavaScript(EmbedScripts.fitWindow, arguments: ["width": max(320, proxy.size.width)], in: nil, contentWorld: .page)
                            try? await Task.sleep(for: .seconds(1))
                        }
                        return
                    }
                    guard isFocused else { return await restore() }
                    // 教材が次のページに移ったときも、同じ見せ方を続ける
                    while !Task.isCancelled {
                        _ = try? await view.callAsyncJavaScript(EmbedScripts.focus, arguments: ["id": id, "width": max(320, proxy.size.width), "least": least],
                                                                in: nil, contentWorld: .page)
                        try? await Task.sleep(for: .seconds(1))
                    }
                }
        }
        .ignoresSafeArea(edges: .bottom)
        .onDisappear { Task { await restore() } }
    }

    private func restore() async {
        _ = try? await view.callAsyncJavaScript(EmbedScripts.unfocus, arguments: [:], in: nil, contentWorld: .page)
    }
}

/// SCORM などの教材の画面。閉じるときに学習の記録を送り終えるまで待つ
struct PlayerView: View {
    @Environment(\.dismiss) private var dismiss
    let client: WebClassClient
    let title: String
    let subtitle: String
    /// 記録を送り終えて閉じた後
    var onClose: () -> Void = {}
    @State private var closed = false
    @State private var showsAll = false
    @State private var ended = false
    @State private var isClosing = false
    @State private var question: Question?
    /// 途中で別の画面が開いたときに、表示を切り替えるための印
    @State private var playing: WKWebView?

    private struct Question { let message: String; let cancellable: Bool; let answer: (Bool) -> Void }

    var body: some View {
        Group {
            if ended {
                ContentUnavailableView {
                    Label("教材が終わりました", systemImage: "checkmark.circle")
                } description: { Text("学習の記録は、WebClass の成績で確認できます。") } actions: {
                    Button("完了") { close() }.buttonStyle(.glassProminent).tint(.prominent)
                }
            } else {
                FocusedPage(view: client.liveView, isFocused: !showsAll, isWindow: client.playsInWindow).id(ObjectIdentifier(playing ?? client.liveView))
            }
        }
        .overlay { if isClosing { ProgressView("学習の記録を保存しています").padding(24).glassEffect(in: .rect(cornerRadius: 20)) } }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("閉じる", systemImage: "xmark", role: .close) { close() }.disabled(isClosing)
            }
            if !client.playsInWindow { ToolbarItem(placement: .topBarLeading) {
                Button(showsAll ? "教材だけを表示" : "目次も表示", systemImage: showsAll ? "rectangle" : "sidebar.left") { showsAll.toggle() }.disabled(ended)
            } }
        }
        .alert("教材からの確認", isPresented: Binding(get: { question != nil }, set: { if !$0 { reply(false) } })) {
            if question?.cancellable == true { Button("キャンセル", role: .cancel) { reply(false) } }
            Button("OK") { reply(true) }
        } message: { Text(question?.message ?? "") }
        .interactiveDismissDisabled()
        .task {
            client.showsLive = true
            client.asksUser = { message, cancellable in
                await withCheckedContinuation { next in question = Question(message: message, cancellable: cancellable) { next.resume(returning: $0) } }
            }
            var missing = 0
            while !Task.isCancelled, !ended {
                try? await Task.sleep(for: .seconds(1))
                playing = client.liveView
                missing = await client.isPlaying() ? 0 : missing + 1
                if missing > 4 { ended = true }
            }
        }
        .onDisappear {
            reply(false)
            client.showsLive = false
            client.asksUser = nil
            // ボタンを使わずに画面が消えたときも、記録を送ってから手放す
            if !closed { Task { await client.closePlayer(); onClose() } }
        }
    }

    private func reply(_ agreed: Bool) {
        let current = question
        question = nil
        current?.answer(agreed)
    }

    private func close() {
        isClosing = true
        Task {
            await client.closePlayer()
            closed = true
            onClose()
            dismiss()
        }
    }
}
