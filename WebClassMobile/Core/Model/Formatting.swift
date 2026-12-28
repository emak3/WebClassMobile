import SwiftUI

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
