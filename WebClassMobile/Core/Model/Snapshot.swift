import Foundation

struct CoursePage: Codable {
    var items: [CourseItem]
    var updatedAt: Date
    /// 得点表を読めず、提出の状態がわからない
    var lacksScores: Bool?
    /// 教材が1件も見つからず、「教材がありません」とも書かれていない
    var lacksItems: Bool?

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
    /// 今年度の、すべての学期のコース
    var yearCourses: [Course]?
    /// 教材の ID ごとの、レポートの提出確認の結果
    var reports: [String: ReportCheck]?

    /// 提出確認の結果を教材に反映する。確認後にまた開いたものは反映しない
    mutating func applyReports() {
        for (course, page) in pages {
            for (index, item) in page.items.enumerated() {
                guard let id = item.contentsID, let check = reports?[id],
                      // 結果は1問ずつ読んだので、点だけで提出済みとしたものより優先する
                      item.status != .submitted || item.reportFile != nil || check.grade != nil,
                      // 開き直しただけでは結果は消えないので、読み直すまで前の判定を使う
                      check.isAnswered || check.grade != nil && check.state == .submitted || check.execCount == item.execCount,
                      item.status != .pending || check.state == .submitted else { continue }
                var next = item
                if let grade = check.grade {
                    next.grade = grade
                    next.reportFile = nil
                    next.status = switch check.state { case .submitted: .submitted; case .partial: .partial; case .empty: .empty; case .unclear: item.status }
                    pages[course]?.items[index] = next
                    continue
                }
                next.reportFile = check.state == .submitted ? check.fileName ?? "ファイル" : nil
                next.status = switch check.state { case .submitted: .submitted; case .empty: .empty; case .partial: .partial; case .unclear: .opened }
                pages[course]?.items[index] = next
            }
        }
    }
}
