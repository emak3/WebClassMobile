import Foundation

/// 課題一覧の中身を決めるところ。通信も画面も使わないので、ここだけでテストできる

enum TaskFilter: String, CaseIterable, Identifiable {
    case open = "未提出", done = "提出済み", past = "期限切れ"
    var id: Self { self }

    /// `tasks` は締切の近い順に並んでいること
    func items(in tasks: [CourseItem], now: Date = .now) -> [CourseItem] {
        switch self {
        case .open: tasks.filter { !$0.isDone(now: now) && !$0.isOverdue(now: now) }
        case .done:
            // 受付中のものを締切が近い順に出し、その後に締切が過ぎたものを新しい順に続ける
            tasks.filter { $0.isDone(now: now) && !$0.isOverdue(now: now) }
                + tasks.filter { $0.isDone(now: now) && $0.isOverdue(now: now) }.reversed()
        case .past: tasks.filter { !$0.isDone(now: now) && $0.isOverdue(now: now) }.reversed()
        }
    }
}

/// 同じ日に締め切られる課題のまとまり
struct TaskGroup: Identifiable {
    /// 今日の分は、締切の前と後の2つのまとまりに分かれることがある
    struct ID: Hashable { let day: Date?, isOverdue: Bool }
    let id: ID
    var items: [CourseItem]

    static func make(_ items: [CourseItem], now: Date = .now) -> [TaskGroup] {
        var groups: [TaskGroup] = []
        for item in items {
            let id = ID(day: item.end?.deadlineDay, isOverdue: item.isOverdue(now: now))
            if groups.last?.id == id { groups[groups.count - 1].items.append(item) } else { groups.append(TaskGroup(id: id, items: [item])) }
        }
        return groups
    }
}

extension Snapshot {
    /// 今年度のコースの課題と、ほかの年度のコースの締切がある課題を、締切の近い順に並べたもの。締切のないものは最後
    var tasks: [CourseItem] {
        let current = Set((yearCourses ?? home.allCourses).map(\.id))
        return pages.flatMap { id, page in page.items.filter { $0.isTask && ($0.end != nil || current.contains(id)) } }
            .sorted { ($0.end ?? .distantFuture, $0.courseName, $0.title) < ($1.end ?? .distantFuture, $1.courseName, $1.title) }
    }

    /// 課題を確かめるコース。前期の課題が後期に受付中のこともあるので、表示中の学期だけでなく今年度のすべてを含める
    var coursesToSync: [Course] {
        var seen = Set<String>()
        let others = tasks.filter { $0.end != nil && !$0.isDone() && !$0.isOverdue() }.map { Course(id: $0.courseID, name: $0.courseName, detail: "") }
        return (home.allCourses + (yearCourses ?? []) + others).filter { seen.insert($0.id).inserted }
    }

    /// 提出したかどうかを、結果のページを読んで確かめる必要があるか
    func needsCheck(_ item: CourseItem, now: Date = .now) -> Bool {
        guard item.isTask, !item.needsResubmission, !item.isUpcoming(now: now), let id = item.contentsID else { return false }
        let old = reports?[id].flatMap { $0.execCount == item.execCount ? $0 : nil }
        let age = now.timeIntervalSince(old?.checkedAt ?? .distantPast)
        if item.isReport {
            guard item.status == .opened || item.status == .empty else { return false }
            guard let old else { return true }
            // 締切が過ぎたものは変わらないので、一度だけ読む
            guard old.state != .submitted, !item.isOverdue(now: now) else { return false }
            return age > (item.end == nil ? 86_400 : 3_600)
        }
        guard item.hasResults, item.status != .pending, (item.execCount ?? 1) > 0 else { return false }
        guard let old, item.score == nil || old.score == item.score, old.grade != nil || old.state == .unclear else { return true }
        // 採点待ちのものと読み取れなかったものは、一日おいて見直す
        guard old.state == .unclear || (old.grade?.ungraded ?? 0) > 0, !item.isOverdue(now: now) else { return false }
        return age > 86_400
    }

    /// コースを読み直した結果を入れる
    mutating func store(_ page: CoursePage, for id: String) {
        pages[id] = page.filled(from: pages[id])
        applyReports()
    }
}

extension CoursePage {
    /// 一部しか読めなかったときは、課題が消えたり、提出済みのものが未提出に戻ったりして見えないよう、前の内容で補う
    func filled(from old: CoursePage?) -> CoursePage {
        guard let old else { return self }
        if lacksItems == true, !old.items.isEmpty { return old }
        guard lacksScores == true else { return self }
        let known = Dictionary(old.items.compactMap { item in item.contentsID.map { ($0, item) } }) { first, _ in first }
        var page = self
        for (index, item) in items.enumerated() where item.status == .unknown {
            guard let before = item.contentsID.flatMap({ known[$0] }) else { continue }
            page.items[index].status = before.status
            page.items[index].score = before.score
            page.items[index].grade = before.grade
            page.items[index].reportFile = before.reportFile
        }
        return page
    }
}

nonisolated extension Date {
    /// 0:00 の締切は前の日の終わりのことなので、前の日として数える
    var deadlineDay: Date { Calendar.current.startOfDay(for: addingTimeInterval(endsAtMidnight ? -60 : 0)) }
    /// WebClass の締切には、表示されない59秒が付いていることがある
    private var endsAtMidnight: Bool { timeIntervalSince(Calendar.current.startOfDay(for: self)) < 60 }

    var deadlineTime: String { endsAtMidnight ? "24:00" : jpTime }
    var deadlineDate: String { "\(deadlineDay.jpDay) \(deadlineTime)" }

    /// 締切までの短い表現
    var deadlineLabel: String { deadlineLabel(now: .now) }
    func deadlineLabel(now: Date) -> String {
        if self < now { return "期限切れ" }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: deadlineDay).day ?? 0
        switch days {
        case ...0:
            let minutes = Int(timeIntervalSince(now) / 60)
            return minutes < 60 ? "あと\(max(minutes, 1))分" : "あと\(minutes / 60)時間"
        case 1: return "明日まで"
        default: return "あと\(days)日"
        }
    }
}
