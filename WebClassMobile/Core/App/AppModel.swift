import SwiftUI

@Observable
final class AppModel {
    /// 画面と、Siri やショートカットからの呼び出しで同じものを使う
    static let shared = AppModel()

    enum Auth { case checking, signedIn, signedOut }

    private(set) var auth: Auth = .checking
    var snapshot: Snapshot? {
        didSet {
            if snapshot?.home != oldValue?.home { Palette.assign(snapshot?.home) }
            tasks = snapshot?.tasks ?? []
        }
    }
    private(set) var isLoadingHome = false
    /// 課題の一括更新の進み具合(0〜1)。nil は停止中
    var syncProgress: Double?
    var failedCourses = 0
    var syncMessage = ""
    private(set) var isDemo = false
    /// 未読メッセージの数
    var unreadMessages = 0 {
        // 次に起動したとき、読み終わるのを待たずに出せるよう、数だけを残す
        didSet { if !isDemo, unreadMessages != oldValue { UserDefaults.standard.set(unreadMessages, forKey: Self.unreadKey) } }
    }
    private static let unreadKey = "unreadMessages"
    @ObservationIgnored private var unreadCheckedAt = Date.distantPast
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
    @ObservationIgnored var opensWebAfterSubmission = false

    @ObservationIgnored let client = WebClassClient()
    @ObservationIgnored var generation = 0
    /// この起動中に学期を切り替えたか
    @ObservationIgnored var changedTerm = false
    /// 確認の途中で学期が変わり、終わった後にもう一度確認するか
    @ObservationIgnored var syncsAgain = false

    private static let cacheURL = URL.applicationSupportDirectory.appending(path: "snapshot.json")

    var home: HomePage? { snapshot?.home }
    var currentSlots: [Slot] { snapshot?.currentSlots ?? home?.slots ?? [] }

    /// 全コースの課題。画面から何度も読まれるので、内容が変わったときだけ並べ直す
    private(set) var tasks: [CourseItem] = []
    /// 受付中でまだ提出を確認できていないもの
    var openTasks: [CourseItem] { tasks.filter { $0.end != nil && !$0.isDone && !$0.isOverdue() && !$0.isUpcoming() } }

    /// 3日以内に締切が来る課題。タブのバッジはこれだけを数える
    var urgentTasks: [CourseItem] { openTasks.filter { $0.end!.timeIntervalSinceNow < 3 * 86_400 } }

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
        unreadMessages = UserDefaults.standard.integer(forKey: Self.unreadKey)
    }

    func course(of item: CourseItem) -> Course {
        syncTargets.first { $0.id == item.courseID } ?? Course(id: item.courseID, name: item.courseName, detail: "")
    }

    func refresh() async {
        guard !isDemo else { return }
        await refreshHome()
        guard auth == .signedIn else { return }
        Task { await refreshUnread() }
        let isStale = (snapshot?.lastFullSync ?? .distantPast).timeIntervalSinceNow < -6 * 3600
        // いつも読めないコースがあっても、開くたびに全部を読み直さない
        let isRecent = (snapshot?.lastFullSync ?? .distantPast).timeIntervalSinceNow > -3600
        let hasMissing = snapshot?.yearCourses == nil || !isRecent && syncTargets.contains { snapshot?.pages[$0.id] == nil }
        let targets = checkTargets
        if isStale || hasMissing || targets.contains(where: { $0.execCount == nil }) { startSync() }
        else if !targets.isEmpty { startSync(coursesToo: false) }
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

    /// 「今日」を開いたときに、未読の数を読み直す。起動したときはログインを確かめた後に `refresh` が読む
    func todayOpened() async {
        guard auth == .signedIn, !client.isInteractive, unreadCheckedAt.timeIntervalSinceNow < -5 else { return }
        await refreshUnread()
    }

    func refreshUnread() async {
        let current = generation
        guard !isDemo, let list = try? await client.messages(.inbox, course: nil), current == generation else { return }
        if let unread = list.unread { unreadMessages = unread }
        unreadCheckedAt = .now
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
            snapshot?.store(page, for: course.id)
            save()
        } catch {
            guard current == generation else { return }
            handle(error)
        }
    }

    func handle(_ error: Error) {
        if case ClientError.needsLogin = error {
            auth = .signedOut
        } else {
            if auth == .checking { auth = snapshot == nil ? .signedOut : .signedIn }
            if snapshot == nil { errorMessage = error.localizedDescription } else { refreshError = error.localizedDescription }
        }
    }

    func save() {
        guard !isDemo, let snapshot, let data = try? JSONEncoder().encode(snapshot) else { return }
        LocalStore.write(data, to: Self.cacheURL)
        SpotlightIndex.update(tasks: tasks, courses: snapshot.home.allCourses)
        Notifier.shared.update(self)
    }
}
