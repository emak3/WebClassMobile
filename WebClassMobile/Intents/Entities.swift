import AppIntents
import CoreSpotlight
import CoreTransferable
import SwiftUI

/// アプリを開かずに答えるときの準備。画面がまだ作られていないこともある
enum IntentStore {
    static func model() throws -> AppModel {
        let model = AppModel.shared
        model.restore()
        guard model.home != nil else { throw IntentFailure.needsWebClass }
        return model
    }

    static func gakumu() throws -> GakumuModel {
        let gakumu = GakumuModel.shared
        gakumu.restore()
        guard gakumu.isDemo || gakumu.savesLogin || gakumu.auth == .signedIn || gakumu.hasContent else { throw IntentFailure.needsGakumu }
        return gakumu
    }

    /// Siri は長く待ってくれないので、時間を区切る
    static func limited<T: Sendable>(_ seconds: Double, _ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask { try await Task.sleep(for: .seconds(seconds)); throw IntentFailure.slow }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    static func explain(_ error: Error) -> Error {
        switch error {
        case is IntentFailure: error
        case GakumuError.needsLogin: IntentFailure.needsGakumu
        default: IntentFailure.other((error as? LocalizedError)?.errorDescription ?? "読み込めませんでした。")
        }
    }
}

enum IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    case needsWebClass, needsGakumu, slow, missing(String), other(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .needsWebClass: "先にアプリを開いて、WebClass にログインしてください。"
        case .needsGakumu: "先にアプリの「学務」を開いて、学務システムにログインしてください。"
        case .slow: "時間内に応答がありませんでした。もう一度お試しください。"
        case .missing(let name): "「\(name)」は見つかりませんでした。"
        case .other(let message): "\(message)"
        }
    }
}

extension String {
    /// 全角と半角、空白、「(4年選)」のような補足の違いを除いて比べるための形
    var comparable: String {
        (applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? self).shortCourseName
            .replacing(/[(（][^()（）]*[)）]/, with: "").replacing(/\s+/, with: "").lowercased()
    }
}

// MARK: 課題

struct TaskEntity: IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "課題")
    static let defaultQuery = TaskQuery()

    let id: String
    @Property(title: "課題名") var title: String
    @Property(title: "科目") var course: String
    @Property(title: "種類") var category: String
    @Property(title: "締切") var due: Date?
    @Property(title: "提出済み") var isDone: Bool

    init(_ item: CourseItem) {
        id = item.id
        title = item.title
        course = item.courseName.shortCourseName
        category = item.category
        due = item.end
        isDone = item.isDone
    }

    var state: String { isDone ? "提出済み" : (due ?? .distantFuture) < .now ? "期限切れ" : "未提出" }
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\([course, due.map { "\($0.deadlineDate)まで" } ?? ""].filter { !$0.isEmpty }.joined(separator: "・"))",
                              image: .init(systemName: "checklist"))
    }
    var attributeSet: CSSearchableItemAttributeSet {
        let set = defaultAttributeSet
        set.contentDescription = [course, category, due.map { "締切 \($0.deadlineDate)" } ?? "", state].filter { !$0.isEmpty }.joined(separator: "・")
        set.dueDate = due
        return set
    }
}

extension TaskEntity: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (task: TaskEntity) in
            ["課題: \(task.title)", "科目: \(task.course)", "種類: \(task.category)", "締切: \(task.due?.deadlineDate ?? "なし")", "状態: \(task.state)"].joined(separator: "\n")
        }
    }
}

struct TaskQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [TaskEntity] {
        let wanted = Set(identifiers)
        return try IntentStore.model().tasks.filter { wanted.contains($0.id) }.map(TaskEntity.init)
    }
    @MainActor func entities(matching string: String) async throws -> [TaskEntity] {
        try IntentStore.model().tasks.filter { $0.title.localizedStandardContains(string) || $0.courseName.localizedStandardContains(string) }
            .sorted { !$0.isDone && $1.isDone }.map(TaskEntity.init)
    }
    @MainActor func suggestedEntities() async throws -> [TaskEntity] { try IntentStore.model().openTasks.map(TaskEntity.init) }
}

// MARK: 科目

struct CourseEntity: IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "科目")
    static let defaultQuery = CourseQuery()

    let id: String
    @Property(title: "科目名") var name: String
    @Property(title: "時間割") var schedule: String

    init(_ course: Course) {
        id = course.id
        name = course.shortName.replacing(/\s*[(（][^()（）]*[)）]\s*$/, with: "")
        schedule = course.schedule
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(schedule)", image: .init(systemName: "book.closed"))
    }
    var attributeSet: CSSearchableItemAttributeSet {
        let set = defaultAttributeSet
        set.contentDescription = schedule
        return set
    }
}

struct CourseQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [CourseEntity] {
        let wanted = Set(identifiers)
        return try IntentStore.model().home?.allCourses.filter { wanted.contains($0.id) }.map(CourseEntity.init) ?? []
    }
    @MainActor func entities(matching string: String) async throws -> [CourseEntity] {
        try IntentStore.model().home?.allCourses.filter { $0.name.comparable.contains(string.comparable) }.map(CourseEntity.init) ?? []
    }
    @MainActor func suggestedEntities() async throws -> [CourseEntity] { try IntentStore.model().home?.allCourses.map(CourseEntity.init) ?? [] }
}

// MARK: シラバス

struct SyllabusEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "シラバス")
    static let defaultQuery = SyllabusEntityQuery()

    /// 検索結果の1行をそのまま入れ、後からでも同じシラバスを開けるようにする
    let id: String
    @Property(title: "科目名") var name: String
    @Property(title: "教員") var teacher: String
    @Property(title: "学科") var department: String
    @Property(title: "履修期と曜時") var schedule: String

    init(_ row: SyllabusRow) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        id = (try? encoder.encode(row)).map { String(decoding: $0, as: UTF8.self) } ?? row.id
        name = row.name
        teacher = row.teacher
        department = row.department
        schedule = [row.term, row.shortSchedule].filter { !$0.isEmpty }.joined(separator: " ")
    }

    init?(id: String) {
        guard let row = Self.row(id) else { return nil }
        self.init(row)
    }

    static func row(_ id: String) -> SyllabusRow? { try? JSONDecoder().decode(SyllabusRow.self, from: Data(id.utf8)) }
    var route: GakumuRoute? { Self.row(id).map { .syllabusDetail(LessonKey(code: $0.code, year: $0.year), $0.name) } }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\([teacher, schedule].filter { !$0.isEmpty }.joined(separator: "・"))", image: .init(systemName: "book"))
    }
}

extension SyllabusEntity: Transferable {
    /// 画面に出しているシラバスについて Siri に聞かれたとき、本文を渡す
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { entity in Data(try await entity.fullText().utf8) }
    }

    @MainActor private func fullText() async throws -> String {
        guard let row = Self.row(id) else { throw IntentFailure.missing(name) }
        return try await IntentStore.gakumu().syllabus(LessonKey(code: row.code, year: row.year)).plainText
    }
}

extension Syllabus {
    var plainText: String {
        let basics = fields.map { "\($0.title): \($0.text)" }
        let lessons = plan.map { "\($0.title) \($0.content)" }
        return (basics + (lessons.isEmpty ? [] : ["授業計画"] + lessons)).joined(separator: "\n")
    }
}

struct SyllabusEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SyllabusEntity] { await MainActor.run { identifiers.compactMap(SyllabusEntity.init(id:)) } }
    @MainActor func entities(matching string: String) async throws -> [SyllabusEntity] { try await SyllabusFinder.find(string).map(SyllabusEntity.init) }
    @MainActor func suggestedEntities() async throws -> [SyllabusEntity] {
        try IntentStore.gakumu().cache.attendance?.courses.map { SyllabusEntity(SyllabusRow($0)) } ?? []
    }
}

extension SyllabusRow {
    init(_ course: AttendanceCourse) {
        self.init(code: course.code, year: course.year, name: course.name, teacher: course.teacher, department: "", term: course.term, schedule: course.schedule)
    }
}

enum SyllabusFinder {
    /// 履修中の科目と名前が同じものを先頭にする
    static func find(_ text: String) async throws -> [SyllabusRow] {
        let gakumu = try IntentStore.gakumu()
        let wanted = text.comparable
        let taken = gakumu.cache.attendance?.courses ?? []
        let rows: [SyllabusRow]
        do {
            rows = try await IntentStore.limited(20) { try await gakumu.syllabusList(SyllabusQuery(name: text), page: 1).rows }
        } catch {
            // つながらないときも、履修中の科目なら開ける
            let known = taken.filter { $0.name.comparable == wanted }
            guard !known.isEmpty else { throw IntentStore.explain(error) }
            return known.map(SyllabusRow.init)
        }
        func rank(_ row: SyllabusRow) -> Int {
            (taken.contains { $0.code == row.code && $0.year == row.year } ? 0 : 2) + (row.name.comparable == wanted ? 0 : 1)
        }
        return rows.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// 履修中の科目のシラバス。学務システムの出席の一覧から番号を引く
    static func known(_ name: String) -> SyllabusRow? {
        let matches = GakumuModel.shared.cache.attendance?.courses.filter { $0.name.comparable == name.comparable } ?? []
        return matches.count == 1 ? SyllabusRow(matches[0]) : nil
    }
}

// MARK: Spotlight

/// 課題と科目を、この端末の検索に登録する。登録した内容はロック中は読めない
enum SpotlightIndex {
    private static let index = CSSearchableIndex(name: "WebClass", protectionClass: .complete)
    private static var last: [String: String] = [:]
    private static var running: Task<Void, Never>?

    static func update(tasks: [CourseItem], courses: [Course]) {
        let next = Dictionary((tasks.map { ($0.id, "\($0.title)|\($0.status.rawValue)|\($0.end?.timeIntervalSince1970 ?? 0)") } + courses.map { ($0.id, $0.name) }), uniquingKeysWith: { $1 })
        guard next != last else { return }
        last = next
        let entities = tasks.map(TaskEntity.init), courseEntities = courses.map(CourseEntity.init)
        replace {
            try await index.indexAppEntities(entities)
            try await index.indexAppEntities(courseEntities)
        }
        WebClassShortcuts.updateAppShortcutParameters()
    }

    static func clear() {
        last = [:]
        replace {}
    }

    private static func replace(_ add: @escaping () async throws -> Void) {
        let previous = running
        running = Task {
            await previous?.value
            try? await index.deleteAppEntities(ofType: TaskEntity.self)
            try? await index.deleteAppEntities(ofType: CourseEntity.self)
            try? await add()
        }
    }
}
