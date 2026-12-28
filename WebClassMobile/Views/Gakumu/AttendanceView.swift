import SwiftUI

/// 科目ごとの出席状況
struct AttendanceView: View {
    @Environment(GakumuModel.self) private var gakumu
    @State private var error: Error?

    private var list: AttendanceList? { gakumu.cache.attendance }

    /// 今の学期、通年、そのほかの順に並べる
    private var terms: [(name: String, courses: [AttendanceCourse])] {
        guard let list else { return [] }
        let current = list.period.split(separator: " ").last.map(String.init) ?? ""
        func order(_ term: String) -> Int { term == current ? 0 : term.hasPrefix("通年") ? 1 : 2 }
        let names = list.courses.map(\.term).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return names.enumerated().sorted { (order($0.element), $0.offset) < (order($1.element), $1.offset) }
            .map { name in (name.element, list.courses.filter { $0.term == name.element }) }
    }

    var body: some View {
        List {
            GakumuStatusSection(updated: list == nil ? nil : gakumu.cache.attendanceAt, error: list == nil ? nil : failure)
            ForEach(terms, id: \.name) { term in
                Section(term.name) { ForEach(term.courses) { AttendanceRow(course: $0) } }
            }
            if !terms.isEmpty {
                Section {} footer: {
                    Text("出席した時限数と、行われた時限数です。遅刻は出席に含まれます。")
                }
            }
        }
        .headerProminence(.increased)
        .stateOverlay {
            if list == nil {
                if let error { GakumuFailure(error: error) { Task { await load() } } } else { ProgressView("出席状況を読み込んでいます") }
            } else if terms.isEmpty {
                ContentUnavailableView("履修中の授業はありません", systemImage: "person.crop.circle.badge.checkmark")
            }
        }
        .navigationTitle("出席状況")
        .navigationSubtitle(list?.period ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: gakumu.session) { await load() }
    }

    private var failure: String? {
        guard let error else { return nil }
        if case GakumuError.needsLogin = error { return nil }
        return error.localizedDescription
    }

    private func load() async {
        error = nil
        do { try await gakumu.refreshAttendance() } catch is CancellationError {} catch { self.error = error }
    }
}

private struct AttendanceRow: View {
    let course: AttendanceCourse

    var body: some View {
        NavigationLink(value: GakumuRoute.attendanceCourse(course)) {
            RowLayout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(course.name)
                    FactLine([course.schedule, course.teacher])
                    if course.missed > 0 {
                        MarkedText("欠席 \(course.missed)時限分", symbol: "xmark.circle.fill", color: .red).font(.subheadline)
                    }
                }
            } detail: {
                Text("\(course.attended)/\(course.held)").monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityLabel("\(course.held)時限のうち\(course.attended)時限出席")
            }
        }
    }
}

/// 1つの授業の、日ごとの出欠
struct AttendanceCourseView: View {
    @Environment(GakumuModel.self) private var gakumu
    let course: AttendanceCourse

    var body: some View {
        GakumuLoaded { fresh in
            try await gakumu.attendanceRecords(course, fresh: fresh)
        } content: { records in
            let days = Day.group(records, year: Int(course.year) ?? AcademicYear.current)
            let done = days.filter { !$0.isPending }, pending = days.filter(\.isPending)
            List {
                Section("まとめ") {
                    ForEach(course.slots, id: \.self) { slot in
                        LabeledContent([slot.term, Self.label(slot.slot)].filter { !$0.isEmpty }.joined(separator: " ")) {
                            Text("\(slot.attended)/\(slot.held)回").monospacedDigit()
                        }
                    }
                    NavigationLink(value: GakumuRoute.syllabusDetail(LessonKey(code: course.code, year: course.year), course.name)) {
                        Label("シラバス", optical: "book")
                    }
                }
                if !done.isEmpty {
                    Section("記録") { ForEach(done.reversed()) { DayRow(day: $0) } }
                }
                if !pending.isEmpty {
                    Section {
                        DisclosureGroup("\(pending.count)日") { ForEach(pending) { DayRow(day: $0) } }
                    } header: { Text("未登録") }
                }
            }
            .headerProminence(.increased)
        }
        .navigationTitle(course.name)
        .navigationSubtitle(course.schedule)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 「月3」を「月曜 3限」にする
    static func label(_ slot: String) -> String {
        let period = slot.dropFirst()
        guard let day = slot.first, !period.isEmpty, period.allSatisfy(\.isNumber) else { return slot }
        return "\(day)曜 \(period)限"
    }

    struct Day: Identifiable {
        let date: String
        let label: String
        let records: [AttendanceRecord]
        var id: String { date }
        var isPending: Bool { records.allSatisfy { $0.kind == .pending } }
        /// 同じ出欠が続く時限を1行にまとめる
        var lines: [(periods: String, record: AttendanceRecord)] {
            var result: [(periods: [String], record: AttendanceRecord)] = []
            for record in records {
                let period = String(record.slot.dropFirst())
                if let last = result.last, last.record.mark == record.mark { result[result.count - 1].periods.append(period) }
                else { result.append(([period], record)) }
            }
            return result.map { line in
                let numbers = line.periods.filter { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
                return (numbers.isEmpty ? line.record.slot : numbers.joined(separator: "・") + "限", line.record)
            }
        }

        static func group(_ records: [AttendanceRecord], year: Int) -> [Day] {
            func key(_ date: String) -> Int {
                let parts = date.split(separator: "/").compactMap { Int($0) }
                guard parts.count == 2 else { return 0 }
                return (parts[0] < 4 ? parts[0] + 12 : parts[0]) * 100 + parts[1]
            }
            return Dictionary(grouping: records, by: \.date).map { date, items in
                let parts = date.split(separator: "/").compactMap { Int($0) }
                var label = date
                if parts.count == 2, let day = Calendar.current.date(from: DateComponents(
                    year: parts[0] < 4 ? year + 1 : year, month: parts[0], day: parts[1])) { label = day.jpDay }
                return Day(date: date, label: label, records: items.sorted { $0.slot.localizedStandardCompare($1.slot) == .orderedAscending })
            }
            .sorted { key($0.date) < key($1.date) }
        }
    }

    private struct DayRow: View {
        let day: Day

        var body: some View {
            RowLayout {
                Text(day.label)
            } detail: {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(day.lines.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(line.periods).foregroundStyle(.secondary).monospacedDigit()
                            MarkedText(line.record.label, symbol: line.record.symbol, color: line.record.color)
                                .frame(minWidth: 64, alignment: .leading)
                        }
                    }
                }
                .font(.subheadline)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private extension AttendanceRecord {
    var symbol: String {
        switch kind {
        case .present: "checkmark.circle.fill"
        case .late: "clock.fill"
        case .absent: "xmark.circle.fill"
        case .cancelled: "minus.circle"
        case .pending: "circle.dashed"
        case .other: "questionmark.circle"
        }
    }
    var color: Color {
        switch kind {
        case .present: .green
        case .late: .orange
        case .absent: .red
        case .cancelled, .pending, .other: .secondary
        }
    }
}
