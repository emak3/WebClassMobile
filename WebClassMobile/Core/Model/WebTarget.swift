import Foundation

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
