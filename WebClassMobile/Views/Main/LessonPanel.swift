import SwiftUI

/// 時間割の1コマ。続きの時限が同じ授業なら1つにまとめる
struct LessonBlock: Identifiable, Hashable {
    let day: Int
    let course: Course
    /// 表の何行目から何行分か
    let row: Int
    var span: Int
    var periods: [Int]
    /// 同じ時限に授業が重なるときの、上からの位置と数
    var lane = 0, lanes = 1

    var id: String { "\(day)|\(row)|\(course.id)" }
    var periodLabel: String {
        guard let first = periods.first, let last = periods.last else { return "" }
        return periods.count > 2 ? "\(first)〜\(last)限" : periods.map(String.init).joined(separator: "・") + "限"
    }

    static func numbers(_ period: String) -> [Int] { period.split { !$0.isNumber }.compactMap { Int($0) } }

    static func merge(_ slots: [Slot], rows: [String]) -> [LessonBlock] {
        var result: [LessonBlock] = []
        for (row, period) in rows.enumerated() {
            for (day, entries) in Dictionary(grouping: slots.filter { $0.period == period }, by: \.day).sorted(by: { $0.key < $1.key }) {
                for (lane, slot) in entries.enumerated() {
                    let numbers = numbers(period)
                    if entries.count == 1, let index = result.lastIndex(where: {
                        $0.day == day && $0.course.id == slot.course.id && $0.lanes == 1 && $0.row + $0.span == row
                            && $0.periods.last.map { $0 + 1 } == numbers.first
                    }) {
                        result[index].span += 1
                        result[index].periods += numbers
                    } else {
                        result.append(LessonBlock(day: day, course: slot.course, row: row, span: 1, periods: numbers, lane: lane, lanes: entries.count))
                    }
                }
            }
        }
        return result
    }
}

/// 押した授業の詳細。低いシートなので、システムが Liquid Glass で表示する
struct LessonPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(GakumuModel.self) private var gakumu
    let block: LessonBlock
    let close: () -> Void
    let open: (CourseItem) -> Void
    let openCourse: () -> Void
    @State private var height: CGFloat = 260

    private var tasks: [CourseItem] { model.openTasks.filter { $0.courseID == block.course.id } }

    var body: some View {
        let lesson = gakumu.lesson(for: block)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(block.course.shortName).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        Text("\(DayName.short[block.day])曜 \(block.periodLabel)").foregroundStyle(.secondary)
                        ForEach(gakumu.flagsThisWeek(for: block), id: \.self) { flag in
                            MarkedText("今週は\(flag)", symbol: "exclamationmark.circle.fill", color: flag.contains("休講") ? .red : .orange)
                                .font(.subheadline)
                        }
                    }
                    .padding(.top, 8)
                    Spacer(minLength: 0)
                    // 題名の帯があるシートの✕と、同じ大きさと位置にそろえる
                    Button(role: .close, action: close) {
                        Image(systemName: "xmark").font(.title3.weight(.medium)).frame(width: 44, height: 44).contentShape(.circle)
                    }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
                    .padding(.trailing, -8)
                    .accessibilityLabel("閉じる")
                }
                if let lesson {
                    VStack(spacing: 10) {
                        if !lesson.room.isEmpty { LabeledContent("教室", value: lesson.room) }
                        if !lesson.teacher.isEmpty { LabeledContent("先生", value: lesson.teacher) }
                    }
                }
                if !tasks.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("課題").font(.headline).accessibilityAddTraits(.isHeader).padding(.bottom, 4)
                        ForEach(tasks.prefix(3)) { item in
                            Button { open(item) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(item.title).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    if let end = item.end {
                                        Text(end.deadlineLabel).font(.subheadline).foregroundStyle(end.isUrgent ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                                    }
                                }
                                .frame(minHeight: 44)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .disabled(!item.canOpen)
                        }
                        if tasks.count > 3 { Text("ほか\(tasks.count - 3)件").font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
                Button(action: openCourse) { Text("コースを開く").frame(maxWidth: .infinity) }
                    .buttonStyle(.glassProminent).tint(.prominent).controlSize(.extraLarge)
            }
            .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 8)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        // 表を見ながら、ほかの授業に切り替えられるようにする
        .presentationBackgroundInteraction(.enabled)
    }
}
