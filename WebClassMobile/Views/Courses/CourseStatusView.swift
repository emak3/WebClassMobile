import SwiftUI

/// 全コースの課題を、実施した日、点、合否と一緒に年度ごとに見る
struct CourseStatusView: View {
    private enum Filter: String, CaseIterable, Identifiable {
        case all = "すべて", open = "未完了", done = "完了"
        var id: Self { self }
    }

    @Environment(AppModel.self) private var model
    @State private var filter = Filter.all
    /// 選んだ年度。nil なら一番新しい年度
    @State private var year: Int?
    @State private var lists: [Int: CourseStatusList] = [:]
    @State private var newest: Int?
    @State private var error: String?

    private var list: CourseStatusList? { (year ?? newest).flatMap { lists[$0] } }
    private func courses(_ filter: Filter) -> [(course: CourseStatusList.Course, items: [CourseStatusList.Item])] {
        (list?.courses ?? []).map { course in
            (course, course.items.filter { filter == .all || $0.isDone == (filter == .done) })
        }.filter { !$0.items.isEmpty }
    }

    var body: some View {
        SwipePages(title: "表示する課題", selection: $filter) { page($0) }
            .navigationTitle("実施状況")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let years = newest.flatMap({ lists[$0]?.years }), years.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Picker("年度", selection: Binding { year ?? newest ?? 0 } set: { year = $0 }) {
                            ForEach(years, id: \.self) { Text(verbatim: "\($0)年度").tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                }
            }
            .overlay {
                if list == nil, let error {
                    ContentUnavailableView {
                        Label("表示できません", systemImage: "exclamationmark.triangle")
                    } description: { Text(error) } actions: {
                        if !model.isDemo { Button("もう一度試す") { Task { await load() } } }
                    }
                } else if list == nil {
                    ProgressView("読み込んでいます")
                }
            }
            .task(id: year) { if list == nil { await load() } }
    }

    /// 1つの区分の一覧。左右にスワイプして隣の区分へ移る
    private func page(_ filter: Filter) -> some View {
        let courses = courses(filter)
        return List {
            ForEach(courses, id: \.course.id) { course, items in
                Section(course.name.shortCourseName) { ForEach(items) { StatusRow(item: $0) } }
            }
            if let failed = list?.failed, failed > 0, !courses.isEmpty {
                Section {} footer: { Text("\(failed)件のコースは読み込めませんでした。") }
            }
        }
        .headerProminence(.increased)
        .stateOverlay {
            if list != nil, courses.isEmpty {
                ContentUnavailableView(filter == .all ? "課題はありません" : "\(filter.rawValue)の課題はありません", systemImage: "tray")
            }
        }
        .refreshable { await load() }
    }

    private func load() async {
        guard !model.isDemo else { error = "サンプル表示中は読み込めません。"; return }
        error = nil
        do {
            let found = try await model.client.courseStatus(year: year)
            lists[found.year] = found
            if year == nil { newest = found.year }
        } catch is CancellationError {
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

private struct StatusRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let item: CourseStatusList.Item

    var body: some View {
        RowLayout {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                Group {
                    if let date = item.answeredDate { Text("\(date.jpDateTime)に実施") }
                    if let end = item.endDate { Text("締切 \(end.deadlineDate)") }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
        } detail: {
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                if let score = item.score, !item.answered.isEmpty { Text("\(score.formatted())点").monospacedDigit() }
                Group {
                    switch (item.isPassed, item.isDone) {
                    case (true?, _): MarkedText("合格", symbol: "checkmark.circle.fill", color: .green)
                    case (false?, _): MarkedText("不合格", symbol: "xmark.circle.fill", color: .red)
                    case (_, false?): MarkedText("未実施", symbol: "circle.dashed", color: .secondary)
                    case (_, nil): MarkedText("無記名", symbol: "person.fill.questionmark", color: .secondary)
                    default: EmptyView()
                    }
                }
                .font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
