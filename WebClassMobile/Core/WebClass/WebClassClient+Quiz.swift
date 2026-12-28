import WebKit

extension WebClassClient {
    // MARK: 自習・テスト・アンケート

    /// アプリで扱えない問題を、そのまま見せるための WebView
    var liveView: WKWebView { popup ?? webView }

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

    func sendQuiz(_ command: String, number: Int, answers: [String: [String]],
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

    func waitForQuiz(_ accept: (QuizPage) -> Bool) async throws -> QuizPage {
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
}
