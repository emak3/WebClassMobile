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

    func showGakumu(_ routes: GakumuRoute...) { gakumu = routes; tab = .gakumu }
    func show(_ course: Course) { self.course = course; tab = .timetable }
    func search(_ text: String) { query = text; tab = .search }
}
