import SwiftUI

extension CourseItem {
    struct Mark {
        let text, symbol: String
        let color: Color
        var spoken: String
        init(_ text: String, _ symbol: String, _ color: Color, spoken: String? = nil) {
            (self.text, self.symbol, self.color, self.spoken) = (text, symbol, color, spoken ?? text)
        }
    }

    /// 提出の状態。課題の一覧とコースの画面で同じ書き方にする
    var mark: Mark? {
        if needsResubmission { return Mark("再提出が必要", "exclamationmark.triangle.fill", .red) }
        switch status {
        case .partial:
            guard let grade else { return Mark("未回答の問題あり", "exclamationmark.circle.fill", .orange) }
            return Mark("\(grade.total)問中\(grade.missing)問が未回答", "exclamationmark.circle.fill", .orange)
        case .empty: return Mark(isReport ? "開いただけで未提出" : "開いただけで未回答", "circle.dashed", .secondary)
        case .opened: return isMaterial ? nil : Mark("提出できたか要確認", "questionmark.circle", .secondary)
        case .submitted:
            let done = isReport ? "提出済み" : "回答済み"
            guard let grade else {
                let file = isReport ? reportFile : nil
                return Mark(file ?? done, "checkmark.circle.fill", .green, spoken: file.map { "提出済み、\($0)" })
            }
            if grade.ungraded > 0 { return Mark(isReport ? "提出済み、採点待ち" : "全問回答済み、採点待ち", "checkmark.circle.fill", .green) }
            if grade.isPerfect { return Mark("満点 \(grade.points)", "star.circle.fill", .green) }
            if grade.passed == false { return Mark("不合格 \(grade.points)", "xmark.circle.fill", .orange) }
            return Mark(grade.max > 0 ? "\(done) \(grade.points)" : done, "checkmark.circle.fill", .green)
        case .pending, .unknown: return nil
        }
    }
}

/// 課題の1行。`showsDate` は日付ごとに分けた一覧では不要
struct TaskRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: CourseItem
    var showsDate = true
    /// 検索で目立たせる語
    var words: [String] = []

    var body: some View {
        ItemLink(item: item) {
            HStack(spacing: 12) {
                RowLayout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title.highlighted(words))
                        Text(item.courseName.shortCourseName.highlighted(words)).font(.subheadline).foregroundStyle(.secondary)
                        if item.isUpcoming(), let start = item.start {
                            Text("\(start.jpDay)から受付").font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let mark = item.mark {
                            MarkedText(mark.text, symbol: mark.symbol, color: mark.color).font(.subheadline)
                                .accessibilityElement(children: .ignore).accessibilityLabel(mark.spoken)
                        }
                    }
                } detail: {
                    deadline
                }
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
    }

    @ViewBuilder private var deadline: some View {
        if let end = item.end {
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                if showsDate {
                    if end.isUrgent, !item.isDone {
                        MarkedText(end.deadlineLabel, symbol: "clock.badge.exclamationmark.fill", color: .red)
                        .fontWeight(.semibold)
                    } else {
                        Text(end.deadlineLabel)
                    }
                    Text(end.deadlineDay.jpDay).foregroundStyle(.secondary)
                } else {
                    Text(end.deadlineTime).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
        }
    }
}

/// 時限とコース名の1行
struct ClassRow: View {
    let slot: Slot
    @ScaledMetric(relativeTo: .subheadline) private var width = 34

    var body: some View {
        NavigationLink(value: slot.course) {
            HStack(spacing: 12) {
                Text(slot.shortPeriod)
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
                    .frame(minWidth: width, alignment: .leading)
                    .accessibilityLabel(slot.period)
                Text(slot.course.shortName)
            }
        }
    }
}

struct CourseRow: View {
    let course: Course
    var body: some View {
        NavigationLink(value: course) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(course.shortName)
                    if !course.schedule.isEmpty {
                        Text(course.schedule).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .twoLineHeight()
            }
        }
    }
}

struct NoticeRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let notice: Notice

    var body: some View {
        NavigationLink(value: notice) {
            RowLayout {
                VStack(alignment: .leading, spacing: 2) {
                    if notice.important {
                        MarkedText("重要", symbol: "exclamationmark.circle.fill", color: .red)
                        .font(.subheadline.weight(.semibold))
                    }
                    Text(notice.title).lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    Text(notice.source.shortCourseName).font(.subheadline).foregroundStyle(.secondary)
                }
            } detail: {
                Text(notice.date).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
    }
}
