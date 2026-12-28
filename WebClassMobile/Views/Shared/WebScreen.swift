import SwiftUI
import WebKit

/// ログイン画面とアプリ内ブラウザの共通部分。別ウィンドウで開くページは重ねて表示する。
@Observable
final class WebController: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private(set) var stack: [WKWebView] = []
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var host = ""
    /// 最初に見せるページより前の履歴の数。そこより前へは戻さない
    var homeDepth: Int? { didSet { sync() } }
    var sharedFile: SharedFile?
    var errorMessage: String?

    /// ページではないファイルを、画面に出さず保存して表示する
    @ObservationIgnored var savesFiles = false
    /// 先生が書いた本文のページを、画面の幅と文字の大きさで見せる
    @ObservationIgnored var fitsText = false
    @ObservationIgnored var onFinish: ((WKWebView) -> Void)?
    @ObservationIgnored private var observers: [ObjectIdentifier: [NSKeyValueObservation]] = [:]
    @ObservationIgnored private var files: [ObjectIdentifier: URL] = [:]

    struct SharedFile: Identifiable { let id = UUID(); let url: URL }

    var top: WKWebView? { stack.last }

    func load(_ url: URL) {
        if stack.isEmpty {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .default()
            config.preferences.javaScriptCanOpenWindowsAutomatically = true
            config.allowsInlineMediaPlayback = true
            config.preferences.isElementFullscreenEnabled = true
            config.userContentController.addUserScript(
                WKUserScript(source: fitsText ? Scripts.readable : Scripts.theme, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
            // 画面に出さなくても、ページが幅のある配置で組まれるようにする
            push(WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 1024), configuration: config))
        }
        top?.load(URLRequest(url: url))
    }

    func back() {
        if top?.canGoBack == true { top?.goBack() } else if stack.count > 1 { pop(top) }
    }

    /// 別ウィンドウで開いたページを閉じる
    func closeTop() { pop(top) }

    private func push(_ view: WKWebView) {
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        observers[ObjectIdentifier(view)] = [
            view.observe(\.isLoading) { [weak self] _, _ in Task { @MainActor [weak self] in self?.sync() } },
            view.observe(\.canGoBack) { [weak self] _, _ in Task { @MainActor [weak self] in self?.sync() } },
            view.observe(\.url) { [weak self] _, _ in Task { @MainActor [weak self] in self?.sync() } },
        ]
        stack.append(view)
        sync()
    }

    private func pop(_ view: WKWebView?) {
        guard stack.count > 1, let view, let index = stack.firstIndex(of: view), index > 0 else { return }
        for closed in stack[index...] { observers[ObjectIdentifier(closed)] = nil }
        stack.removeSubrange(index...)
        sync()
    }

    private func sync() {
        isLoading = top?.isLoading ?? false
        canGoBack = stack.count > 1 || (top?.canGoBack ?? false) && (stack.first?.backForwardList.backList.count ?? 0) > homeDepth ?? 0
        host = top?.url?.host() ?? ""
    }

    // MARK: 別ウィンドウ

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let child = WKWebView(frame: webView.bounds, configuration: configuration)
        push(child)
        return child
    }

    func webViewDidClose(_ webView: WKWebView) { pop(webView) }

    // MARK: 読み込み

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onFinish?(webView) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        if e.code == NSURLErrorCancelled || e.domain == "WebKitErrorDomain" { return }
        errorMessage = e.localizedDescription
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.shouldPerformDownload { return .download }
        if let url = action.request.url, let scheme = url.scheme?.lowercased(), ["mailto", "tel"].contains(scheme) {
            // ページが勝手に電話やメールを開けないよう、押したときだけにする
            if action.navigationType == .linkActivated { await UIApplication.shared.open(url) }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        let type = response.response.mimeType ?? ""
        if savesFiles, response.isForMainFrame, !["text/html", "application/xhtml+xml", "text/plain", ""].contains(type) { return .download }
        return !response.canShowMIMEType || disposition.lowercased().hasPrefix("attachment") ? .download : .allow
    }

    // MARK: ダウンロード

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        guard let url = try? LocalStore.newFile(suggestedFilename) else { return nil }
        files[ObjectIdentifier(download)] = url
        return url
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let url = files.removeValue(forKey: ObjectIdentifier(download)) {
            LocalStore.protect(url)
            sharedFile = SharedFile(url: url)
        }
        // ファイルを渡すためだけに開いた、空の別ウィンドウは残さない
        if stack.count > 1, top?.url == nil || top?.backForwardList.currentItem == nil { pop(top) }
    }

    /// ログインしたまま画像を読む
    func image(_ url: URL) async -> UIImage? {
        guard let page = top?.url, url.host() == page.host(), url.scheme == page.scheme, let store = top?.configuration.websiteDataStore else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        for cookie in await store.httpCookieStore.allCookies() { config.httpCookieStorage?.setCookie(cookie) }
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        return (try? await session.data(from: url)).flatMap { UIImage(data: $0.0) }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        files[ObjectIdentifier(download)] = nil
        errorMessage = "ファイルをダウンロードできませんでした。\n\(error.localizedDescription)"
    }

    // MARK: ページからの確認ダイアログ(テストの開始や提出で使われる)

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await ask(message, from: webView, frame: frame, cancellable: false)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await ask(message, from: webView, frame: frame, cancellable: true) != nil
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        await ask(prompt, from: webView, frame: frame, cancellable: true, text: defaultText ?? "")
    }

    private func ask(_ message: String, from view: WKWebView, frame: WKFrameInfo, cancellable: Bool, text: String? = nil) async -> String? {
        let front = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard var presenter = (view.window ?? top?.window ?? front)?.rootViewController else { return nil }
        while let next = presenter.presentedViewController, !next.isBeingDismissed { presenter = next }
        return await withCheckedContinuation { continuation in
            // 埋め込まれたほかのサイトが、WebClass の確認に見せかけられないようにする
            let origin = frame.securityOrigin.host
            let alert = UIAlertController(title: origin == view.url?.host() ? nil : "\(origin) からの表示", message: message, preferredStyle: .alert)
            if let text { alert.addTextField { $0.text = text } }
            if cancellable {
                alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in continuation.resume(returning: nil) })
            }
            alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
                continuation.resume(returning: alert?.textFields?.first?.text ?? "")
            })
            presenter.present(alert, animated: true)
        }
    }
}

/// 重なりの一番上の WebView を表示する
struct WebStack: UIViewRepresentable {
    let controller: WebController
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ container: UIView, context: Context) {
        let views = controller.stack
        for old in container.subviews where !views.contains(where: { $0 === old }) { old.removeFromSuperview() }
        for view in views where view.superview !== container {
            view.frame = container.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(view)
        }
        for view in views { view.isHidden = view !== views.last }
    }
}

struct WebContainer: ViewModifier {
    @Bindable var controller: WebController
    func body(content: Content) -> some View {
        content
            .overlay { if controller.isLoading, controller.top?.url == nil { ProgressView() } }
            .sheet(item: $controller.sharedFile) { SavedFileSheet(url: $0.url) }
            .alert("読み込みエラー", isPresented: Binding(get: { controller.errorMessage != nil },
                                                  set: { if !$0 { controller.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(controller.errorMessage ?? "") }
    }
}

/// WebClass の、専用の画面がないページ
struct WebScreen: View {
    @Environment(AppModel.self) private var model
    let target: WebTarget
    @State private var controller = WebController()
    @State private var openedItem = false

    var body: some View {
        LivePageScreen(title: target.title, subtitle: target.subtitle, controller: controller, allowsBack: true) {
            await model.client.beginInteractive()
            controller.onFinish = { view in
                if !opensLater || openedItem, controller.homeDepth == nil { controller.homeDepth = view.backForwardList.backList.count }
                Task { await openItem(in: view) }
            }
            controller.load(target.url)
        }
        .onDisappear { model.webClosed(target) }
    }

    /// コースのページを経由して開くか
    private var opensLater: Bool { target.path != nil || target.itemHref?.isEmpty == false }

    /// 教材のリンクは毎回変わるので、コースページに着いてから同じ教材を探して開く
    private func openItem(in view: WKWebView) async {
        guard !openedItem, opensLater,
              let path = view.url?.path(), path.contains("/course.php/"), !path.hasSuffix("/login") else { return }
        openedItem = true
        if let next = target.path {
            view.load(URLRequest(url: Site.url(next)))
        } else if let href = target.itemHref {
            _ = try? await view.callAsyncJavaScript(Scripts.openItem, arguments: ["target": href], in: nil, contentWorld: .page)
        }
    }
}

/// 学校の接続先がまだなければ入力してから、ログインページを開く
struct LoginFlow: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isReady = School.shared.webClass != nil

    var body: some View {
        if isReady { LoginView() } else {
            NavigationStack {
                SchoolForm { isReady = true }
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる", systemImage: "xmark", role: .close) { dismiss() } } }
            }
        }
    }
}

struct LoginView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var controller = WebController()
    @State private var finished = false

    var body: some View {
        NavigationStack {
            WebStack(controller: controller)
                .ignoresSafeArea(edges: .bottom)
                .modifier(WebContainer(controller: controller))
                .navigationTitle("ログイン")
                .navigationSubtitle(controller.host)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("閉じる", systemImage: "xmark", role: .close) { dismiss() }
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button("再読み込み", systemImage: "arrow.clockwise") { controller.top?.reload() }
                    }
                }
        }
        .task {
            controller.onFinish = { view in Task { await check(view) } }
            controller.load(Site.login)
            await fill()
        }
    }

    /// 自動ログインの情報があれば入れておく。確認コードなどは利用者が続ける
    private func fill() async {
        guard let login = WebClassLogin.shared.fillable else { return }
        var sent = false
        while !finished, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(400))
            guard let view = controller.top, let step = await LoginStep.run(in: view, login, sent: sent) else { continue }
            if step.state == "sent" { sent = true }
            guard step.state == "rejected" else { continue }
            if let message = step.message, !message.isEmpty { WebClassLogin.shared.failed(ClientError.loginRejected(message)) }
            return
        }
    }

    private func check(_ view: WKWebView) async {
        guard !finished, view.url?.host() == Site.host else { return }
        let loggedIn = try? await view.evaluateJavaScript("!!document.querySelector('a[href*=\"logout.php\"]')") as? Bool
        guard loggedIn == true, !finished else { return }
        finished = true
        model.loginSucceeded()
    }
}
