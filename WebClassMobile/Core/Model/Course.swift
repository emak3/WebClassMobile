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
