import Foundation

/// レポートの回答ページを読んだ結果
struct ReportCheck: Codable {
    enum State: String, Codable { case submitted, partial, empty, unclear }
    let state: State
    let fileName: String?
    /// 自習やテストに答え、結果が残ったもの。後で開き直しても結果は消えない
    static let answered = "回答済み"
    var isAnswered: Bool { state == .submitted && fileName == Self.answered }
    var files: [ReportFile]?
    /// 確認したときの利用回数。変わっていれば読み直す
    var execCount: Int?
    var checkedAt: Date?
    /// 確認したときの得点表の表示。先生が採点すると変わるので、読み直す合図にする
    var score: String?
    var grade: QuizGrade?
}

/// 自習やテストの結果を1問ずつ読んでまとめたもの
struct QuizGrade: Codable, Hashable {
    let got, max: Double
    /// 答える必要のある問題の数と、そのうち答えていない数、採点されていない数
    let total, missing, ungraded: Int
    /// 合格点のない教材では nil
    let passed: Bool?

    var isPerfect: Bool { max > 0 && got >= max }
    var points: String { "\(got.formatted()) / \(max.formatted())点" }
}

enum SubmissionStatus: String, Codable {
    case submitted = "confirmed", pending, unknown
    /// 開いた記録はあるが、提出したかどうかを WebClass の一覧からは判定できない
    case opened
    /// 開いただけで、ファイルを提出していないことを回答ページで確かめたもの
    case empty
    /// 答えていない問題が残っているもの
    case partial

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
    /// WebClass の得点表の表示
    var score: String?
    var grade: QuizGrade?
    /// 教材の ID。公開期間外の教材にはリンクがないので、リンクとは別に持つ
    var contents: String?

    var contentsID: String? {
        contents ?? URLComponents(string: href)?.queryItems?.first { $0.name == "set_contents_id" }?.value
    }
    var isReport: Bool { category.contains("レポート") }
    /// 結果を1問ずつ読んで、答えたかどうかを確かめられるもの
    var hasResults: Bool { ["テスト", "自習", "一問一答", "試験"].contains { category.contains($0) } }
    /// アプリの問題の画面で開くもの
    var opensQuiz: Bool {
        canOpen && !isMaterial && !isReport && !isUpcoming() && !Self.places.contains { category.contains($0) }
    }
    /// アプリの提出画面で開くもの
    var opensSubmission: Bool { isReport && canOpen && contentsID != nil && !isUpcoming() && !isOverdue() }

    var id: String { contentsID.map { "\(courseID)|\($0)" } ?? "\(courseID)|\(folder)|\(title)|\(href)" }
    var isMaterial: Bool { category.contains("資料") }
    var isForum: Bool { (category.contains("掲示板") || category.contains("会議")) && canOpen && contentsID != nil }
    /// 答えたり出したりするもの。締切がなくても含める
    var isTask: Bool { !isMaterial && !Self.places.contains { category.contains($0) } }
    /// 課題ではなく、書き込んだり話したりする場所
    private static let places = ["掲示板", "会議", "チャット", "Wiki"]
    /// WebClass 側にリンクがない教材(公開期間外など)は開けない
    var canOpen: Bool { !href.isEmpty }
    /// 答え残しがあるものは、締切まで未提出として残す。締切後は出した分が提出になる
    var isDone: Bool { isDone() }
    func isDone(now: Date = .now) -> Bool { (status == .submitted || status == .partial && isOverdue(now: now)) && !needsResubmission }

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
