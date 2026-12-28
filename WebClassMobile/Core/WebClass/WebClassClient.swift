import WebKit

/// アプリが動いていた時間だけを数える。iOS に裏で止められていた間を、応答がなかった時間と間違えないため
struct ActiveClock {
    private var last = Date.now
    private(set) var seconds = 0.0
    mutating func tick() {
        let now = Date.now
        seconds += min(max(now.timeIntervalSince(last), 0), 2)
        last = now
    }
}

/// 画面に出さない WebView で WebClass を開き、内容を読み取る。
/// 自動で開くのはコース一覧とコースのトップだけ。資料は利用者が選んだときだけ開く。
/// レポートの提出ページは、提出画面用に別に作ったものだけが開く。テストは開かない。
final class WebClassClient: NSObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    var tail: Task<Void, Never>?
    var busy = false
    var interactive = 0
    /// 利用者が WebClass のページや教材を開いている
    var isInteractive: Bool { interactive > 0 }
    var failure: String?
    /// レポートの確認のために開いてあるコース
    var openedCourse: String?
    /// 提出ページが出した警告と、上書きの確認に「はい」と答えてよいか
    var alerts: [String] = []
    var allowsOverwrite = false

    /// 教材が別の画面で開いたもの
    var popup: WKWebView?
    var acceptsPopup = false
    var holdsPlayer = false

    /// ページからの確認を利用者に見せる。WebView を見せている間は警告もここから出す
    var asksUser: ((_ message: String, _ cancellable: Bool) async -> Bool)?
    var showsLive = false

    /// `isMain` が false のものは、提出画面が一時的に使う
    init(isMain: Bool = true, store: WKWebsiteDataStore = .default()) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.allowsInlineMediaPlayback = true
        // 教材は別の画面で開くものがあり、その呼び出しは押した直後とは限らない
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 1024), configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        if isMain {
            LocalStore.clearFiles()
            LocalStore.keepOutOfBackup()
        }
    }

    /// アプリ内ブラウザを使う前に呼ぶ。WebClass は開いているコースをサーバー側で覚えるため、
    /// 受験や提出の途中で裏の読み込みが割り込まないようにする。
    func beginInteractive() async {
        interactive += 1
        openedCourse = nil
        while busy { try? await Task.sleep(for: .milliseconds(50)) }
    }

    func endInteractive() { interactive = max(0, interactive - 1) }

    func signOut() async {
        webView.stopLoading()
        LocalStore.clearFiles()
        let store = WKWebsiteDataStore.default()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        webView.load(URLRequest(url: URL(string: "about:blank")!))
    }

    // MARK: 内部処理

    struct Probe: Decodable {
        let stale, complete, loggedIn, form: Bool
        let host, path: String
        let rows: Int
    }

    /// 今のページから別のページを裏で読む。ログインが切れていたら、一度だけつなぎ直して読み直す
    func read<T: Decodable>(_ type: T.Type, _ script: String, _ arguments: [String: Any], retries: Bool = true) async throws -> T {
        try await serial {
            self.openedCourse = nil
            let reconnect = { try await self.open(Site.root) { $0.loggedIn && $0.complete } }
            if self.webView.url?.host() != Site.host { try await reconnect() }
            do { return try await self.decode(type, script, arguments) } catch where retries {
                try await reconnect()
                return try await self.decode(type, script, arguments)
            }
        }
    }

    func serial<T>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = tail
        let task = Task { () throws -> T in
            await previous?.value
            while true {
                while interactive > 0 { try await Task.sleep(for: .milliseconds(300)) }
                busy = true
                defer { busy = false }
                do { return try await operation() } catch ClientError.interrupted { continue }
            }
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }

    func load(_ url: URL) async throws {
        failure = nil
        openedCourse = nil
        _ = try? await webView.evaluateJavaScript("window.__wcmStale = true")
        webView.load(URLRequest(url: url, timeoutInterval: 25))
    }

    func wait(until ready: (Probe) -> Bool) async throws {
        var clock = ActiveClock(), loginSince: Double?
        while clock.seconds < 30 {
            if interactive > 0 { webView.stopLoading(); throw ClientError.interrupted }
            if let failure { throw ClientError.network(failure) }
            try await Task.sleep(for: .milliseconds(200))
            clock.tick()
            guard let probe = try? await decode(Probe.self, Scripts.probe), !probe.stale else { continue }
            if ready(probe) { return }
            // ログイン画面に留まっているかを、自動転送と区別して判定する
            let atLogin = probe.complete && !probe.loggedIn && (probe.form || probe.host == Site.host)
            if atLogin {
                let since = loginSince ?? clock.seconds
                loginSince = since
                if clock.seconds - since > (probe.form ? 1.5 : 5) { throw ClientError.needsLogin }
            } else {
                loginSince = nil
            }
        }
        throw ClientError.timeout
    }

    func run(_ script: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await webView.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .page)
    }

    func decode<T: Decodable>(_ type: T.Type, _ script: String, _ arguments: [String: Any] = [:]) async throws -> T {
        guard let json = try await run(script, arguments) as? String else { throw ClientError.unexpectedPage }
        return try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        record(error)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        record(error)
    }
    func record(_ error: Error) {
        let e = error as NSError
        // 転送による中断はエラーではない
        if e.code == NSURLErrorCancelled || e.domain == "WebKitErrorDomain" { return }
        failure = e.localizedDescription
    }
}
