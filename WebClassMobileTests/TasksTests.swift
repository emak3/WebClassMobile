import Foundation
import Testing
@testable import WebClassMobile

struct TasksTests {
    private let now = Date(timeIntervalSince1970: 1_791_428_400)
    private let shown = Course(id: "now", name: "後期の科目", detail: ""), spring = Course(id: "spring", name: "前期の科目", detail: "")
    private let old = Course(id: "old", name: "去年の科目", detail: "")

    private func item(_ id: String, in course: Course? = nil, kind: String = "レポート", hours: Double? = nil, status: SubmissionStatus = .pending,
                      runs: Int = 0, score: String? = nil, isOpen: Bool = true) -> CourseItem {
        let course = course ?? shown
        return CourseItem(courseID: course.id, courseName: course.name, folder: "", title: id, category: kind, href: isOpen ? "/do?set_contents_id=\(id)" : "",
                          isNew: false, start: nil, end: hours.map { now.addingTimeInterval($0 * 3600) }, needsResubmission: false, status: status,
                          execCount: runs, score: score, contents: id)
    }

    private func snapshot(_ items: [CourseItem], year: [Course]? = nil) -> Snapshot {
        let home = HomePage(slots: [Slot(day: 0, period: "1・2限", course: shown)], others: [], notices: [], years: [], semesters: [])
        return Snapshot(home: home, pages: Dictionary(grouping: items, by: \.courseID).mapValues { CoursePage(items: $0, updatedAt: now) },
                        yearCourses: year ?? [shown, spring])
    }

    private func titles(_ filter: TaskFilter, _ snapshot: Snapshot) -> [String] { filter.items(in: snapshot.tasks, now: now).map(\.title) }

    /// どの課題も、3つの区分のどれか1つに必ず入る
    @Test func everyTaskAppearsOnce() {
        let all: [SubmissionStatus] = [.submitted, .pending, .unknown, .opened, .empty, .partial]
        let items = all.flatMap { status in [nil, 5, -5].map { item("\(status)\($0 ?? 0)", hours: $0, status: status) } }
        let lists = TaskFilter.allCases.map { titles($0, snapshot(items)) }
        #expect(lists.flatMap { $0 }.sorted() == items.map(\.title).sorted())
    }

    @Test func keepsTasksWithoutDeadlineAfterOpening() {
        #expect(titles(.open, snapshot([item("開いた", status: .opened, runs: 1), item("近い", hours: 3), item("資料", kind: "資料"), item("掲示板", kind: "掲示板")])) == ["近い", "開いた"])
    }

    @Test func includesOtherTermsOfThisYear() {
        let items = [item("前期の課題", in: spring, hours: 48), item("前期の締切なし", in: spring), item("去年の締切なし", in: old), item("去年の課題", in: old, hours: 24)]
        #expect(titles(.open, snapshot(items)) == ["去年の課題", "前期の課題", "前期の締切なし"])
        #expect(snapshot([]).coursesToSync.map(\.id) == ["now", "spring"])
    }

    /// 公開期間が終わってリンクが消えても、提出を確かめた結果を保つ
    @Test func keepsResultAfterClosing() {
        var data = snapshot([item("a", hours: 1, status: .opened, runs: 1)])
        #expect(data.needsCheck(data.tasks[0], now: now))
        data.reports = ["a": ReportCheck(state: .submitted, fileName: "a.pdf", execCount: 1)]
        data.store(CoursePage(items: [item("a", hours: -1, status: .opened, runs: 1, isOpen: false)], updatedAt: now), for: shown.id)
        #expect(titles(.done, data) == ["a"] && titles(.past, data).isEmpty)
        #expect(!data.needsCheck(data.tasks[0], now: now))
    }

    @Test func checksOverdueReportOnlyOnce() {
        var data = snapshot([item("a", hours: -1, status: .opened, runs: 1)])
        #expect(data.needsCheck(data.tasks[0], now: now))
        data.reports = ["a": ReportCheck(state: .unclear, fileName: nil, execCount: 1, checkedAt: .distantPast)]
        #expect(!data.needsCheck(data.tasks[0], now: now))
        data.reports?["a"]?.execCount = 0
        #expect(data.needsCheck(data.tasks[0], now: now))
    }

    @Test func partialIsOpenUntilDeadline() {
        let data = snapshot([item("前", kind: "自習", hours: 1, status: .partial), item("後", kind: "自習", hours: -1, status: .partial)])
        #expect(titles(.open, data) == ["前"] && titles(.done, data) == ["後"])
    }

    @Test func groupsHaveUniqueIDs() {
        let items = [-1, -2, 1, 2, 30].map { item("\($0)", hours: $0, status: .submitted) } + [item("なし", status: .submitted)]
        let groups = TaskGroup.make(TaskFilter.done.items(in: snapshot(items).tasks, now: now), now: now)
        #expect(Set(groups.map(\.id)).count == groups.count && groups.flatMap(\.items).count == items.count)
    }

    @Test func midnightBelongsToThePreviousDay() throws {
        let today = Calendar.current.startOfDay(for: now), midnight = today.addingTimeInterval(86_400), evening = today.addingTimeInterval(20 * 3600)
        for end in [midnight, midnight.addingTimeInterval(59)] {
            #expect(end.deadlineDay == today && end.deadlineTime == "24:00" && end.deadlineLabel(now: evening) == "あと4時間")
        }
        #expect(midnight.addingTimeInterval(3600).deadlineLabel(now: evening) == "明日まで")
        #expect(midnight.addingTimeInterval(60).deadlineDay == midnight)
    }
}
