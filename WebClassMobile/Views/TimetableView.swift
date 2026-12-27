import SwiftUI

struct TimetableView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(GakumuModel.self) private var gakumu
    @State private var path = NavigationPath()
    @State private var selected: LessonBlock?
    @State private var showsPanel = false
    /// パネルが閉じ終わってから行うこと
    @State private var afterPanel: (() -> Void)?

    private var slots: [Slot] { (model.home?.slots ?? []).sorted { $0.periodOrder < $1.periodOrder } }
    private var weekday: [Slot] { slots.filter { $0.day < 5 } }
    private var weekend: [Slot] { slots.filter { $0.day >= 5 } }

    private var year: TermOption? { model.home?.years.first(where: \.selected) }
    private var semester: TermOption? { model.home?.semesters.first(where: \.selected) }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                StatusSection()
                if weekday.isEmpty {
                    Section {
                        Text("この学期の授業はありません").foregroundStyle(.secondary)
                    } header: { termHeader }
                } else if typeSize >= .xxLarge {
                    // 表に収まらない文字サイズでは、曜日ごとの一覧にする
                    Section {} header: { termHeader }
                    ForEach(0..<5, id: \.self) { day in
                        let entries = weekday.filter { $0.day == day }
                        if !entries.isEmpty {
                            Section("\(DayName.short[day])曜日") { ForEach(entries) { ClassRow(slot: $0) } }
                        }
                    }
                } else {
                    Section {
                        WeekGrid(slots: weekday, selected: showsPanel ? selected : nil) { selected = $0; showsPanel = true }
                            // 下端に余白がないと、一覧の角の丸みで隅のコマが欠ける
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 16, trailing: 0))
                            .listRowBackground(Color.clear)
                    } header: { termHeader }
                }
                if !weekend.isEmpty {
                    Section("土曜日") { ForEach(weekend) { ClassRow(slot: $0) } }
                }
                if let others = model.home?.others, !others.isEmpty {
                    Section("その他のコース") { ForEach(others) { CourseRow(course: $0) } }
                }
            }
            .navigationTitle("時間割")
            .toolbarTitleDisplayMode(.inlineLarge)
            .headerProminence(.increased)
            .refreshable { await model.refreshHome() }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { termMenu } }
            .courseDestination()
        }
        .task(id: gakumu.session) { await gakumu.refreshLessons() }
        .sheet(isPresented: $showsPanel, onDismiss: {
            afterPanel?()
            afterPanel = nil
        }) {
            if let selected {
                LessonPanel(block: selected) { showsPanel = false } open: { item in
                    leavePanel { if item.isMaterial || item.isForum { path.append(item) } else { model.start(item) } }
                } openCourse: { leavePanel { path.append(selected.course) } }
            }
        }
        .onDisappear { showsPanel = false }
        .onChange(of: AppRouter.shared.course, initial: true) { _, course in
            guard let course else { return }
            showsPanel = false
            path = NavigationPath([course])
            AppRouter.shared.course = nil
        }
    }

    private func leavePanel(_ action: @escaping () -> Void) {
        afterPanel = action
        showsPanel = false
    }

    private var termTitle: String {
        "\(year.map(yearLabel) ?? "") \(semester.map(semesterLabel) ?? "")"
    }
    private func yearLabel(_ option: TermOption) -> String { option.value == "all" ? "全年度" : "\(option.label)年度" }
    private func semesterLabel(_ option: TermOption) -> String { option.value == "all" ? "全学期" : option.label }

    private var termHeader: some View {
        ListHeader(termTitle) { if model.isLoadingHome { ProgressView().accessibilityLabel("読み込んでいます") } }
    }

    private var termMenu: some View {
        Menu("学期") {
            Picker("学期", selection: Binding(get: { semester?.value ?? "" }, set: { value in
                Task { await model.selectTerm(year: year?.value ?? "all", semester: value) }
            })) {
                ForEach(model.home?.semesters ?? []) { Text(semesterLabel($0)).tag($0.value) }
            }
            .pickerStyle(.inline)
            Picker("年度", selection: Binding(get: { year?.value ?? "" }, set: { value in
                Task { await model.selectTerm(year: value, semester: semester?.value ?? "all") }
            })) {
                ForEach(model.home?.years ?? []) { Text(yearLabel($0)).tag($0.value) }
            }
            .pickerStyle(.menu)
        }
        .disabled(model.isLoadingHome)
        .accessibilityLabel("表示する学期")
        .accessibilityValue(termTitle)
    }
}

/// 月〜金の週の表
private struct WeekGrid: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .caption) private var rowHeight = 88
    let slots: [Slot]
    let selected: LessonBlock?
    let select: (LessonBlock) -> Void

    private let gap: CGFloat = 4, labelWidth: CGFloat = 26

    private var rows: [String] {
        var seen = Set<String>()
        return slots.map(\.period).filter { seen.insert($0).inserted }
    }

    var body: some View {
        let rows = rows, blocks = LessonBlock.merge(slots, rows: rows)
        VStack(spacing: gap) {
            HStack(spacing: gap) {
                Color.clear.frame(width: labelWidth, height: 1)
                ForEach(0..<5, id: \.self) { dayLabel($0) }
            }
            HStack(alignment: .top, spacing: gap) {
                VStack(spacing: gap) {
                    ForEach(rows, id: \.self) { row in
                        Text(LessonBlock.numbers(row).map(String.init).joined(separator: "–"))
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: labelWidth, height: rowHeight)
                            .accessibilityHidden(true)
                    }
                }
                ForEach(0..<5, id: \.self) { day in
                    ZStack(alignment: .top) {
                        Color.clear.accessibilityHidden(true)
                        ForEach(blocks.filter { $0.day == day }) { block in
                            let full = CGFloat(block.span) * (rowHeight + gap) - gap
                            let height = (full - gap * CGFloat(block.lanes - 1)) / CGFloat(block.lanes)
                            cell(block)
                                .frame(height: height)
                                .offset(y: CGFloat(block.row) * (rowHeight + gap) + CGFloat(block.lane) * (height + gap))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: CGFloat(rows.count) * (rowHeight + gap) - gap, alignment: .top)
                }
            }
        }
    }

    private func dayLabel(_ day: Int) -> some View {
        let isToday = day == DayName.today
        return Text(DayName.short[day])
            .font(.footnote.weight(isToday ? .bold : .regular))
            .foregroundStyle(isToday ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .padding(6)
            .background { if isToday { Circle().fill(.tint) } }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("\(DayName.short[day])曜日\(isToday ? "、今日" : "")")
    }

    private func cell(_ block: LessonBlock) -> some View {
        let open = model.openTasks.count { $0.courseID == block.course.id }
        let isSelected = selected?.id == block.id
        let shape = RoundedRectangle(cornerRadius: 12)
        return Button { select(block) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(block.course.shortName).font(.caption.weight(.semibold)).lineLimit(block.lanes > 1 ? 1 : 4)
                Spacer(minLength: 0)
                if open > 0 { Text("課題\(open)件").font(.caption2).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 8).padding(.leading, 7).padding(.trailing, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(block.course.color.opacity(contrast == .increased ? 0.32 : 0.2))
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(shape)
            .overlay { if isSelected { shape.strokeBorder(.tint, lineWidth: 2) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(DayName.short[block.day])曜日 \(block.periodLabel) \(block.course.shortName)\(open > 0 ? "、課題\(open)件" : "")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
