import SwiftUI

struct Course: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    /// 例: 2026-後期-火1・2
    let detail: String

    var color: Color { Palette.color(for: id) }
    var shortName: String { name.shortCourseName }
    /// 「2026-後期-火1・2」を「後期 火曜1・2限」のように読める形にする
    var schedule: String {
        detail.split(separator: "-").compactMap { part -> String? in
            if part.wholeMatch(of: /\d{4}|他/) != nil { return nil }
            if let match = part.wholeMatch(of: /([月火水木金土日])(\d[\d・]*)/) { return "\(match.1)曜\(match.2)限" }
            return String(part)
        }.joined(separator: " ")
    }
}

struct Slot: Codable, Hashable, Identifiable {
    /// 0 = 月曜日 … 6 = 日曜日
    let day: Int
    let period: String
    let course: Course

    var id: String { "\(day)|\(period)|\(course.id)" }
    var periodOrder: Int { Int(period.prefix { $0.isNumber }) ?? 99 }
    var shortPeriod: String { period.replacingOccurrences(of: "限", with: "") }
}

struct Notice: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let source: String
    let date: String
    let important: Bool
}

struct TermOption: Codable, Hashable, Identifiable {
    let value: String
    let label: String
    let selected: Bool
    var id: String { value }
}

struct HomePage: Codable, Equatable {
    var slots: [Slot]
    var others: [Course]
    var notices: [Notice]
    var years: [TermOption]
    var semesters: [TermOption]

    var allCourses: [Course] {
        var seen = Set<String>()
        return (slots.map(\.course) + others).filter { seen.insert($0.id).inserted }
    }
}

/// レポートの回答ページを読んだ結果
struct ReportCheck: Codable {
    enum State: String, Codable { case submitted, empty, unclear }
    let state: State
    let fileName: String?
    /// 自習やテストに答え、結果が残ったもの。後で開き直しても結果は消えない
    static let answered = "回答済み"
    var isAnswered: Bool { state == .submitted && fileName == Self.answered }
    var files: [ReportFile]?
    /// 確認したときの利用回数。変わっていれば読み直す
    var execCount: Int?
    var checkedAt: Date?
}

enum SubmissionStatus: String, Codable {
    case submitted = "confirmed", pending, unknown
    /// 開いた記録はあるが、提出したかどうかを WebClass の一覧からは判定できない
    case opened
    /// 開いただけで、ファイルを提出していないことを回答ページで確かめたもの
    case empty

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        // 以前の版が保存した「submitted」には、開いただけのものが混じっている
        self = value == "submitted" ? .opened : SubmissionStatus(rawValue: value) ?? .unknown
    }
}

struct CourseItem: Codable, Hashable, Identifiable {
    let courseID: String
    let courseName: String
    let folder: String
    let title: String
    let category: String
    let href: String
    let isNew: Bool
    let start: Date?
    let end: Date?
    let needsResubmission: Bool
    var status: SubmissionStatus
    var execCount: Int?
    /// 回答ページで確かめた提出ファイルの名前。問題に答えたものは「回答済み」
    var reportFile: String?

    var contentsID: String? {
        URLComponents(string: href)?.queryItems?.first { $0.name == "set_contents_id" }?.value
    }
    var isReport: Bool { category.contains("レポート") }
    /// アプリの問題の画面で開くもの
    var opensQuiz: Bool {
        canOpen && !isMaterial && !isReport && !isUpcoming() && !["掲示板", "会議", "チャット", "Wiki"].contains { category.contains($0) }
    }
    /// アプリの提出画面で開くもの
    var opensSubmission: Bool { isReport && canOpen && contentsID != nil && !isUpcoming() && !isOverdue() }

    var id: String { "\(courseID)|\(folder)|\(title)|\(href)" }
    var isMaterial: Bool { category.contains("資料") }
    /// 資料と掲示板を除き、締切があるか未提出とわかっている教材を「課題」とみなす
    var isTask: Bool { !isMaterial && !category.contains("掲示板") && (end != nil || status == .pending) }
    /// WebClass 側にリンクがない教材(公開期間外など)は開けない
    var canOpen: Bool { !href.isEmpty }
    /// 提出したかどうかを本人に確かめてもらう必要があるもの
    var needsCheck: Bool { status == .opened && !needsResubmission && !isMaterial }
    var isDone: Bool { status == .submitted && !needsResubmission }

    func isOverdue(now: Date = .now) -> Bool { (end ?? .distantFuture) < now }
    func isUpcoming(now: Date = .now) -> Bool { (start ?? .distantPast) > now }

    var symbol: String {
        if category.contains("資料") { return "doc.text" }
        if category.contains("レポート") { return "square.and.pencil" }
        if category.contains("アンケート") { return "list.bullet.clipboard" }
        if category.contains("テスト") || category.contains("自習") || category.contains("一問一答") || category.contains("試験") { return "checklist" }
        if category.contains("掲示板") || category.contains("会議") { return "bubble.left.and.bubble.right" }
        return "book.closed"
    }
}

struct CoursePage: Codable {
    var items: [CourseItem]
    var updatedAt: Date

    var folders: [(name: String, items: [CourseItem])] {
        var order: [String] = []
        var map: [String: [CourseItem]] = [:]
        for item in items {
            if map[item.folder] == nil { order.append(item.folder) }
            map[item.folder, default: []].append(item)
        }
        return order.map { ($0, map[$0]!) }
    }
}

struct Snapshot: Codable {
    var home: HomePage
    var pages: [String: CoursePage] = [:]
    var lastFullSync: Date?
    /// WebClass が最初に示す今の学期の時間割。別の学期を表示しても変えない
    var currentSlots: [Slot]?
    /// 教材の ID ごとの、レポートの提出確認の結果
    var reports: [String: ReportCheck]?

    /// 提出確認の結果を教材に反映する。確認後にまた開いたものは反映しない
    mutating func applyReports() {
        for (course, page) in pages {
            for (index, item) in page.items.enumerated() {
                guard item.status != .submitted || item.reportFile != nil,
                      let id = item.contentsID, let check = reports?[id],
                      check.isAnswered || check.execCount == item.execCount,
                      item.status != .pending || check.state == .submitted else { continue }
                var next = item
                next.reportFile = check.state == .submitted ? check.fileName ?? "ファイル" : nil
                next.status = switch check.state { case .submitted: .submitted; case .empty: .empty; case .unclear: .opened }
                pages[course]?.items[index] = next
            }
        }
    }
}

/// アプリ内ブラウザで開く先
struct WebTarget: Identifiable {
    let id = UUID()
    /// ツールバーに収まる短い題名。正式な題名はページ内に表示される
    let title: String
    var subtitle = ""
    let url: URL
    var courseID: String?
    /// コースページを開いた後に選ぶ教材のリンク
    var itemHref: String?
    /// コースに入った後に移る先
    var path: String?

    static func course(_ course: Course) -> WebTarget {
        WebTarget(title: "コース", subtitle: course.shortName, url: Site.course(course.id), courseID: course.id)
    }
    static func item(_ item: CourseItem) -> WebTarget {
        WebTarget(title: item.category.isEmpty ? "教材" : item.category, subtitle: item.courseName.shortCourseName, url: Site.course(item.courseID), courseID: item.courseID, itemHref: item.href)
    }
    /// コースの中の、アプリの画面がない機能
    static func tool(_ title: String, _ path: String, in course: Course) -> WebTarget {
        WebTarget(title: title, subtitle: course.shortName, url: Site.course(course.id), courseID: course.id, path: path)
    }
    static func notice(_ notice: Notice) -> WebTarget {
        WebTarget(title: "お知らせ", url: Site.url("information.php/post/\(notice.id)/"))
    }
}

enum Palette {
    /// 薄く敷いたときに互いに見分けられる色。灰色は無効に、濃い赤は警告に見えるので使わない
    private static let colors: [Color] = [.blue, .green, .purple, .yellow, .cyan, .pink, .brown, .indigo, .mint, Color(hue: 0.07, saturation: 0.95, brightness: 1),
                                          Color(hue: 0.23, saturation: 0.9, brightness: 0.75), Color(hue: 0.93, saturation: 0.6, brightness: 0.5),
                                          Color(hue: 0.57, saturation: 0.6, brightness: 0.55), Color(hue: 0.13, saturation: 0.8, brightness: 0.55)]
    private static var assigned: [String: Int] = [:]

    /// 週の表に出るコースから順に色を配り、表の中で同じ色が別の科目に使われないようにする
    static func assign(_ home: HomePage?) {
        assigned = [:]
        guard let home else { return }
        for course in home.slots.filter({ $0.day < 5 }).map(\.course) + home.allCourses where assigned[course.id] == nil {
            assigned[course.id] = assigned.count
        }
    }

    static func color(for id: String) -> Color {
        colors[(assigned[id] ?? id.utf8.reduce(0) { $0 + Int($1) }) % colors.count]
    }
}

enum DayName {
    static let short = ["月", "火", "水", "木", "金", "土", "日"]
    static var today: Int { (Calendar.current.component(.weekday, from: .now) + 5) % 7 }
}

extension String {
    /// 合同コースは「A(4年選)/A(5年選)」のように名前が連なるため、先頭だけを使う
    var shortCourseName: String {
        // 「(2026-通年-火5・6)」のような時期と、WebClass が後ろに付ける新着の件数は出さない
        replacing(/\s*新着メッセージ\s*\(\d+\)\s*$/, with: "").replacing(/\s*\(\d{4}-[^()]*\)\s*$/, with: "")
            .prefix { $0 != "/" }.trimmingCharacters(in: .whitespaces)
    }
}

nonisolated extension Date {
    /// 締切までの短い表現
    var deadlineLabel: String {
        let now = Date.now
        if self < now { return "期限切れ" }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: self)).day ?? 0
        switch days {
        case 0:
            let minutes = Int(timeIntervalSince(now) / 60)
            return minutes < 60 ? "あと\(max(minutes, 1))分" : "あと\(minutes / 60)時間"
        case 1: return "明日まで"
        default: return "あと\(days)日"
        }
    }
    /// 24時間以内の締切
    var isUrgent: Bool { (0..<86_400).contains(timeIntervalSinceNow) }
    var jpDay: String {
        formatted(Date.FormatStyle(locale: Locale(identifier: "ja_JP")).month().day().weekday(.abbreviated))
    }
    var jpTime: String { formatted(Date.FormatStyle(locale: Locale(identifier: "ja_JP")).hour().minute()) }
    var jpDateTime: String {
        formatted(Date.FormatStyle(locale: Locale(identifier: "ja_JP")).month().day().weekday(.abbreviated).hour().minute())
    }
}
