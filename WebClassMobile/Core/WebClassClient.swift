import UniformTypeIdentifiers
import WebKit

enum ClientError: LocalizedError {
    case needsLogin, timeout, interrupted, unexpectedPage, unsupported
    case network(String)
    /// 自動ログインで、ID かパスワードが受け付けられなかった
    case loginRejected(String)
    /// 自動ログインで、スマホでの確認など、利用者がその場で行う手順を求められた
    case extraStep
    /// 自動ログインで、進め方のわからない画面に着いた
    case loginStuck(String)
    /// ファイルを WebClass のページが受け付けなかった。まだ送っていない
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .needsLogin: "ログインが必要です。"
        case .timeout: "WebClass の応答がありません。通信環境を確認して、もう一度お試しください。"
        case .interrupted: "読み込みを中断しました。"
        case .unexpectedPage: "WebClass のページを読み取れませんでした。"
        case .unsupported: "この教材はアプリ内の表示に対応していません。"
        case .loginRejected(let message): message
        case .extraStep: "ログインに、確認コードの入力やスマートフォンでの承認などが必要です。「ログイン」から自分でログインしてください。"
        case .loginStuck(let page): "自動ログインが、途中の\(page.isEmpty ? "" : "「\(page)」という")画面で止まりました。"
        case .network(let message), .rejected(let message): message
        }
    }
}

/// アプリが動いていた時間だけを数える。iOS に裏で止められていた間を、応答がなかった時間と間違えないため
private struct ActiveClock {
    private var last = Date.now
    private(set) var seconds = 0.0
    mutating func tick() {
        let now = Date.now
        seconds += min(max(now.timeIntervalSince(last), 0), 2)
        last = now
    }
}

/// ログインページを一歩進めた結果
struct LoginStep: Decodable {
    let state: String
    let message, page, heading: String?
    let atSchool: Bool?

    /// ページの作りに触られないよう、ページのスクリプトとは別の場所で動かす
    static func run(in webView: WKWebView, _ login: SavedLogin, sent: Bool) async -> LoginStep? {
        guard let json = try? await webView.callAsyncJavaScript(Scripts.signIn, arguments: [
            "user": login.user, "password": login.password, "origins": WebClassLogin.origins, "sent": sent], in: nil, contentWorld: .defaultClient) as? String else { return nil }
        return try? JSONDecoder().decode(LoginStep.self, from: Data(json.utf8))
    }
}

/// 画面に出さない WebView で WebClass を開き、内容を読み取る。
/// 自動で開くのはコース一覧とコースのトップだけ。資料は利用者が選んだときだけ開く。
/// レポートの提出ページは、提出画面用に別に作ったものだけが開く。テストは開かない。
final class WebClassClient: NSObject, WKNavigationDelegate, WKUIDelegate {
    private let webView: WKWebView
    private var tail: Task<Void, Never>?
    private var busy = false
    private var interactive = 0
    /// 利用者が WebClass のページや教材を開いている
    var isInteractive: Bool { interactive > 0 }
    private var failure: String?
    /// レポートの確認のために開いてあるコース
    private var openedCourse: String?
    /// 提出ページが出した警告と、上書きの確認に「はい」と答えてよいか
    private var alerts: [String] = []
    private var allowsOverwrite = false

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
        if isMain { LocalStore.clearFiles() }
    }

    // MARK: 公開 API

    func home() async throws -> HomePage {
        try await serial { try await self.readHome() }
    }

    func selectTerm(year: String, semester: String) async throws -> HomePage {
        try await serial {
            _ = try await self.readHome()
            let ok = try await self.run(Scripts.selectTerm, ["year": year, "semester": semester]) as? Bool
            guard ok == true else { throw ClientError.unexpectedPage }
            try await self.wait { $0.loggedIn && $0.complete }
            return try await self.decode(HomePage.self, Scripts.home)
        }
    }

    func course(_ course: Course) async throws -> CoursePage {
        try await serial {
            try await self.open(Site.course(course.id)) {
                $0.complete && $0.path.contains("/course.php/\(course.id)") && !$0.path.hasSuffix("/login")
            }
            let raw = try await self.decode([RawItem].self, Scripts.course, ["courseID": course.id])
            return CoursePage(items: raw.map { $0.item(in: course) }, updatedAt: .now)
        }
    }

    /// コースのページにあるタイムラインを読む。`depth` は、過去の記録をさかのぼる回数に1を足したもの
    func timeline(_ course: Course, depth: Int) async throws -> TimelinePage {
        try await serial {
            try await self.open(Site.course(course.id)) {
                $0.complete && $0.path.contains("/course.php/\(course.id)") && !$0.path.hasSuffix("/login")
            }
            var page = try await self.settledTimeline(after: 0)
            for _ in 1..<max(depth, 1) where page.hasMore {
                guard try await self.run(Scripts.olderTimeline) as? Bool == true else { break }
                page = try await self.settledTimeline(after: page.posts.count)
            }
            return page
        }
    }

    /// 投稿は後から届くので、増えるか、読み込みの印が消えるまで待つ
    private func settledTimeline(after count: Int) async throws -> TimelinePage {
        let started = Date.now
        while true {
            try await Task.sleep(for: .milliseconds(250))
            let page = try? await self.decode(TimelinePage.self, Scripts.timeline)
            let elapsed = Date.now.timeIntervalSince(started)
            if let page {
                if !page.busy, page.posts.count > count || elapsed > 3 { return page }
                if !page.exists, elapsed > 5 { throw ClientError.unexpectedPage }
            }
            if elapsed > 20 { throw ClientError.timeout }
        }
    }

    /// 資料を開き、目次とファイルの場所を読む。`start` は説明ページの「開始」まで進める
    func material(_ item: CourseItem, start: Bool) async throws -> MaterialDocument {
        guard item.isMaterial else { throw ClientError.unsupported }
        return try await serial {
            try await self.open(Site.course(item.courseID)) {
                $0.complete && $0.path.contains("/course.php/\(item.courseID)") && !$0.path.hasSuffix("/login")
            }
            self.acceptsPopup = true
            defer { self.acceptsPopup = self.holdsPlayer }
            guard try await self.run(Scripts.openItem, ["target": item.href]) as? Bool == true else { throw ClientError.unsupported }
            let document = self.hold(try await self.waitForMaterial { _ in true })
            guard start, document.state == "info", document.canStart else { return document }
            _ = try await self.run(Scripts.startMaterial)
            return self.hold(try await self.waitForMaterial { $0.state != "info" })
        }
    }

    // MARK: SCORM などの動く教材

    /// 教材が別の画面で開いたもの
    private var popup: WKWebView?
    private var acceptsPopup = false
    private var holdsPlayer = false

    /// 動く教材を開いたら、閉じるまで裏の読み込みで別のページに移らないようにする
    private func hold(_ document: MaterialDocument) -> MaterialDocument {
        if document.state == "player", !holdsPlayer {
            holdsPlayer = true
            interactive += 1
        }
        return document
    }

    var playsInWindow: Bool { popup != nil }

    func isPlaying() async -> Bool {
        if popup != nil { return true }
        return (try? await run(EmbedScripts.player)) as? Bool ?? true
    }

    /// ページを離れる動きをさせて、教材に学習の記録を送らせる
    func closePlayer() async {
        for view in [popup, webView].compactMap({ $0 }) {
            _ = try? await view.callAsyncJavaScript(EmbedScripts.leave, arguments: [:], in: nil, contentWorld: .page)
            try? await Task.sleep(for: .milliseconds(500))
            view.load(URLRequest(url: URL(string: "about:blank")!))
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(150))
                if view.url?.absoluteString == "about:blank", !view.isLoading { break }
            }
        }
        popup = nil
        acceptsPopup = false
        if holdsPlayer {
            holdsPlayer = false
            interactive = max(0, interactive - 1)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard acceptsPopup, popup == nil else { return nil }
        let child = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 1024), configuration: configuration)
        child.uiDelegate = self
        child.navigationDelegate = self
        popup = child
        return child
    }

    func webViewDidClose(_ webView: WKWebView) { if webView === popup { popup = nil } }

    /// 自分のレポートの回答ページを読み、提出したファイルがあるかを調べる。読むだけで、提出はしない
    func report(courseID: String, contentsID: String) async throws -> ReportCheck {
        try await check(Scripts.report, courseID, ["courseID": courseID, "contentsID": contentsID])
    }

    /// 自習やテストの結果を1問ずつ読み、答え残しや点を調べる。読むだけで、教材は開かない
    func quizCheck(courseID: String, contentsID: String, strict: Bool) async throws -> ReportCheck {
        try await check(Scripts.quizCheck, courseID, ["courseID": courseID, "contentsID": contentsID, "strict": strict])
    }

    private func check(_ script: String, _ courseID: String, _ arguments: [String: Any]) async throws -> ReportCheck {
        try await serial {
            if self.openedCourse != courseID {
                try await self.open(Site.course(courseID)) {
                    $0.complete && $0.path.contains("/course.php/\(courseID)") && !$0.path.hasSuffix("/login")
                }
                self.openedCourse = courseID
            }
            do {
                return try await self.decode(ReportCheck.self, script, arguments)
            } catch {
                self.openedCourse = nil
                throw error
            }
        }
    }

    // MARK: レポートの提出

    /// 提出ページの手前まで開く。「開始」は押さない。送信後と比べるため、先に今のファイルを読む
    func openReport(_ item: CourseItem, known: ReportCheck?) async throws -> (ReportPage, [ReportFile]) {
        guard item.isReport, let id = item.contentsID else { throw ClientError.unsupported }
        var files: [ReportFile] = []
        do {
            if let known { files = known.files ?? [] }
            else { files = try await report(courseID: item.courseID, contentsID: id).files ?? [] }
        } catch let error as ClientError {
            throw error
        } catch {
            // 一度も開いていない課題には、結果のページがないことがある
            guard item.execCount == 0 else { throw ClientError.unexpectedPage }
        }
        let page = try await serial {
            try await self.open(Site.course(item.courseID)) {
                $0.complete && $0.path.contains("/course.php/\(item.courseID)") && !$0.path.hasSuffix("/login")
            }
            guard try await self.run(Scripts.openItem, ["target": item.href]) as? Bool == true else { throw ClientError.unsupported }
            return try await self.waitForReport { _ in true }
        }
        return (page, files)
    }

    func startReport() async throws -> ReportPage {
        try await serial {
            _ = try await self.run(Scripts.startMaterial)
            return try await self.waitForReport { $0.state != "info" }
        }
    }

    /// ファイルをページの欄に入れる。まだ送らない
    func attach(_ file: PickedFile) async throws {
        try await serial {
            self.alerts = []
            try await self.pass(file)
            let type = UTType(filenameExtension: file.url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            guard try await self.run(Scripts.attachFile, ["name": file.name, "type": type]) as? Bool == true else {
                throw ClientError.unexpectedPage
            }
            // ページ側の検査が終わるのを待つ
            try await Task.sleep(for: .milliseconds(800))
            if let message = self.alerts.first { throw ClientError.rejected(message) }
            guard try await self.run(Scripts.attached, ["name": file.name, "bytes": file.bytes]) as? Bool == true else {
                throw ClientError.rejected("WebClass がこのファイルを受け付けませんでした。")
            }
        }
    }

    /// 「レポート提出」を一度だけ押し、登録されたら「終了」を押す。結果は `report` で確かめる
    func sendReport(allowsOverwrite: Bool, bytes: Int) async throws {
        try await serial {
            self.alerts = []
            self.allowsOverwrite = allowsOverwrite
            defer { self.allowsOverwrite = false; self.openedCourse = nil }
            guard try await self.run(Scripts.sendReport) as? Bool == true else {
                throw ClientError.rejected("WebClass の提出ボタンが見つかりませんでした。")
            }
            let started = Date.now
            // 途中で別のページに移ると送信が止まるので、遅い回線でも送りきれるよう大きさに応じて待つ
            let limit = 90 + Double(bytes) / 100_000
            while Date.now.timeIntervalSince(started) < limit {
                try await Task.sleep(for: .milliseconds(300))
                guard let registered = try? await self.run(Scripts.reportSent) as? Bool else {
                    // 送る前に警告を出して止まった
                    if let message = self.alerts.first, Date.now.timeIntervalSince(started) > 2 { throw ClientError.rejected(message) }
                    continue
                }
                if registered {
                    _ = try? await self.run(Scripts.finishReport)
                    try await Task.sleep(for: .seconds(2))
                }
                return
            }
            throw ClientError.timeout
        }
    }

    // MARK: 自習・テスト・アンケート

    /// アプリで扱えない問題を、そのまま見せるための WebView
    var liveView: WKWebView { popup ?? webView }
    /// ページからの確認を利用者に見せる。WebView を見せている間は警告もここから出す
    var asksUser: ((_ message: String, _ cancellable: Bool) async -> Bool)?
    var showsLive = false

    func openQuiz(_ item: CourseItem) async throws -> QuizPage {
        try await serial {
            try await self.open(Site.course(item.courseID)) {
                $0.complete && $0.path.contains("/course.php/\(item.courseID)") && !$0.path.hasSuffix("/login")
            }
            guard try await self.run(Scripts.openItem, ["target": item.href]) as? Bool == true else { throw ClientError.unsupported }
            return try await self.waitForQuiz { $0.state != "closed" }
        }
    }

    func startQuiz() async throws -> QuizPage {
        try await serial {
            self.acceptsPopup = true
            defer { self.acceptsPopup = self.popup != nil }
            _ = try await self.run(Scripts.startMaterial)
            return try await self.waitForQuiz { $0.state == "question" || $0.state == "player" }
        }
    }

    /// すでに始めた教材の、問題のページが揃うのを待つ
    func startedQuiz() async throws -> QuizPage {
        try await serial { try await self.waitForQuiz { $0.state == "question" } }
    }

    func currentQuiz() async throws -> QuizPage {
        try await serial { try await self.decode(QuizPage.self, Scripts.quizPage) }
    }

    func fillQuiz(_ answers: [String: [String]]) async throws {
        try await serial { _ = try await self.run(Scripts.fillQuiz, ["answers": answers]) }
    }

    func moveQuiz(_ move: QuizSession.Move, answers: [String: [String]]) async throws -> QuizPage {
        let (command, number) = switch move {
        case .next: ("nextPage", 0)
        case .previous: ("prevPage", 0)
        case .save: ("bookmarkAndClose", 0)
        case .check: ("checkAnswer", 0)
        case .page(let number): ("setPage", number)
        }
        return try await serial { try await self.sendQuiz(command, number: number, answers: answers) { _ in true } }
    }

    /// 「採点」や「終了」を一度だけ押し、問題のページが閉じるまで待つ。教材の説明に戻ることもある
    func gradeQuiz(answers: [String: [String]]) async throws {
        try await serial { _ = try await self.sendQuiz("gradeAndClose", number: 0, answers: answers) { $0.state != "question" } }
    }

    /// 時間切れ。WebClass のページが自動で送るのを待ち、送らなければ同じ処理を一度だけ呼ぶ
    func expireQuiz(answers: [String: [String]]) async throws -> QuizPage {
        try await serial {
            self.alerts = []
            self.failure = nil
            _ = try await self.run(Scripts.expireQuiz, ["answers": answers])
            try await Task.sleep(for: .seconds(5))
            _ = try? await self.run(Scripts.forceTimeup)
            return try await self.waitForQuiz { _ in true }
        }
    }

    private func sendQuiz(_ command: String, number: Int, answers: [String: [String]],
                          accept: @escaping (QuizPage) -> Bool) async throws -> QuizPage {
        alerts = []
        failure = nil
        guard try await run(Scripts.sendQuiz, ["answers": answers, "command": command, "number": number]) as? Bool == true else {
            throw ClientError.unexpectedPage
        }
        do {
            return try await waitForQuiz(accept)
        } catch {
            _ = try? await run(Scripts.resumeQuiz)
            throw error
        }
    }

    private func waitForQuiz(_ accept: (QuizPage) -> Bool) async throws -> QuizPage {
        let started = Date.now
        var closed = 0
        while Date.now.timeIntervalSince(started) < 30 {
            if let failure { throw ClientError.network(failure) }
            if let message = alerts.first { throw ClientError.rejected(message) }
            try await Task.sleep(for: .milliseconds(200))
            guard let page = try? await decode(QuizPage.self, Scripts.quizPage) else { closed = 0; continue }
            if page.state == "login" { throw ClientError.needsLogin }
            // ページの切り替わりの途中を、終了と取り違えない
            closed = page.state == "closed" ? closed + 1 : 0
            if page.state == "closed", closed < 5 { continue }
            guard accept(page) else { continue }
            if page.ready || Date.now.timeIntervalSince(started) > 10 { return page }
        }
        throw ClientError.timeout
    }

    /// `reopens` はコースのページに戻ってから読む
    func quizResults(courseID: String, contentsID: String, reopens: Bool) async throws -> [QuizResultLink] {
        try await serial {
            if reopens {
                try await self.open(Site.course(courseID)) {
                    $0.complete && $0.path.contains("/course.php/\(courseID)") && !$0.path.hasSuffix("/login")
                }
            }
            return try await self.decode([QuizResultLink].self, Scripts.quizResults, ["courseID": courseID, "contentsID": contentsID])
        }
    }

    func quizResult(_ link: QuizResultLink) async throws -> QuizResult {
        try await serial { try await self.decode(QuizResult.self, Scripts.quizResult, ["href": link.href]) }
    }

    func quizAnswer(_ question: QuizResult.Question) async throws -> QuizAnswer {
        try await serial { try await self.decode(QuizAnswer.self, Scripts.quizAnswer, ["href": question.href]) }
    }

    func quizAnswers(_ questions: [QuizResult.Question]) async throws -> [QuizAnswer?] {
        try await serial { try await self.decode([QuizAnswer?].self, Scripts.quizAnswers, ["hrefs": questions.map(\.href)]) }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        if showsLive, let asksUser { _ = await asksUser(message, false) } else { alerts.append(message) }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        if let asksUser {
            let agreed = await asksUser(message, true)
            if !agreed, !showsLive { alerts.append("送信をやめました。") }
            return agreed
        }
        if allowsOverwrite, message.contains("上書き") { return true }
        alerts.append(message)
        return false
    }

    func notice(id: String) async throws -> NoticeDocument {
        try await serial {
            try await self.open(Site.url("information.php/post/\(id)/")) { $0.complete && $0.path.contains("/information.php/post/") }
            return try await self.decode(NoticeDocument.self, Scripts.notice)
        }
    }

    func noticeList(page: Int = 1) async throws -> NoticeList {
        try await serial {
            try await self.open(Site.url("information.php/" + (page > 1 ? "?page=\(page)" : ""))) { $0.complete && $0.path.contains("/information.php") }
            return try await self.decode(NoticeList.self, Scripts.noticeList)
        }
    }

    /// ログイン中の Cookie を使い、WebClass のファイルを一時フォルダに保存する
    func file(_ url: URL, name: String) async throws -> URL {
        guard Site.contains(url) else { throw ClientError.unsupported }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        for cookie in await WKWebsiteDataStore.default().httpCookieStore.allCookies() { config.httpCookieStorage?.setCookie(cookie) }
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var (temporary, response) = try await session.download(from: url)
        // 添付資料は、本体へのリンクが書かれた小さなページを一度挟んで渡される
        if response.mimeType == "text/html", let page = try? String(contentsOf: temporary, encoding: .utf8),
           let link = page.firstMatch(of: /href=['"](\/webclass\/download\.php\/[^'"]+)['"]/),
           let target = URL(string: link.1.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: Site.root)?.absoluteURL,
           Site.contains(target) {
            (temporary, response) = try await session.download(from: target)
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType != "text/html" else { throw ClientError.unexpectedPage }
        let destination = try LocalStore.newFile(name)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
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

    private struct Probe: Decodable {
        let stale, complete, loggedIn, form: Bool
        let host, path: String
        let rows: Int
    }

    private struct RawItem: Decodable {
        let folder, title, category, href: String
        let isNew, needsResubmission: Bool
        let start, end: String?
        let status: SubmissionStatus
        let execCount: Int?
        let score: String?

        func item(in course: Course) -> CourseItem {
            CourseItem(courseID: course.id, courseName: course.name, folder: folder, title: title,
                       category: category, href: href, isNew: isNew,
                       start: start.flatMap(Self.formatter.date), end: end.flatMap(Self.formatter.date),
                       needsResubmission: needsResubmission, status: status, execCount: execCount, score: score)
        }

        private static let formatter: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "Asia/Tokyo")
            f.dateFormat = "yyyy/MM/dd HH:mm"
            return f
        }()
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

    /// ファイルの中身をページに渡しておく
    func stage(_ file: PickedFile) async throws {
        try await serial { try await self.pass(file) }
    }

    private func pass(_ file: PickedFile) async throws {
        let handle = try FileHandle(forReadingFrom: file.url)
        defer { try? handle.close() }
        var first = true
        while let chunk = try handle.read(upToCount: 3 * 1_048_576), !chunk.isEmpty {
            _ = try await run(Scripts.attachPart, ["chunk": chunk.base64EncodedString(), "first": first])
            first = false
        }
    }

    private func readHome() async throws -> HomePage {
        try await open(Site.root) { $0.loggedIn && $0.complete }
        return try await decode(HomePage.self, Scripts.home)
    }

    /// 処理を一つずつ順番に行い、アプリ内ブラウザの使用中は待つ
    private func serial<T>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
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

    private func open(_ url: URL, ready: @escaping (Probe) -> Bool) async throws {
        do {
            try await load(url)
            try await wait(until: ready)
        } catch ClientError.needsLogin {
            // Microsoft 側のログインが残っていれば、画面を出さずに復帰できる
            let login = WebClassLogin.shared.usable
            try await load(Site.login)
            if let login {
                do { try await enter(login) } catch {
                    WebClassLogin.shared.failed(error)
                    // 利用者の操作が要るときだけ、ログインを求める
                    throw WebClassLogin.shared.problem == nil ? error : ClientError.needsLogin
                }
                WebClassLogin.shared.succeeded()
            } else {
                do { try await wait { $0.loggedIn && $0.complete } } catch ClientError.needsLogin where WebClassLogin.shared.isWaiting {
                    throw ClientError.loginStuck("")
                }
            }
            if url != Site.root {
                try await load(url)
                try await wait(until: ready)
            }
        }
    }

    func signIn(_ login: SavedLogin) async throws {
        try await serial {
            try await self.load(Site.login)
            try await self.enter(login)
        }
    }

    /// ログインページに ID とパスワードを入れ、WebClass に着くまで進める。パスワードを送るのは一度だけ
    private func enter(_ login: SavedLogin) async throws {
        var clock = ActiveClock(), sent = false, page = "", since = 0.0
        // 学校のページで止まったときの開き直し先
        var reopens = [Site.root, Site.login]
        while clock.seconds < 60 {
            if interactive > 0 { webView.stopLoading(); throw ClientError.interrupted }
            if let failure { throw ClientError.network(failure) }
            try await Task.sleep(for: .milliseconds(300))
            clock.tick()
            guard let step = await LoginStep.run(in: webView, login, sent: sent) else { continue }
            switch step.state {
            case "done": return
            case "sent": sent = true
            case "rejected":
                if let message = step.message, !message.isEmpty { throw ClientError.loginRejected(message) }
                // 理由が書かれずにもう一度聞かれただけでは、間違いとは限らない
                throw School.shared.usesSSO ? ClientError.loginStuck(step.heading ?? "") : ClientError.loginRejected("ID かパスワードが正しくありません。")
            case "extra": throw ClientError.extraStep
            default: break
            }
            // 同じ画面のまま進まないとき
            if step.state != "wait" || step.page != page { (page, since) = (step.page ?? "", clock.seconds) }
            guard !page.isEmpty, clock.seconds - since > (step.atSchool == true ? 8 : 15) else { continue }
            guard step.atSchool == true, !reopens.isEmpty else { throw ClientError.loginStuck(step.heading ?? "") }
            (page, since) = ("", clock.seconds)
            try await load(reopens.removeFirst())
        }
        throw sent ? ClientError.loginStuck("") : ClientError.timeout
    }

    private func load(_ url: URL) async throws {
        failure = nil
        openedCourse = nil
        _ = try? await webView.evaluateJavaScript("window.__wcmStale = true")
        webView.load(URLRequest(url: url, timeoutInterval: 25))
    }

    private func wait(until ready: (Probe) -> Bool) async throws {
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

    private func waitForMaterial(_ accept: (MaterialDocument) -> Bool) async throws -> MaterialDocument {
        let started = Date.now
        while Date.now.timeIntervalSince(started) < 15 {
            if interactive > 0 { webView.stopLoading(); throw ClientError.interrupted }
            if let failure { throw ClientError.network(failure) }
            try await Task.sleep(for: .milliseconds(200))
            if let document = try? await decode(MaterialDocument.self, Scripts.material), accept(document) { return document }
        }
        throw ClientError.unsupported
    }

    private func waitForReport(_ accept: (ReportPage) -> Bool) async throws -> ReportPage {
        let started = Date.now
        while Date.now.timeIntervalSince(started) < 20 {
            if let failure { throw ClientError.network(failure) }
            try await Task.sleep(for: .milliseconds(200))
            guard let page = try? await decode(ReportPage.self, Scripts.reportPage), accept(page) else { continue }
            if page.ready || Date.now.timeIntervalSince(started) > 10 { return page }
        }
        throw ClientError.unsupported
    }

    private func run(_ script: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await webView.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .page)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ script: String, _ arguments: [String: Any] = [:]) async throws -> T {
        guard let json = try await run(script, arguments) as? String else { throw ClientError.unexpectedPage }
        return try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        record(error)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        record(error)
    }
    private func record(_ error: Error) {
        let e = error as NSError
        // 転送による中断はエラーではない
        if e.code == NSURLErrorCancelled || e.domain == "WebKitErrorDomain" { return }
        failure = e.localizedDescription
    }
}
