import AppIntents
import SwiftUI

// MARK: 答えるもの(アプリを開かない)

enum TaskSpan: String, AppEnum {
    case all, today, tomorrow, week
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "期間")
    static let caseDisplayRepresentations: [TaskSpan: DisplayRepresentation] = [.all: "すべて", .today: "今日", .tomorrow: "明日", .week: "1週間以内"]

    func contains(_ date: Date) -> Bool {
        switch self {
        case .all: true
        case .today: Calendar.current.isDateInToday(date)
        case .tomorrow: Calendar.current.isDateInTomorrow(date)
        case .week: date < Calendar.current.date(byAdding: .day, value: 8, to: Calendar.current.startOfDay(for: .now))!
        }
    }
    var phrase: String { switch self { case .all: "受付中"; case .today: "今日が締切"; case .tomorrow: "明日が締切"; case .week: "1週間以内が締切" } }
}

struct CheckTasksIntent: AppIntent {
    static let title: LocalizedStringResource = "課題を確認"
    static let description = IntentDescription("まだ提出していない課題と締切を確認します。")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "期間", default: .all) var span: TaskSpan
    static var parameterSummary: some ParameterSummary { Summary("締切が\(\.$span)の課題を確認") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[TaskEntity]> & ProvidesDialog & ShowsSnippetView {
        let model = try IntentStore.model()
        let tasks = model.openTasks.filter { span.contains($0.end!.deadlineDay) }.map(TaskEntity.init)
        var text = tasks.isEmpty ? "\(span.phrase)の課題で、未提出のものはありません。" : "\(span.phrase)の未提出の課題は\(tasks.count)件です。"
        if let first = tasks.first, let due = first.due {
            text += tasks.count == 1 ? "\(first.course)の「\(first.title)」で、締切は\(due.deadlineDate)です。" : "いちばん近いのは\(first.course)の「\(first.title)」で、締切は\(due.deadlineDate)です。"
        }
        // 古い情報を、今の状態のように伝えない
        if let date = model.snapshot?.lastFullSync {
            if date.timeIntervalSinceNow < -12 * 3600 { text += "\(date.jpDateTime)に確認した内容です。" }
        } else if !model.isDemo { text += "まだ全コースを確認できていません。" }
        return .result(value: tasks, dialog: "\(text)", view: TaskSnippet(tasks: tasks))
    }
}

enum LessonDay: String, AppEnum {
    case today, tomorrow
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "日")
    static let caseDisplayRepresentations: [LessonDay: DisplayRepresentation] = [.today: "今日", .tomorrow: "明日"]
    var title: String { self == .today ? "今日" : "明日" }
    var date: Date { self == .today ? .now : Calendar.current.date(byAdding: .day, value: 1, to: .now)! }
}

struct CheckLessonsIntent: AppIntent {
    static let title: LocalizedStringResource = "授業を確認"
    static let description = IntentDescription("今日か明日の授業を確認します。学務システムにログインしていれば、休講や補講も反映します。")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "日", default: .today) var day: LessonDay
    static var parameterSummary: some ParameterSummary { Summary("\(\.$day)の授業を確認") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let date = day.date
        let weekday = (Calendar(identifier: .gregorian).component(.weekday, from: date) + 5) % 7
        var lines: [LessonLine] = [], note = ""
        do {
            let gakumu = try IntentStore.gakumu()
            let plan = try await IntentStore.limited(15) { try await gakumu.week(of: date) }
            lines = WeekPlanView.Block.merge(plan.lessons.filter { $0.day == weekday }).map {
                LessonLine(period: $0.label, name: $0.lesson.name, details: [$0.lesson.room, $0.lesson.teacher], flags: $0.lesson.flags)
            }
        } catch {
            // 学務システムを使えないときは、WebClass の時間割で答える
            lines = try IntentStore.model().currentSlots.filter { $0.day == weekday }.sorted { $0.periodOrder < $1.periodOrder }
                .map { LessonLine(period: $0.period, name: $0.course.shortName, details: [], flags: []) }
            note = "休講や補講は確認できていません。"
        }
        // 休講は、授業があるように聞こえないよう分けて伝える
        let cancelled = lines.filter { $0.flags.contains { $0.contains("休講") } }, held = lines.filter { !cancelled.contains($0) }
        let spoken = held.map { line in "\(line.period)が\(line.name)\(line.flags.isEmpty ? "" : "(\(line.flags.joined(separator: "、")))")" }.joined(separator: "、")
        let source = note.isEmpty ? "" : "WebClass の時間割では、"
        var text = source + (held.isEmpty ? "\(day.title)の授業はありません。" : "\(day.title)の授業は、\(spoken)です。")
        text += cancelled.map { "\($0.period)の\($0.name)は休講です。" }.joined() + note
        return .result(dialog: "\(text)", view: LessonSnippet(lines: lines))
    }
}

struct CheckAttendanceIntent: AppIntent {
    static let title: LocalizedStringResource = "出席状況を確認"
    static let description = IntentDescription("学務システムの出席状況を確認します。")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "科目") var course: CourseEntity?
    static var parameterSummary: some ParameterSummary { Summary("\(\.$course)の出席状況を確認") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let gakumu = try IntentStore.gakumu()
        do { try await IntentStore.limited(15) { try await gakumu.refreshAttendance() } }
        catch { if gakumu.cache.attendance == nil { throw IntentStore.explain(error) } }
        let all = gakumu.cache.attendance?.courses ?? []
        var text: String
        let shown: [AttendanceCourse]
        if let course {
            shown = all.filter { $0.name.comparable == course.name.comparable }
            guard !shown.isEmpty else { throw IntentFailure.missing(course.name) }
            text = shown.map { "\($0.name)は、\($0.held)時限のうち\($0.attended)時限に出席しています。" }.joined()
        } else {
            shown = all.filter { $0.missed > 0 }.sorted { $0.missed > $1.missed }
            text = shown.isEmpty ? "欠席した授業はありません。" : "欠席があるのは\(shown.count)科目です。いちばん多いのは\(shown[0].name)の\(shown[0].missed)時限です。"
        }
        if let date = gakumu.cache.attendanceAt, date.timeIntervalSinceNow < -3600 { text += "\(date.jpDateTime)に確認した内容です。" }
        return .result(dialog: "\(text)", view: AttendanceSnippet(courses: shown))
    }
}

/// ショートカットのオートメーションから動かし、新しいものがあれば通知する。続けて動くことがあるので、成功しても何も表示しない
struct CheckNewItemsIntent: AppIntent {
    static let title: LocalizedStringResource = "新着を確認"
    static let description = IntentDescription("WebClass の新しい課題、お知らせ、メッセージ、採点を確認し、あれば通知します。アプリは開きません。")
    /// ロック中も動かす。内容は返さず、通知の見え方は iPhone の設定に従う
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor func perform() async throws -> some IntentResult {
        let notifier = Notifier.shared
        await notifier.checkPermission()
        guard notifier.settings.watches, !notifier.isDenied else { throw IntentFailure.other("先に WebClass の設定で、通知をオンにしてください。") }
        guard School.shared.webClass != nil, UserDefaults.standard.bool(forKey: "hasSignedIn") else { throw IntentFailure.needsWebClass }
        // よく使うアプリを開くたびに呼ばれても、学校のサーバーに負担をかけない
        if (notifier.checkedAt ?? .distantPast).timeIntervalSinceNow < -600 { await notifier.check(.shared) }
        return .result()
    }
}

struct SearchSyllabusIntent: AppIntent {
    static let title: LocalizedStringResource = "シラバスを検索"
    static let description = IntentDescription("科目名でシラバスを検索します。")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "科目名", requestValueDialog: "どの科目のシラバスを探しますか?") var name: String
    static var parameterSummary: some ParameterSummary { Summary("「\(\.$name)」のシラバスを検索") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[SyllabusEntity]> & ProvidesDialog & ShowsSnippetView {
        let found = try await SyllabusFinder.find(name).map(SyllabusEntity.init)
        let text: String
        if let first = found.first {
            let about = [first.teacher.isEmpty ? "" : "担当は\(first.teacher)先生", first.schedule].filter { !$0.isEmpty }.joined(separator: "、")
            text = found.count == 1 ? "\(first.name)が見つかりました。\(about)です。" : "\(found.count)件見つかりました。先頭は\(first.name)で、\(about)です。"
        } else { text = "「\(name)」のシラバスは見つかりませんでした。" }
        return .result(value: found, dialog: "\(text)", view: SyllabusSnippet(items: Array(found.prefix(4))))
    }
}

// MARK: アプリで開くもの

struct OpenSyllabusIntent: OpenIntent {
    static let title: LocalizedStringResource = "シラバスを開く"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "シラバス") var target: SyllabusEntity

    init() {}
    init(_ target: SyllabusEntity) { self.target = target }

    @MainActor func perform() async throws -> some IntentResult {
        guard let route = target.route else { throw IntentFailure.missing(target.name) }
        AppRouter.shared.showGakumu(route)
        return .result()
    }
}

/// 「電気数学2のシラバスを開いて」のように、履修中の科目から直接開く
struct OpenCourseSyllabusIntent: AppIntent {
    static let title: LocalizedStringResource = "科目のシラバスを開く"
    static let description = IntentDescription("時間割にある科目のシラバスを、アプリで開きます。")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "科目", requestValueDialog: "どの科目のシラバスを開きますか?") var course: CourseEntity
    static var parameterSummary: some ParameterSummary { Summary("\(\.$course)のシラバスを開く") }

    @MainActor func perform() async throws -> some IntentResult {
        GakumuModel.shared.restore()
        if let row = SyllabusFinder.known(course.name) {
            AppRouter.shared.showGakumu(.syllabusDetail(LessonKey(code: row.code, year: row.year), row.name))
        } else {
            AppRouter.shared.showGakumu(.syllabusResults(SyllabusQuery(name: course.name)))
        }
        return .result()
    }
}

struct OpenTaskIntent: OpenIntent {
    static let title: LocalizedStringResource = "課題を開く"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "課題") var target: TaskEntity

    init() {}
    init(_ target: TaskEntity) { self.target = target }

    /// 開くのは、その課題があるコースの画面まで。課題のページは、利用者が押したときにだけ開く
    @MainActor func perform() async throws -> some IntentResult {
        let model = try IntentStore.model()
        guard let item = model.tasks.first(where: { $0.id == target.id }) else { throw IntentFailure.missing(target.title) }
        AppRouter.shared.show(model.course(of: item))
        return .result()
    }
}

struct OpenCourseIntent: OpenIntent {
    static let title: LocalizedStringResource = "科目を開く"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "科目") var target: CourseEntity

    @MainActor func perform() async throws -> some IntentResult {
        guard let course = try IntentStore.model().home?.allCourses.first(where: { $0.id == target.id }) else { throw IntentFailure.missing(target.name) }
        AppRouter.shared.show(course)
        return .result()
    }
}

/// 「WebClass で〜を検索して」
@available(iOS 27.0, *)
@AppIntent(schema: .system.searchInApp)
struct SearchInAppIntent {
    @Parameter var criteria: StringSearchCriteria

    @MainActor func perform() async throws -> some IntentResult {
        AppRouter.shared.search(criteria.term)
        return .result()
    }
}

// MARK: Siri に話しかける言葉

struct WebClassShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .blue

    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CheckTasksIntent(), phrases: [
            "\(.applicationName)で課題を確認", "\(.applicationName)の課題を教えて", "\(.applicationName)の課題は?",
            "\(.applicationName)で締切が\(\.$span)の課題を確認", "\(.applicationName)で\(\.$span)の課題を教えて",
        ], shortTitle: "課題を確認", systemImageName: "checklist")
        AppShortcut(intent: SearchSyllabusIntent(), phrases: [
            "\(.applicationName)でシラバスを検索", "\(.applicationName)でシラバスを探して", "\(.applicationName)のシラバス検索",
        ], shortTitle: "シラバスを検索", systemImageName: "book")
        AppShortcut(intent: OpenCourseSyllabusIntent(), phrases: [
            "\(.applicationName)で\(\.$course)のシラバスを開いて", "\(.applicationName)で\(\.$course)のシラバスを見せて", "\(.applicationName)で科目のシラバスを開く",
        ], shortTitle: "シラバスを開く", systemImageName: "text.book.closed")
        AppShortcut(intent: CheckLessonsIntent(), phrases: [
            "\(.applicationName)で\(\.$day)の授業を確認", "\(.applicationName)で\(\.$day)の授業を教えて", "\(.applicationName)で授業を確認", "\(.applicationName)で休講を確認",
        ], shortTitle: "授業を確認", systemImageName: "calendar")
        AppShortcut(intent: CheckAttendanceIntent(), phrases: [
            "\(.applicationName)で出席状況を確認", "\(.applicationName)で\(\.$course)の出席状況を確認", "\(.applicationName)で欠席を確認",
        ], shortTitle: "出席状況を確認", systemImageName: "person.crop.circle.badge.checkmark")
    }
}
