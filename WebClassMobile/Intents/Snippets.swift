import AppIntents
import SwiftUI

// Siri やショートカットの結果に出す小さな表示

struct LessonLine: Hashable { let period, name: String; let details: [String]; let flags: [String] }

private struct SnippetList<Data: RandomAccessCollection, Row: View>: View where Data.Element: Hashable {
    let items: Data
    var total: Int?
    @ViewBuilder let row: (Data.Element) -> Row

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 { Divider() }
                    row(item)
                }
                if let total, total > items.count { Text("ほか\(total - items.count)件").font(.footnote).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .environment(\.locale, Locale(identifier: "ja_JP"))
        }
    }
}

struct TaskSnippet: View {
    let tasks: [TaskEntity]
    var body: some View {
        SnippetList(items: tasks.prefix(3).map(\.id), total: tasks.count) { id in
            if let task = tasks.first(where: { $0.id == id }) {
                Button(intent: OpenTaskIntent(task)) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.title).lineLimit(2)
                            Text(task.course).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let due = task.due {
                            VStack(alignment: .trailing, spacing: 2) {
                                if due.isUrgent { MarkedText(due.deadlineLabel, symbol: "clock.badge.exclamationmark.fill", color: .red) } else { Text(due.deadlineLabel) }
                                Text(due.jpDay).foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct LessonSnippet: View {
    let lines: [LessonLine]
    @ScaledMetric(relativeTo: .subheadline) private var width = 80
    var body: some View {
        SnippetList(items: lines) { line in
            HStack(spacing: 12) {
                Text(line.period).font(.subheadline).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: width, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.name)
                    FactLine(line.details)
                    ForEach(line.flags, id: \.self) { Text($0).font(.subheadline.weight(.semibold)) }
                }
            }
        }
    }
}

struct AttendanceSnippet: View {
    let courses: [AttendanceCourse]
    var body: some View {
        SnippetList(items: Array(courses.prefix(4)), total: courses.count) { course in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(course.name)
                    if course.missed > 0 { MarkedText("欠席 \(course.missed)時限分", symbol: "xmark.circle.fill", color: .red).font(.subheadline) }
                }
                Spacer()
                Text("\(course.attended)/\(course.held)").monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

struct SyllabusSnippet: View {
    let items: [SyllabusEntity]
    var body: some View {
        SnippetList(items: items.map(\.id)) { id in
            if let item = items.first(where: { $0.id == id }) {
                Button(intent: OpenSyllabusIntent(item)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                            FactLine([item.teacher, item.schedule])
                        }
                        Spacer()
                        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
