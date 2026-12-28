import Foundation

struct AttendanceSlot: Codable, Hashable {
    /// 「後期」「月3」「10」「9」
    let term, slot: String
    let held, attended: Int
}

struct AttendanceCourse: Codable, Hashable, Identifiable {
    /// 一覧から詳細を開くときに、そのまま送り返す値
    let key: String
    let code, term, name, teacher: String
    let slots: [AttendanceSlot]

    var id: String { key }
    var held: Int { slots.reduce(0) { $0 + $1.held } }
    var attended: Int { slots.reduce(0) { $0 + $1.attended } }
    var missed: Int { max(0, held - attended) }
    var year: String { key.split(whereSeparator: \.isWhitespace).dropFirst().first.map(String.init) ?? "" }
    /// 「月3・4限」
    var schedule: String {
        var days: [(String, [String])] = []
        for slot in slots.map(\.slot) where slot.count >= 2 {
            let day = String(slot.prefix(1)), period = String(slot.dropFirst())
            guard period.allSatisfy(\.isNumber) else { continue }
            if let index = days.firstIndex(where: { $0.0 == day }) {
                if !days[index].1.contains(period) { days[index].1.append(period) }
            } else { days.append((day, [period])) }
        }
        return days.map { "\($0.0)\($0.1.joined(separator: "・"))限" }.joined(separator: " ")
    }
}

struct AttendanceList: Codable, Hashable {
    /// 「2026年度 後期」
    let period: String
    let courses: [AttendanceCourse]
}

struct AttendanceRecord: Codable, Hashable {
    /// 「12/21」「月3」「○(出席)」
    let date, slot, mark: String

    enum Kind { case present, late, absent, cancelled, pending, other }
    var kind: Kind {
        if mark.contains("未登録") { return .pending }
        if mark.contains("休講") { return .cancelled }
        if mark.contains("遅刻") || mark.contains("早退") { return .late }
        if mark.contains("欠") || mark.hasPrefix("×") { return .absent }
        if mark.contains("出席") || mark.hasPrefix("○") { return .present }
        return .other
    }
    /// 「×(欠席:病気)」から記号とかっこを外したもの
    var label: String {
        guard let open = mark.firstIndex(where: { "(\u{FF08}".contains($0) }), let close = mark.lastIndex(where: { ")\u{FF09}".contains($0) }),
              open < close else { return mark }
        return String(mark[mark.index(after: open)..<close]).replacing("\u{FF1A}", with: "・").replacing(":", with: "・")
    }
}

struct Grade: Codable, Hashable {
    let group, code, name, year, credits, score, mark, teacher, taken, term: String
    var isFailed: Bool { mark == "不可" }
}

struct GradeReport: Codable, Hashable {
    struct Term: Codable, Hashable { let year, term, gpa: String }
    let taken, earned, gpa: String
    let terms: [Term]
    let remark: String
    let grades: [Grade]
}

struct LessonKey: Codable, Hashable { let code, year: String }

struct WeekLesson: Codable, Hashable {
    let day: Int
    let period: Int
    let name, teacher, room, term, code, year, path: String
    /// 休講、補講、授業変更
    let flags: [String]

    var withoutFlags: WeekLesson {
        WeekLesson(day: day, period: period, name: name, teacher: teacher, room: room, term: term, code: code, year: year, path: path, flags: [])
    }
}

extension String {
    /// WebClass と学務システムで書き方が違う科目名を比べるため、全角と半角、空白、かっこ書きの違いをなくしたもの
    var lessonKey: String {
        (applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? self).precomposedStringWithCompatibilityMapping
            .replacing(/\([^)]*\)/, with: "").filter { !$0.isWhitespace }.lowercased()
    }
}

struct WeekPlan: Codable, Hashable {
    struct Extra: Codable, Hashable { let name, teacher, term, span, note, path, code, year: String }
    /// 「2026年12月21日～2026年12月26日」と、各列の「月 12/21」
    let range: String
    let days: [String]
    let lessons: [WeekLesson]
    let extras: [Extra]
}

struct FieldText: Codable, Hashable { let title, text: String }

nonisolated struct SyllabusRow: Codable, Hashable, Identifiable {
    let code, year, name, teacher, department, term, schedule: String
    var id: String { code + year }
}

struct SyllabusResults: Codable, Hashable {
    let page, pages: Int
    let rows: [SyllabusRow]
}

struct Department: Codable, Hashable { let code, name: String }

struct SyllabusQuery: Codable, Hashable {
    var name = "", teacher = "", keyword = "", department = "", term = ""
    var year = AcademicYear.current
    var isEmpty: Bool { [name, teacher, keyword, department].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
}

struct Syllabus: Codable, Hashable {
    struct Lesson: Codable, Hashable { var title, content, prepare, prepareTime, review, reviewTime: String }
    let fields: [FieldText]
    let plan: [Lesson]
    func text(_ title: String) -> String { fields.first { $0.title == title }?.text ?? "" }
}

/// お知らせの文章。強調とリンクだけを残す
struct GakumuNotice: Codable, Hashable {
    struct Run: Codable, Hashable { let text: String; let strong: Bool; let url: String }
    let runs: [Run]
    var plain: String { runs.map(\.text).joined() }
    var title: String {
        let line = plain.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        return line.trimmingCharacters(in: CharacterSet(charactersIn: "【】"))
    }
    var attributed: AttributedString {
        runs.reduce(into: AttributedString()) { result, run in
            var part = AttributedString(run.text)
            if run.strong { part.inlinePresentationIntent = .stronglyEmphasized }
            if let url = URL(string: run.url), ["http", "https"].contains(url.scheme) { part.link = url }
            result += part
        }
    }
}

enum AcademicYear {
    /// 4月に始まる年度
    static var current: Int {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: .now)
        return (parts.year ?? 2026) - ((parts.month ?? 4) < 4 ? 1 : 0)
    }
}

/// 端末に残しておく内容
struct GakumuCache: Codable {
    var notice: GakumuNotice?
    var attendance: AttendanceList?
    var grades: GradeReport?
    var attendanceAt: Date?
    var gradesAt: Date?
    /// 時間割に教室と先生を出すための、最近の週の授業
    var lessons: [WeekLesson]?
    var lessonsAt: Date?
    /// シラバスの検索で選べる学科や部門
    var departments: [Department]?
}
