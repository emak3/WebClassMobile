import Foundation

extension AppModel {
    // MARK: アプリ内ブラウザ

    func open(_ target: WebTarget) {
        if isDemo {
            errorMessage = "サンプル表示中は WebClass のページを開けません。"
        } else {
            webTarget = target
        }
    }

    // MARK: レポートの提出

    func submit(_ item: CourseItem) {
        if isDemo {
            errorMessage = "サンプル表示中はレポートを提出できません。"
        } else {
            submission = ReportSubmission(item: item)
        }
    }

    func submissionOpened(_ submission: ReportSubmission) async {
        await client.beginInteractive()
        await submission.open()
    }

    func openInWebClass() {
        opensWebAfterSubmission = true
        submission = nil
        quiz = nil
    }

    // MARK: 自習・テスト・アンケート

    func startQuiz(_ item: CourseItem) {
        if isDemo {
            errorMessage = "サンプル表示中は問題を開けません。"
        } else {
            quiz = QuizSession(item: item)
        }
    }

    func quizOpened(_ quiz: QuizSession) async {
        if !quiz.isEmbedded { await client.beginInteractive() }
        await quiz.open()
    }

    func quizClosed(_ closed: QuizSession) {
        guard !closed.isEmbedded else { return }
        client.endInteractive()
        finishQuiz(closed)
    }

    /// 閉じた後に、提出の状態を読み直す
    func finishQuiz(_ closed: QuizSession) {
        if opensWebAfterSubmission {
            opensWebAfterSubmission = false
            open(.item(closed.item))
        } else if closed.started, let course = syncTargets.first(where: { $0.id == closed.item.courseID }) {
            Task {
                await refreshCourse(course)
                let id = closed.item.contentsID
                guard let item = snapshot?.pages[course.id]?.items.first(where: { $0.contentsID == id }) else { return }
                if item.hasResults || item.isReport, await checkReport(item, generation: generation), let id,
                   !closed.graded || snapshot?.reports?[id]?.grade != nil { return }
                guard closed.graded else { return }
                _ = record(ReportCheck(state: .submitted, fileName: ReportCheck.answered), for: item)
            }
        }
    }

    /// 動く教材を閉じた後、進み具合や点を読み直す
    func materialPlayed(_ item: CourseItem) {
        guard let course = syncTargets.first(where: { $0.id == item.courseID }) else { return }
        Task { await refreshCourse(course) }
    }

    func submissionClosed(_ closed: ReportSubmission) {
        client.endInteractive()
        PickedFile.removeAll()
        if let quiz = closed.quiz { return finishQuiz(quiz) }
        if opensWebAfterSubmission {
            opensWebAfterSubmission = false
            open(.item(closed.item))
        } else if closed.started, let course = syncTargets.first(where: { $0.id == closed.item.courseID }) {
            Task {
                await refreshCourse(course)
                let id = closed.item.contentsID
                guard let item = snapshot?.pages[course.id]?.items.first(where: { $0.contentsID == id }) else { return }
                if let name = closed.arrivedName {
                    _ = record(ReportCheck(state: .submitted, fileName: name), for: item)
                } else {
                    await checkReport(item, generation: generation)
                }
            }
        }
    }

    func webClosed(_ target: WebTarget) {
        client.endInteractive()
        if let id = target.courseID, let course = syncTargets.first(where: { $0.id == id }) {
            Task {
                await refreshCourse(course)
                // 提出画面から戻ったときは、届いたかどうかをすぐ確かめる
                if let href = target.itemHref, let item = openTasks.first(where: { $0.courseID == id && $0.href == href }),
                   item.isReport, item.status == .opened || item.status == .empty {
                    await checkReport(item, generation: generation)
                }
            }
        }
    }
}
