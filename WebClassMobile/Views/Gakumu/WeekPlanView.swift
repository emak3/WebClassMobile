import SwiftUI

/// 日付ごとの授業。休講、補講、授業変更がわかる
struct WeekPlanView: View {
    @Environment(GakumuModel.self) private var gakumu
    @State private var date = Date.now
    @State private var plan: WeekPlan?
    @State private var error: Error?
    @State private var isLoading = false

    private var isThisWeek: Bool { Self.week.isDate(date, equalTo: .now, toGranularity: .weekOfYear) }
    /// 学務システムの週は月曜に始まる
    private static var week: Calendar { var c = Calendar(identifier: .gregorian); c.firstWeekday = 2; return c }

    var body: some View {
        List {
            if let plan {
                ForEach(Array(plan.days.enumerated()), id: \.offset) { index, day in
                    let blocks = Block.merge(plan.lessons.filter { $0.day == index })
                    if !blocks.isEmpty {
                        let shown = self.day(index)
                        Section {
                            ForEach(blocks) { BlockRow(block: $0) }
                        } header: {
                            ListHeader(shown?.jpDay ?? day) { if let shown, Calendar.current.isDateInToday(shown) { Text("今日") } }
                        }
                    }
                }
                if plan.lessons.isEmpty {
                    Section { Text("この週の授業はありません").foregroundStyle(.secondary) }
                }
                if !plan.extras.isEmpty {
                    Section("集中・その他") {
                        ForEach(plan.extras, id: \.self) { extra in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(extra.name)
                                FactLine([extra.term, extra.teacher])
                                if !extra.span.isEmpty { Text(extra.span).font(.subheadline).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
            }
        }
        .headerProminence(.increased)
        .opacity(isLoading && plan != nil ? 0.5 : 1)
        .stateOverlay {
            if plan == nil, let error { GakumuFailure(error: error) { Task { await load() } } }
            else if isLoading { ProgressView().accessibilityLabel("読み込んでいます") }
        }
        .navigationTitle("授業予定")
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("前の週", systemImage: "chevron.left") { move(-1) }
                Button("今週") { date = .now }.disabled(isThisWeek)
                Button("次の週", systemImage: "chevron.right") { move(1) }
            }
        }
        .refreshable { await load() }
        .task(id: Key(date: date, session: gakumu.session)) { await load() }
    }

    private struct Key: Equatable { let date: Date; let session: Int }

    private var monday: Date? { Self.week.dateInterval(of: .weekOfYear, for: date)?.start }
    private func day(_ index: Int) -> Date? { monday.flatMap { Self.week.date(byAdding: .day, value: index, to: $0) } }

    private var subtitle: String {
        guard let monday, let last = day(5) else { return "" }
        let style = Date.FormatStyle(locale: Locale(identifier: "ja_JP")).month().day()
        return "\(monday.formatted(style))〜\(last.formatted(style))"
    }

    private func move(_ weeks: Int) { date = Self.week.date(byAdding: .weekOfYear, value: weeks, to: date) ?? date }

    private func load() async {
        isLoading = true
        error = nil
        do {
            let next = try await gakumu.week(of: date)
            guard !Task.isCancelled else { return }
            plan = next
        } catch is CancellationError { return } catch {
            guard !Task.isCancelled else { return }
            // 別の週の内容を残すと取り違えるので消す
            plan = nil
            self.error = error
        }
        isLoading = false
    }

    /// 続きの時限が同じ授業なら1行にまとめる
    struct Block: Identifiable {
        let lesson: WeekLesson
        var periods: [Int]
        var id: String { "\(lesson.code)-\(periods.first ?? 0)-\(lesson.flags.joined())" }
        var label: String {
            periods.count > 2 ? "\(periods[0])〜\(periods[periods.count - 1])限" : periods.map(String.init).joined(separator: "・") + "限"
        }

        static func merge(_ lessons: [WeekLesson]) -> [Block] {
            var result: [Block] = []
            for lesson in lessons.sorted(by: { ($0.period, $0.name) < ($1.period, $1.name) }) {
                if let index = result.lastIndex(where: { $0.lesson.code == lesson.code && $0.lesson.name == lesson.name && $0.lesson.flags == lesson.flags
                    && $0.lesson.room == lesson.room && $0.periods.last == lesson.period - 1 }) { result[index].periods.append(lesson.period) }
                else { result.append(Block(lesson: lesson, periods: [lesson.period])) }
            }
            return result
        }
    }
}

private struct BlockRow: View {
    let block: WeekPlanView.Block
    @ScaledMetric(relativeTo: .subheadline) private var width = 56

    private var isCancelled: Bool { block.lesson.flags.contains { $0.contains("休講") } }

    var body: some View {
        NavigationLink(value: GakumuRoute.lesson(block.lesson)) {
            HStack(spacing: 12) {
                Text(block.label)
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize().frame(minWidth: width, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(block.lesson.name).foregroundStyle(isCancelled ? .secondary : .primary)
                    FactLine([block.lesson.room, block.lesson.teacher])
                    ForEach(block.lesson.flags, id: \.self) { flag in
                        MarkedText(flag, symbol: flag.contains("休講") ? "minus.circle.fill" : flag.contains("補講") ? "plus.circle.fill" : "arrow.triangle.2.circlepath.circle.fill",
                                   color: flag.contains("休講") ? .red : flag.contains("補講") ? .green : .orange)
                            .font(.subheadline)
                    }
                }
            }
        }
    }
}

/// 授業の詳細
struct LessonView: View {
    @Environment(GakumuModel.self) private var gakumu
    let lesson: WeekLesson

    var body: some View {
        GakumuLoaded { _ in try await gakumu.lesson(path: lesson.path) } content: { fields in
            List {
                Section {
                    ForEach(fields.filter { $0.title != "授業名称" }, id: \.self) { field in
                        LabeledContent(field.title.replacingOccurrences(of: "氏名", with: "")) { Text(field.text).textSelection(.enabled) }
                    }
                }
                if !lesson.code.isEmpty {
                    Section {
                        NavigationLink(value: GakumuRoute.syllabusDetail(LessonKey(code: lesson.code, year: lesson.year), lesson.name)) {
                            Label("シラバス", optical: "book")
                        }
                    }
                }
            }
            .tightTop()
        }
        .navigationTitle(lesson.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
