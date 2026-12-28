import SwiftUI
import WebKit

enum GakumuError: LocalizedError {
    case needsLogin, network, unexpectedPage
    /// 理由の書かれていないエラーページ。ログインが切れたときにも返る
    case lost
    /// 学務システムが返した案内
    case site(String)
    /// ID かパスワードが受け付けられなかった
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .needsLogin: "学務システムへのログインが必要です。"
        case .network: "学務システムにつながりません。通信環境を確認して、もう一度お試しください。"
        case .lost: "学務システムでエラーが発生しました。しばらくしてから、もう一度お試しください。"
        case .unexpectedPage: "学務システムのページを読み取れませんでした。"
        case .site(let message), .rejected(let message): message.isEmpty ? "学務システムのページを読み取れませんでした。" : message
        }
    }
}

/// 学務システムを裏で読む。同じログインを使うページを同時に進めると順番が崩れるため、必ず一つずつ行う
final class GakumuClient: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private var tail: Task<Void, Never>?
    private var ready: CheckedContinuation<Void, Never>?
    private var isReady = false

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
    }

    private struct Reply<T: Decodable>: Decodable { let value: T?; let kind, message: String? }

    func call<T: Decodable>(_ type: T.Type, _ script: String, _ arguments: [String: Any] = [:]) async throws -> T {
        let previous = tail
        let task = Task { () throws -> T in
            await previous?.value
            try Task.checkCancellation()
            try await self.prepare()
            guard let json = try await self.webView.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .defaultClient) as? String
            else { throw GakumuError.unexpectedPage }
            let reply = try JSONDecoder().decode(Reply<T>.self, from: Data(json.utf8))
            if let value = reply.value { return value }
            switch reply.kind {
            case "login": throw GakumuError.needsLogin
            case "lost": throw GakumuError.lost
            case "network": throw GakumuError.network
            case "rejected": throw GakumuError.rejected(reply.message ?? "")
            case "site": throw GakumuError.site(reply.message ?? "")
            default: throw GakumuError.unexpectedPage
            }
        }
        tail = Task { _ = try? await task.value }
        do { return try await task.value }
        catch let error as GakumuError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw GakumuError.unexpectedPage }
    }

    /// 学務システムと同じ場所として扱われる空のページを用意する。サイトには何も送らない
    private func prepare() async throws {
        guard GakumuSite.isSet else { throw GakumuError.site("設定で、学務システムのアドレスを入力してください。") }
        guard !isReady else { return }
        await withCheckedContinuation { continuation in
            ready = continuation
            webView.loadHTMLString("<!DOCTYPE html><title>読み取り用</title>", baseURL: GakumuSite.root)
        }
        guard isReady else { throw GakumuError.unexpectedPage }
    }

    /// 接続先が変わったので、次に使うときに用意し直す
    func reset() { isReady = false }

    private func finish(_ success: Bool) {
        isReady = success
        ready?.resume()
        ready = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(false) }
}

@Observable
final class GakumuModel {
    enum Auth { case unknown, signedIn, signedOut }
    /// 画面と、Siri やショートカットからの呼び出しで同じものを使う
    static let shared = GakumuModel()

    private(set) var auth: Auth = .unknown
    private(set) var cache = GakumuCache()
    /// ログインするたびに増える。開いている画面が読み直すきっかけにする
    private(set) var session = 0
    private(set) var isDemo = false
    var showsLogin = false
    var webPage: GakumuPage?

    @ObservationIgnored private let client = GakumuClient()
    @ObservationIgnored private var records: [String: [AttendanceRecord]] = [:]
    @ObservationIgnored private var generation = 0
    /// 保存した ID とパスワードで自動ログインするか
    private(set) var savesLogin = SavedLogin.load(.gakumu) != nil
    /// 自動ログインの途中
    private(set) var isReconnecting = false
    /// 保存した情報が受け付けられず、自動ログインをやめた理由
    private(set) var reconnectError: String? = UserDefaults.standard.string(forKey: GakumuModel.stoppedKey)
    /// 断られた理由。残っている間は、保存した情報を送らない
    private static let stoppedKey = "gakumuLoginStopped"
    @ObservationIgnored private var reconnecting: Task<Bool, Error>?
    /// 理由のわからない失敗の後、次に自動ログインを試してよい時刻
    @ObservationIgnored private var retryAfter = Date.distantPast

    private static let cacheURL = URL.applicationSupportDirectory.appending(path: "gakumu.json")

    init() { restore() }

    /// 端末に残した内容を読む。ロック中に起動されると読めないので、使う前にもう一度試す
    func restore() {
        guard !isDemo else { return }
        let before = (hasContent, savesLogin)
        if !hasContent, let data = try? Data(contentsOf: Self.cacheURL), let saved = try? JSONDecoder().decode(GakumuCache.self, from: data) { cache = saved }
        if !savesLogin { savesLogin = SavedLogin.load(.gakumu) != nil }
        if before != (hasContent, savesLogin) { session += 1 }
    }

    var hasContent: Bool { cache.notice != nil || cache.attendance != nil || cache.grades != nil }

    func enterDemo() {
        isDemo = true
        auth = .signedIn
        cache = SampleData.gakumu
        session += 1
    }

    // MARK: ログイン

    /// `saves` なら、ログインできた ID とパスワードをキーチェーンに保存する。保存に失敗したときだけ false を返す
    @discardableResult
    func signIn(user: String, password: String, saves: Bool = false) async throws -> Bool {
        let login = SavedLogin(.gakumu, user: user, password: password)
        let notice = try await client.call(GakumuNotice.self, GakumuScripts.login, ["user": user, "password": password])
        cache.notice = notice
        auth = .signedIn
        session += 1
        save()
        resumeLogin()
        guard saves else { forgetLogin(); return true }
        savesLogin = login.save(.gakumu)
        return savesLogin
    }

    private func resumeLogin() {
        reconnectError = nil
        UserDefaults.standard.removeObject(forKey: Self.stoppedKey)
    }

    /// 保存した ID とパスワードを消す。今のログインはそのまま続く
    func forgetLogin() {
        SavedLogin.delete(.gakumu)
        savesLogin = false
    }

    /// 保存した情報でログインし直す。同時に何か所から呼ばれても、送るのは一度だけ。
    /// 保存していないときや、受け付けられなかったときは false
    private func reconnect() async throws -> Bool {
        if let reconnecting { return try await reconnecting.value }
        guard retryAfter < .now, UserDefaults.standard.string(forKey: Self.stoppedKey) == nil, let saved = SavedLogin.load(.gakumu) else { return false }
        let current = generation
        let task = Task { () throws -> Bool in
            do {
                let notice = try await client.call(GakumuNotice.self, GakumuScripts.login, ["user": saved.user, "password": saved.password])
                guard current == generation else { throw CancellationError() }
                cache.notice = notice
                auth = .signedIn
                save()
                return true
            } catch GakumuError.rejected(let message) {
                guard current == generation else { return false }
                // 間違った情報を送り続けるとアカウントが止められることがあるので、ここでやめる。
                // 受付時間外などの案内なら、情報は残して間を空ける
                if message.contains(/パスワード|ユーザ|ID|ＩＤ|アカウント|ロック/) { UserDefaults.standard.set(message, forKey: Self.stoppedKey) } else { retryAfter = .now + 30 * 60 }
                reconnectError = message
                return false
            }
        }
        reconnecting = task
        isReconnecting = true
        defer { reconnecting = nil; isReconnecting = false }
        return try await task.value
    }

    /// 学務システムのページでログインしたとき。ログインの情報はアプリ内で共有している
    func signedInOnPage() {
        auth = .signedIn
        resumeLogin()
        session += 1
    }

    /// 端末の内容を消し、学務システムからもログアウトする
    func signOut() async {
        generation += 1
        let wasSignedIn = auth == .signedIn && !isDemo
        forgetLogin()
        resumeLogin()
        cache = GakumuCache()
        records = [:]
        isDemo = false
        auth = .signedOut
        session += 1
        try? FileManager.default.removeItem(at: Self.cacheURL)
        if wasSignedIn { _ = try? await client.call(Bool.self, GakumuScripts.logout) }
    }

    func addressChanged() {
        client.reset()
        if auth == .signedOut { auth = .unknown }
        savesLogin = SavedLogin.load(.gakumu) != nil
        session += 1
    }

    // MARK: 読み取り

    private func read<T: Decodable>(_ type: T.Type, _ script: String, _ arguments: [String: Any] = [:]) async throws -> T {
        let current = generation
        do {
            let value: T
            do { value = try await client.call(type, script, arguments) } catch let error as GakumuError {
                switch error { case .needsLogin, .lost: break; default: throw error }
                guard current == generation, try await reconnect() else { throw GakumuError.needsLogin }
                value = try await client.call(type, script, arguments)
            }
            guard current == generation else { throw CancellationError() }
            auth = .signedIn
            return value
        } catch GakumuError.needsLogin {
            if current == generation { auth = .signedOut }
            throw GakumuError.needsLogin
        }
    }

    func refreshNotice() async throws {
        guard !isDemo else { return }
        cache.notice = try await read(GakumuNotice.self, GakumuScripts.menu)
        save()
    }

    func refreshAttendance() async throws {
        guard !isDemo else { return }
        cache.attendance = try await read(AttendanceList.self, GakumuScripts.attendance)
        cache.attendanceAt = .now
        records = [:]
        save()
    }

    func refreshGrades() async throws {
        guard !isDemo else { return }
        cache.grades = try await read(GradeReport.self, GakumuScripts.grades)
        cache.gradesAt = .now
        save()
    }

    func attendanceRecords(_ course: AttendanceCourse, fresh: Bool = false) async throws -> [AttendanceRecord] {
        if isDemo { return SampleData.attendanceRecords(course) }
        if !fresh, let saved = records[course.key] { return saved }
        let list = try await read([AttendanceRecord].self, GakumuScripts.attendanceRecords, ["key": course.key])
        records[course.key] = list
        return list
    }

    func week(of date: Date) async throws -> WeekPlan {
        if isDemo { return SampleData.week(of: date) }
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return try await read(WeekPlan.self, GakumuScripts.week,
                              ["year": "\(parts.year ?? 0)", "month": "\(parts.month ?? 0)", "day": "\(parts.day ?? 0)"])
    }

    /// 時間割の教室と先生を1日に一度だけ読む。休みの週は授業が載らないので、そろうまで前の週も見る
    func refreshLessons() async {
        guard !isDemo else { cache.lessons = SampleData.week(of: .now).lessons; cache.lessonsAt = .now; return }
        guard savesLogin || auth == .signedIn else { return }
        if let at = cache.lessonsAt, Calendar.current.isDateInToday(at) { return }
        var found: [WeekLesson] = []
        for back in 0..<4 {
            guard let date = Calendar.current.date(byAdding: .day, value: -7 * back, to: .now),
                  let plan = try? await week(of: date), !Task.isCancelled else { return }
            // 休講や補講の印は今週のものだけを残す
            let new = plan.lessons.filter { lesson in !found.contains { $0.day == lesson.day && $0.period == lesson.period } }
            found += back == 0 ? new : new.filter { lesson in !lesson.flags.contains { $0.contains("補講") } }.map(\.withoutFlags)
            if (0..<5).allSatisfy({ day in found.contains { $0.day == day } }) { break }
        }
        cache.lessons = found
        cache.lessonsAt = .now
        save()
    }

    /// 時間割のコマと、曜日、時限、科目名が合う授業
    func lesson(for block: LessonBlock) -> WeekLesson? {
        guard !block.course.detail.contains(/^\d{4}-/) || block.course.detail.hasPrefix("\(AcademicYear.current)-") else { return nil }
        let name = block.course.shortName.lessonKey
        guard !name.isEmpty else { return nil }
        return cache.lessons?.first {
            let other = $0.name.lessonKey
            return $0.day == block.day && block.periods.contains($0.period) && !other.isEmpty && (name.hasPrefix(other) || other.hasPrefix(name))
        }
    }

    /// これから行われる今週の休講や授業変更
    func flagsThisWeek(for block: LessonBlock) -> [String] {
        var week = Calendar(identifier: .gregorian)
        week.firstWeekday = 2
        guard let at = cache.lessonsAt, week.isDate(at, equalTo: .now, toGranularity: .weekOfYear), block.day >= DayName.today else { return [] }
        return lesson(for: block)?.flags ?? []
    }

    func lesson(path: String) async throws -> [FieldText] {
        if isDemo { return SampleData.lesson }
        return try await read([FieldText].self, GakumuScripts.lesson, ["path": path])
    }

    /// 学科や部門の選択肢は学校ごとに違うので、検索ページから読む
    func refreshDepartments() async {
        guard !isDemo, cache.departments == nil, let list = try? await read([Department].self, GakumuScripts.departments), !list.isEmpty else { return }
        cache.departments = list
        save()
    }

    func syllabusList(_ query: SyllabusQuery, page: Int) async throws -> SyllabusResults {
        if isDemo { return SampleData.syllabusResults }
        return try await read(SyllabusResults.self, GakumuScripts.syllabusList, [
            "name": query.name.trimmingCharacters(in: .whitespaces), "teacher": query.teacher.trimmingCharacters(in: .whitespaces),
            "keyword": query.keyword.trimmingCharacters(in: .whitespaces), "department": query.department, "term": query.term,
            "year": "\(query.year)", "page": page])
    }

    func syllabus(_ key: LessonKey) async throws -> Syllabus {
        if isDemo { return SampleData.syllabus }
        return try await read(Syllabus.self, GakumuScripts.syllabus, ["code": key.code, "year": key.year])
    }

    /// ログインが続いているかを確かめてから、学務システムのページを開く
    func open(_ page: GakumuPage) async throws {
        try await refreshNotice()
        webPage = page
    }

    private func save() {
        guard !isDemo, let data = try? JSONEncoder().encode(cache) else { return }
        LocalStore.write(data, to: Self.cacheURL)
    }
}

/// 登録や回答を伴うため、学務システムのページをそのまま開くもの
struct GakumuPage: Identifiable, Hashable {
    let title, path: String
    var id: String { path }
    static let registration = GakumuPage(title: "履修申請", path: "ARD010.do?REQ_PRFR_MNU_ID=MNUIDSTD010101")
    static let survey = GakumuPage(title: "授業アンケート", path: "UQA210.do?REQ_PRFR_MNU_ID=MNUIDSTD010107")
    static let documents = GakumuPage(title: "確認表・成績通知書", path: "ASD013.do?REQ_PRFR_MNU_ID=MNUIDSTD010103")
    static let login = GakumuPage(title: "学務システム", path: "CMA010.do")
}
