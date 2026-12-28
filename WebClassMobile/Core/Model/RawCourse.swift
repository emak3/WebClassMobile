import Foundation

/// コースのページから `Scripts.course` が読み取ったもの
struct RawCourse: Decodable {
    let items: [Item]
    let lacksScores, lacksItems: Bool

    func page(in course: Course) -> CoursePage {
        CoursePage(items: items.map { $0.item(in: course) }, updatedAt: .now, lacksScores: lacksScores ? true : nil, lacksItems: lacksItems ? true : nil)
    }

    struct Item: Decodable {
        let id: String?
        let folder, title, category, href: String
        let isNew, needsResubmission: Bool
        let start, end: String?
        /// 秒まで正確な締切(1970年からの秒数)
        let endsAt: Double?
        let status: SubmissionStatus
        let execCount: Int?
        let score: String?

        func item(in course: Course) -> CourseItem {
            let shown = end.flatMap(Self.formatter.date), exact = endsAt.map { Date(timeIntervalSince1970: $0) }
            return CourseItem(courseID: course.id, courseName: course.name, folder: folder, title: title,
                              category: category, href: href, isNew: isNew,
                              start: start.flatMap(Self.formatter.date), end: [shown, exact].compactMap { $0 }.max(),
                              needsResubmission: needsResubmission, status: status, execCount: execCount, score: score, contents: id)
        }

        private static let formatter: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "Asia/Tokyo")
            f.dateFormat = "yyyy/MM/dd HH:mm"
            return f
        }()
    }
}
