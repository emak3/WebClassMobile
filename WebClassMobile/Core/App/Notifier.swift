import BackgroundTasks
import CryptoKit
import SwiftUI
import UserNotifications

/// 締切の前の通知と、新しい課題やお知らせなどの通知。どれもこの端末の中だけで作り、外部のサーバーは使わない
@Observable
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    static let refreshID = "dev.emak3.webclassmobile.refresh"

    struct Settings: Codable, Equatable {
        var isOn = false
        /// 締切の何秒前に知らせるか
        var leads: Set<Int> = [86_400, 10_800]
        var newItems = true, notices = true, messages = true, grades = true
        var watches: Bool { isOn && (newItems || notices || messages || grades) }
    }
    static let leads: [(seconds: Int, name: String)] = [(3 * 86_400, "3日前"), (86_400, "1日前"), (10_800, "3時間前"), (3_600, "1時間前")]

    /// 前に見た内容の印。題名などは残さず、元に戻せない形にした ID だけを持つ
    private struct Seen: Codable {
        var salt = UUID().uuidString
        var items: Set<String> = [], notices: Set<String> = [], messages: Set<String> = [], grades: Set<String> = []
        /// 提出済みと確かめた課題
        var done: Set<String> = []
        /// 一度読んだコース。初めて読むコースの教材は、新しいものとして知らせない
        var courses: [String: Date] = [:]
        /// 裏で最後に読もうとした日時。読めないコースがあっても、次はほかのコースから始める
        var tried: [String: Date]? = [:]
        var hasNotices = false, hasMessages = false, toldLogin = false
        /// 裏で最後に確認できた日時
        var checkedAt: Date?

        func mark(_ parts: String...) -> String {
            SHA256.hash(data: Data(([salt] + parts).joined(separator: "|").utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        }
        func mark(_ item: CourseItem) -> String { mark(item.courseID, item.contentsID ?? item.title) }
    }

    private(set) var settings: Settings
    /// iOS の設定で通知が切られている
    private(set) var isDenied = false
    /// 裏で最後に WebClass を確認できた日時
    private(set) var checkedAt: Date?
    @ObservationIgnored private var seen: Seen
    @ObservationIgnored private var isChecking = false
    @ObservationIgnored private var scheduling: Task<Void, Never>?
    private let center = UNUserNotificationCenter.current()
    private static let settingsKey = "notificationSettings"
    private static let seenURL = URL.applicationSupportDirectory.appending(path: "seen.json")

    override private init() {
        settings = UserDefaults.standard.data(forKey: Self.settingsKey).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        seen = (try? Data(contentsOf: Self.seenURL)).flatMap { try? JSONDecoder().decode(Seen.self, from: $0) } ?? Seen()
        checkedAt = seen.checkedAt
        super.init()
        center.delegate = self
    }

    // MARK: 設定

    /// 通知をオンにする。初めてのときだけ iOS の確認が出る
    func turnOn(_ model: AppModel) async {
        let allowed = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        isDenied = !allowed
        guard allowed else { return }
        var next = settings
        next.isOn = true
        change(next, model)
    }

    func change(_ next: Settings, _ model: AppModel) {
        settings = next
        if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: Self.settingsKey) }
        update(model)
        schedule()
        Signal.update(isOn: next.watches)
    }

    func checkPermission() async {
        let status = await center.notificationSettings().authorizationStatus
        isDenied = status == .denied
    }

    /// ログアウトしたら、予定した通知も前に見た内容の印も消す
    func clear() {
        scheduling?.cancel()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID)
        seen = Seen()
        checkedAt = nil
        Signal.update(isOn: false)
        try? FileManager.default.removeItem(at: Self.seenURL)
    }

    // MARK: アプリを使っている間

    /// 画面に出した内容を「見た」ことにし、締切の通知を予定し直す
    func update(_ model: AppModel) {
        guard !model.isDemo, let snapshot = model.snapshot else { return }
        for (id, page) in snapshot.pages { note(page.items, course: id, isDone: \.isDone) }
        seen.notices.formUnion(snapshot.home.notices.map { seen.mark($0.id) })
        seen.hasNotices = true
        if model.auth == .signedIn { seen.toldLogin = false }
        saveSeen()
        let tasks = model.tasks
        scheduling?.cancel()
        scheduling = Task {
            // 続けて更新されるときは、最後の1回だけにまとめる
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await planDeadlines(tasks, courses: nil)
        }
    }

    func sawMessages(_ list: [Message]) {
        seen.messages.formUnion(list.map { seen.mark($0.id) })
        seen.hasMessages = true
        saveSeen()
    }

    private func note(_ items: [CourseItem], course: String, isDone: (CourseItem) -> Bool) {
        for item in items {
            let mark = seen.mark(item)
            seen.items.insert(mark)
            if let grade = gradeMark(item) { seen.grades.insert(grade) }
            if isDone(item) { seen.done.insert(mark) } else { seen.done.remove(mark) }
        }
        seen.courses[course] = .now
    }

    private func gradeMark(_ item: CourseItem) -> String? {
        guard let score = item.score, score.contains(/\d/) else { return nil }
        return seen.mark(item.courseID, item.contentsID ?? item.title, score)
    }

    /// ロック中の裏の更新でも比べられるよう、題名などを含まないこのファイルだけは、一度ロックを外した後なら読める形にする
    private func saveSeen() {
        guard let data = try? JSONEncoder().encode(seen) else { return }
        try? FileManager.default.createDirectory(at: Self.seenURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.seenURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var url = Self.seenURL, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    // MARK: 締切の通知

    /// 締切の通知を予定する。`courses` を渡すと、そのコースの分だけを入れ替える
    private func planDeadlines(_ tasks: [CourseItem], courses: Set<String>?) async {
        let old = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix("deadline|") }
        let mine = old.filter { request in courses.map { $0.contains(request.content.userInfo["course"] as? String ?? "") } ?? true }
        guard !Task.isCancelled else { return }
        var plans: [(date: Date, request: UNNotificationRequest)] = []
        if settings.isOn {
            for item in tasks where !item.isDone && !item.isOverdue() && !seen.done.contains(seen.mark(item)) {
                guard let end = item.end else { continue }
                for lead in settings.leads {
                    let date = end.addingTimeInterval(-Double(lead))
                    guard date > .now, date > item.start ?? .distantPast else { continue }
                    let content = content("\(end.deadlineDate)が締切です", item.title, item.courseName.shortCourseName, ["kind": "item", "course": item.courseID, "item": item.contentsID ?? ""])
                    content.interruptionLevel = .active
                    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
                    plans.append((date, UNNotificationRequest(identifier: "deadline|\(seen.mark(item))|\(lead)", content: content,
                                                              trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))))
                }
            }
        }
        // iOS が受け付ける予定は64件まで。近いものから予定し、残りは次の更新で足す
        let keep = Array(plans.sorted { $0.date < $1.date }.prefix(max(0, 60 - (old.count - mine.count))))
        let ids = Set(keep.map(\.request.identifier))
        center.removePendingNotificationRequests(withIdentifiers: mine.map(\.identifier).filter { !ids.contains($0) })
        for plan in keep { try? await center.add(plan.request) }
        // 提出し終えた課題の、届いた通知を片付ける
        let done = await center.deliveredNotifications().map(\.request.identifier).filter { id in
            id.hasPrefix("deadline|") && seen.done.contains(String(id.split(separator: "|")[1]))
        }
        center.removeDeliveredNotifications(withIdentifiers: done)
    }

    private func content(_ body: String, _ title: String, _ subtitle: String, _ info: [String: String]) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        (content.title, content.subtitle, content.body, content.sound, content.userInfo) = (title, subtitle, body, .default, info)
        content.threadIdentifier = info["kind"] ?? ""
        return content
    }

    // MARK: 裏での確認

    /// 次の確認を予定する。実際にいつ動くかは iOS が決める
    func schedule() {
        guard settings.watches else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID) }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        request.earliestBeginDate = .now.addingTimeInterval(3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// 新しいものを調べて知らせる。使える時間は30秒ほどなので、しばらく見ていないコースから順に読む
    func check(_ model: AppModel) async {
        schedule()
        School.shared.restore()
        // 回答や教材を開いたままのときは、その画面の邪魔をしない
        guard settings.watches, !model.isDemo, !model.client.isInteractive, UserDefaults.standard.bool(forKey: "hasSignedIn"), School.shared.webClass != nil else { return }
        // 合図と iOS の予定が重なっても、読むのは一度だけ
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        // 応答がなくても、iOS に止められる前に必ず終える
        var isDone = false
        let work = Task { await look(model); isDone = true }
        let limit = Date.now.addingTimeInterval(26)
        while !isDone, Date.now < limit, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
        work.cancel()
    }

    private func look(_ model: AppModel) async {
        let limit = Date.now.addingTimeInterval(22), client = model.client
        do {
            let home = try await client.home()
            seen.toldLogin = false
            seen.checkedAt = .now
            checkedAt = .now
            saveSeen()
            if settings.messages, let list = try? await client.messages(.inbox, course: nil) {
                if let unread = list.unread { model.unreadMessages = unread }
                await tell(messages: list.messages)
            }
            await tell(notices: home.notices)
            saveSeen()
            guard settings.newItems || settings.grades else { return }
            let last = { (id: String) in max(self.seen.courses[id] ?? .distantPast, self.seen.tried?[id] ?? .distantPast) }
            // ロック中は保存した内容を読めないので、ほかの学期のコースはその場で調べる
            var known = Set(home.allCourses.map(\.id))
            let others = ((try? await client.yearCourses()) ?? []).filter { known.insert($0.id).inserted }
            for course in (home.allCourses + others).sorted(by: { last($0.id) < last($1.id) }) {
                guard Date.now < limit, !Task.isCancelled else { break }
                seen.tried = (seen.tried ?? [:]).merging([course.id: .now]) { $1 }
                saveSeen()
                guard let page = try? await client.course(course) else { continue }
                await tell(items: page.items, in: course)
                saveSeen()
            }
        } catch ClientError.needsLogin {
            guard !seen.toldLogin else { return }
            seen.toldLogin = true
            saveSeen()
            await send("login", content("ログインすると、新しい課題やお知らせの確認を再開します。締切の通知は続きます。", "WebClass にログインしてください", "", ["kind": "login"]))
        } catch {}
    }

    private func send(_ id: String, _ content: UNNotificationContent) async {
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    private func tell(messages: [Message]) async {
        let new = messages.filter { $0.unread && !seen.messages.contains(seen.mark($0.id)) }
        if seen.hasMessages {
            for message in new.prefix(3) {
                await send("message|\(seen.mark(message.id))", content(message.shortSubject, message.person, message.course.shortCourseName, ["kind": "messages"]))
            }
            if new.count > 3 { await send("message|more", content("ほかに\(new.count - 3)件の新しいメッセージがあります。", "メッセージ", "", ["kind": "messages"])) }
        }
        seen.messages.formUnion(messages.map { seen.mark($0.id) })
        seen.hasMessages = true
    }

    private func tell(notices: [Notice]) async {
        if seen.hasNotices, settings.notices {
            for notice in notices.filter({ !seen.notices.contains(seen.mark($0.id)) }).prefix(3) {
                await send("notice|\(seen.mark(notice.id))", content(notice.title, notice.important ? "重要なお知らせ" : "お知らせ", notice.source.shortCourseName, ["kind": "notice", "notice": notice.id]))
            }
        }
        seen.notices.formUnion(notices.map { seen.mark($0.id) })
        seen.hasNotices = true
    }

    private func tell(items: [CourseItem], in course: Course) async {
        if seen.courses[course.id] != nil {
            let new = items.filter { !$0.isOverdue() && !seen.items.contains(seen.mark($0)) }
            if settings.newItems, let first = new.first {
                let what = first.isTask ? "新しい課題" : "新しい資料や教材"
                let end = first.end.map { "\n\($0.deadlineDate)まで" } ?? ""
                let text = new.count > 1 ? "「\(first.title)」など\(new.count)件" : first.title + (first.isTask ? end : "")
                await send("new|\(seen.mark(first))", content(text, what, course.shortName, ["kind": "item", "course": course.id, "item": new.count > 1 ? "" : first.contentsID ?? ""]))
            }
            if settings.grades {
                for item in items where seen.items.contains(seen.mark(item)) {
                    guard let mark = gradeMark(item), !seen.grades.contains(mark) else { continue }
                    await send("grade|\(mark)", content(item.title, "点が付きました", course.shortName, ["kind": "item", "course": course.id, "item": ""]))
                }
            }
        }
        // 提出したかどうかは回答ページまで読まないと分からないものがあるので、前に確かめた結果を残す
        let done = seen.done
        note(items, course: course.id) { $0.isDone || done.contains(self.seen.mark($0)) && !$0.needsResubmission }
        await planDeadlines(items.filter(\.isTask), courses: [course.id])
    }

    // MARK: 届いた通知

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    /// 完了の合図は画面を扱うのと同じスレッドから送る必要があるので、async 版は使わない
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let value = { (key: String) in info[key] as? String ?? "" }
        let (kind, course, item, notice) = (value("kind"), value("course"), value("item"), value("notice"))
        DispatchQueue.main.async {
            switch kind {
            case "item": AppRouter.shared.arrived = .item(course: course, contents: item)
            case "notice": AppRouter.shared.arrived = .notice(notice)
            case "messages": AppRouter.shared.arrived = .messages
            case "login": AppRouter.shared.arrived = .login
            default: break
            }
            completionHandler()
        }
    }
}
