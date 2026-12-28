import SwiftUI

@Observable
final class AppModel {
    /// 画面と、Siri やショートカットからの呼び出しで同じものを使う
    static let shared = AppModel()

    enum Auth { case checking, signedIn, signedOut }

    private(set) var auth: Auth = .checking
    private(set) var snapshot: Snapshot? {
        didSet {
            if snapshot?.home != oldValue?.home { Palette.assign(snapshot?.home) }
            tasks = (snapshot?.pages.values.flatMap(\.items) ?? []).filter(\.isTask)
                .sorted { ($0.end ?? .distantFuture, $0.title) < ($1.end ?? .distantFuture, $1.title) }
        }
    }
    private(set) var isLoadingHome = false
    /// 課題の一括更新の進み具合(0〜1)。nil は停止中
    private(set) var syncProgress: Double?
    private(set) var failedCourses = 0
    private(set) var syncMessage = ""
    private(set) var isDemo = false
    /// 未読メッセージの数
    var unreadMessages = 0
    /// 操作の結果として伝えるもの(アラート)
    var errorMessage: String?
    /// 更新の失敗など、手を止めずに画面内で伝えるもの
    private(set) var refreshError: String?
    var webTarget: WebTarget?
    var showsLogin = false
    /// 自動ログインの設定を開く
    var setsLogin = false
    var submission: ReportSubmission?
    var quiz: QuizSession?
    /// 提出画面を閉じた後に WebClass のページで開く
    @ObservationIgnored private var opensWebAfterSubmission = false

    @ObservationIgnored let client = WebClassClient()
    @ObservationIgnored private var generation = 0
    /// この起動中に学期を切り替えたか
    @ObservationIgnored private var changedTerm = false
    /// 確認の途中で学期が変わり、終わった後にもう一度確認するか
    @ObservationIgnored private var syncsAgain = false

    private static let cacheURL = URL.applicationSupportDirectory.appending(path: "snapshot.json")

    var home: HomePage? { snapshot?.home }
    var currentSlots: [Slot] { snapshot?.currentSlots ?? home?.slots ?? [] }

    /// 全コースの課題。画面から何度も読まれるので、内容が変わったときだけ並べ直す
    private(set) var tasks: [CourseItem] = []
    /// 受付中でまだ提出を確認できていないもの
    var openTasks: [CourseItem] { tasks.filter { $0.end != nil && !$0.isDone && !$0.isOverdue() && !$0.isUpcoming() } }

    /// 表示中の学期のコースと、受付中の課題が残っている他学期のコース
    private var syncTargets: [Course] {
        let shown = home?.allCourses ?? []
        var seen = Set(shown.map(\.id))
        let extra = openTasks.filter { seen.insert($0.courseID).inserted }
            .map { Course(id: $0.courseID, name: $0.courseName, detail: "") }
        return shown + extra
    }

    /// 3日以内に締切が来る課題。タブのバッジはこれだけを数える
    var urgentTasks: [CourseItem] { openTasks.filter { $0.end!.timeIntervalSinceNow < 3 * 86_400 } }

    /// 提出したかどうかを回答ページで確かめる、受付中のレポート
    private var reportTargets: [CourseItem] {
        openTasks.filter { item in
            guard item.isReport, !item.needsResubmission, item.status == .opened || item.status == .empty,
                  let id = item.contentsID else { return false }
            guard let check = snapshot?.reports?[id], check.execCount == item.execCount else { return true }
            return check.state != .submitted && (check.checkedAt ?? .distantPast).timeIntervalSinceNow < -3600
        }
    }

    /// 結果を1問ずつ読んで確かめる自習やテスト。締切が過ぎたものも、変わりがない限り一度だけ読む
    private var quizTargets: [CourseItem] {
        tasks.filter { item in
            guard item.hasResults, item.end != nil, !item.isUpcoming(), item.status != .pending, (item.execCount ?? 1) > 0,
                  let id = item.contentsID else { return false }
            guard let check = snapshot?.reports?[id], check.execCount == item.execCount, item.score == nil || check.score == item.score,
                  check.grade != nil || check.state == .unclear else { return true }
            // 採点待ちのものと読み取れなかったものは、一日おいて見直す
            guard check.state == .unclear || (check.grade?.ungraded ?? 0) > 0, !item.isOverdue() else { return false }
            return (check.checkedAt ?? .distantPast).timeIntervalSinceNow < -86_400
        }
    }

    // MARK: 起動とログイン

    func start() async {
        guard auth == .checking else { return }
        if ProcessInfo.processInfo.arguments.contains("-demo") { return enterDemo() }
        restore()
        School.shared.restore()
        guard School.shared.webClass != nil else { auth = .signedOut; return }
        // 初回は待たせずにログイン案内を出す
        if snapshot == nil, !UserDefaults.standard.bool(forKey: "hasSignedIn") { auth = .signedOut; return }
        await refresh()
    }

    /// 端末に残した内容を読む。通信はしない
    func restore() {
        guard snapshot == nil, !isDemo, let data = try? Data(contentsOf: Self.cacheURL) else { return }
        snapshot = try? JSONDecoder().decode(Snapshot.self, from: data)
        snapshot?.applyReports()
    }

    func course(of item: CourseItem) -> Course {
        home?.allCourses.first { $0.id == item.courseID } ?? Course(id: item.courseID, name: item.courseName, detail: "")
    }

    func refresh() async {
        guard !isDemo else { return }
        await refreshHome()
        guard auth == .signedIn else { return }
        Task { await refreshUnread() }
        let isStale = (snapshot?.lastFullSync ?? .distantPast).timeIntervalSinceNow < -6 * 3600
        let hasMissing = home?.allCourses.contains { snapshot?.pages[$0.id] == nil } ?? false
        let targets = reportTargets
        if isStale || hasMissing || targets.contains(where: { $0.execCount == nil }) { startSync() }
        else if !targets.isEmpty || !quizTargets.isEmpty { startSync(coursesToo: false) }
    }

    /// 自動ログインが使えるならそれで、使えないときや足りないときはログインページで
    func signInAgain() async {
        let login = WebClassLogin.shared
        guard login.isOn else { showsLogin = true; return }
        login.retryNow()
        await refresh()
        if auth == .signedOut { showsLogin = true }
    }

    /// アプリに戻ったとき。裏で切れていたログインを、押されるのを待たずにつなぎ直す
    func reconnect() async {
        School.shared.restore()
        WebClassLogin.shared.reload()
        guard auth == .signedOut, snapshot != nil, WebClassLogin.shared.usable != nil else { return }
        await refresh()
    }

    func loginSucceeded() {
        showsLogin = false
        auth = .signedIn
        WebClassLogin.shared.resume()
        Task { await refresh() }
    }

    func signOut() async {
        generation += 1
        changedTerm = false
        syncsAgain = false
        syncProgress = nil
        if !isDemo { await client.signOut() }
        try? FileManager.default.removeItem(at: Self.cacheURL)
        UserDefaults.standard.removeObject(forKey: "hasSignedIn")
        snapshot = nil
        SpotlightIndex.clear()
        SearchLibrary.shared.clear()
        Notifier.shared.clear()
        WebClassLogin.shared.forget()
        unreadMessages = 0
        refreshError = nil
        isDemo = false
        auth = .signedOut
    }

    func enterDemo() {
        isDemo = true
        snapshot = SampleData.snapshot
        auth = .signedIn
    }

    // MARK: 更新

    func refreshHome() async {
        await loadHome { try await self.client.home() }
    }

    func refreshUnread() async {
        let current = generation
        guard !isDemo, let list = try? await client.messages(.inbox, course: nil), current == generation else { return }
        unreadMessages = list.unread ?? 0
        Notifier.shared.sawMessages(list.messages)
    }

    func selectTerm(year: String, semester: String) async {
        guard !isDemo else { return }
        changedTerm = true
        await loadHome { try await self.client.selectTerm(year: year, semester: semester) }
        if syncProgress == nil { startSync() } else { syncsAgain = true }
    }

    private func loadHome(_ load: () async throws -> HomePage) async {
        guard !isLoadingHome else { return }
        let current = generation
        isLoadingHome = true
        defer { isLoadingHome = false }
        do {
            let home = try await load()
            guard current == generation else { return }
            var next = snapshot ?? Snapshot(home: home)
            next.home = home
            if !changedTerm { next.currentSlots = home.slots }
            // 別の学期を表示しても受付中の課題を見落とさないよう、他学期の分も一定期間は残す
            let ids = Set(home.allCourses.map(\.id))
            next.pages = next.pages.filter { ids.contains($0.key) || $0.value.updatedAt.timeIntervalSinceNow > -30 * 86_400 }
            snapshot = next
            auth = .signedIn
            refreshError = nil
            UserDefaults.standard.set(true, forKey: "hasSignedIn")
            save()
        } catch {
            guard current == generation else { return }
            handle(error)
        }
    }

    func refreshCourse(_ course: Course) async {
        guard !isDemo else { return }
        let current = generation
        do {
            let page = try await client.course(course)
            guard current == generation else { return }
            store(page, for: course.id)
            save()
        } catch {
            guard current == generation else { return }
            handle(error)
        }
    }

    /// 全コースを一つずつ読み、課題をまとめる
    func startSync(coursesToo: Bool = true) {
        guard !isDemo, syncProgress == nil else { return }
        let courses = coursesToo ? syncTargets : []
        guard !coursesToo || !courses.isEmpty else { return }
        let current = generation
        syncProgress = 0
        if coursesToo { failedCourses = 0 }
        syncMessage = "全コースの課題を確認しています"
        Task {
            var failed = 0
            for (index, course) in courses.enumerated() {
                do {
                    let page = try await client.course(course)
                    guard current == generation else { return }
                    store(page, for: course.id)
                } catch ClientError.needsLogin {
                    guard current == generation else { return }
                    syncProgress = nil
                    return handle(ClientError.needsLogin)
                } catch {
                    guard current == generation else { return }
                    failed += 1
                }
                syncProgress = Double(index + 1) / Double(courses.count)
                // サーバーに負荷をかけないよう間隔を空ける
                try? await Task.sleep(for: .milliseconds(500))
                guard current == generation else { return }
            }
            if coursesToo {
                failedCourses = failed
                if failed < courses.count { snapshot?.lastFullSync = .now }
                save()
            }
            await checkReports(reportTargets + quizTargets, generation: current)
            guard current == generation else { return }
            syncProgress = nil
            save()
            if syncsAgain {
                syncsAgain = false
                startSync()
            }
        }
    }

    private func store(_ page: CoursePage, for id: String) {
        snapshot?.pages[id] = page
        snapshot?.applyReports()
    }

    /// 回答ページを一つずつ間隔を空けて読む。読めなかったものは「要確認」のまま残す
    private func checkReports(_ items: [CourseItem], generation current: Int) async {
        guard !items.isEmpty else { return }
        syncMessage = "提出の状態を確認しています"
        syncProgress = 0
        var failures = 0
        for (index, item) in items.sorted(by: { ($0.isOverdue() ? 1 : 0, $0.courseID) < ($1.isOverdue() ? 1 : 0, $1.courseID) }).enumerated() {
            await checkReport(item, generation: current) ? (failures = 0) : (failures += 1)
            guard current == generation, failures < 3 else { return }
            syncProgress = Double(index + 1) / Double(items.count)
            try? await Task.sleep(for: .seconds(1))
            guard current == generation else { return }
        }
    }

    @discardableResult
    private func checkReport(_ item: CourseItem, generation current: Int) async -> Bool {
        guard let id = item.contentsID,
              var check = try? await item.hasResults ? client.quizCheck(courseID: item.courseID, contentsID: id, strict: false)
                : client.report(courseID: item.courseID, contentsID: id), current == generation else { return false }
        // 問題が複数あるレポートや文章で答えるレポートは、ファイルだけではわからない
        if item.isReport, check.state == .unclear,
           let detail = try? await client.quizCheck(courseID: item.courseID, contentsID: id, strict: true) {
            guard current == generation else { return false }
            check = detail
        }
        return record(check, for: item)
    }

    private func record(_ result: ReportCheck, for item: CourseItem) -> Bool {
        guard let id = item.contentsID else { return false }
        var check = result
        check.files = nil
        check.execCount = item.execCount
        check.score = item.score
        check.checkedAt = .now
        // 読み出しと書き込みが重ならないよう、写しを直してから戻す
        guard var next = snapshot else { return false }
        var reports = next.reports ?? [:]
        reports[id] = check
        next.reports = reports
        next.applyReports()
        snapshot = next
        save()
        return true
    }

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
    private func finishQuiz(_ closed: QuizSession) {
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

    private func handle(_ error: Error) {
        if case ClientError.needsLogin = error {
            auth = .signedOut
        } else {
            if auth == .checking { auth = snapshot == nil ? .signedOut : .signedIn }
            if snapshot == nil { errorMessage = error.localizedDescription } else { refreshError = error.localizedDescription }
        }
    }

    private func save() {
        guard !isDemo, let snapshot, let data = try? JSONEncoder().encode(snapshot) else { return }
        LocalStore.write(data, to: Self.cacheURL)
        SpotlightIndex.update(tasks: tasks, courses: snapshot.home.allCourses)
        Notifier.shared.update(self)
    }
}
