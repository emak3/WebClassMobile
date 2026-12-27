import SwiftUI

/// Siri やショートカット、Spotlight から開く画面を、各タブへ伝える
@Observable
final class AppRouter {
    static let shared = AppRouter()
    var tab: AppTab?
    /// 学務のタブで開く画面。先頭から順に積む
    var gakumu: [GakumuRoute]?
    var course: Course?
    var query: String?
    /// 押された通知が示すもの。ログインと時間割の読み込みが終わってから開く
    var arrived: Arrival?
    /// 「今日」のタブで開く画面
    var today: TodayRoute?

    enum Arrival: Equatable { case item(course: String, contents: String), notice(String), messages, login }
    enum TodayRoute: Equatable { case notice(Notice), messages }

    func showGakumu(_ routes: GakumuRoute...) { gakumu = routes; tab = .gakumu }
    func show(_ course: Course) { self.course = course; tab = .timetable }
    func search(_ text: String) { query = text; tab = .search }
}
