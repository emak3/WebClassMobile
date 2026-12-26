import SwiftUI

struct TasksView: View {
    fileprivate enum Filter: String, CaseIterable, Identifiable {
        case open = "未提出", done = "提出済み", past = "期限切れ"
        var id: Self { self }
    }

    @SceneStorage("taskFilter") private var filter = Filter.open

    /// ほかの画面の一覧と同じ左右の余白。システムは幅の広い iPhone で 20pt を使う
    @State private var margin: CGFloat = 16
    /// 横のスクロールで見えている区分
    @State private var shown: Filter?
    /// 先頭より下までスクロールしてある区分
    @State private var scrolled: Set<Filter> = []

    var body: some View {
        NavigationStack {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Filter.allCases) { page in
                        TaskList(filter: page, margin: margin)
                            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { _, isScrolled in
                                if isScrolled { scrolled.insert(page) } else { scrolled.remove(page) }
                            }
                            .containerRelativeFrame(.horizontal)
                            .id(page)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            // 横のスクロールがあると上の帯が常に出るので、ほかの画面と同じく、行が下に入ったときだけ出す
            .scrollEdgeEffectHidden(!scrolled.contains(filter), for: .top)
            .scrollPosition(id: $shown)
            // 前回選んだ区分を復元したときも、その一覧から見せる
            .onAppear { shown = filter }
            .onChange(of: filter) { _, page in if shown != page { withAnimation { shown = page } } }
            .onChange(of: shown) { _, page in if let page { filter = page } }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { margin = $0 >= 414 ? 20 : 16 }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("課題")
            .toolbarTitleDisplayMode(.inlineLarge)
            .safeAreaBar(edge: .top) {
                Picker("表示する課題", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 480)
                .padding(.horizontal, margin)
                .padding(.bottom, 8)
            }
        }
    }
}

/// 1つの区分の課題。左右にスワイプして隣の区分へ移る
private struct TaskList: View {
    @Environment(AppModel.self) private var model
    let filter: TasksView.Filter
    let margin: CGFloat

    private var items: [CourseItem] {
        switch filter {
        case .open: model.tasks.filter { !$0.isDone && !$0.isOverdue() }
        case .done:
            // 受付中のものを締切が近い順に出し、その後に締切が過ぎたものを新しい順に続ける
            model.tasks.filter { $0.isDone && !$0.isOverdue() } + model.tasks.filter { $0.isDone && $0.isOverdue() }.reversed()
        case .past: model.tasks.filter { !$0.isDone && $0.isOverdue() }.reversed()
        }
    }

    /// 締切の日ごとにまとめる
    private var groups: [(day: Date?, items: [CourseItem])] {
        var result: [(day: Date?, items: [CourseItem])] = []
        for item in items {
            let day = item.end.map { Calendar.current.startOfDay(for: $0) }
            if let last = result.indices.last, result[last].day == day { result[last].items.append(item) }
            else { result.append((day, [item])) }
        }
        return result
    }

    var body: some View {
        List {
            StatusSection()
            if let progress = model.syncProgress {
                Section { ProgressView(model.syncMessage, value: progress) }
            }
            ForEach(groups, id: \.day) { group in
                Section {
                    ForEach(group.items) { TaskRow(item: $0, showsDate: false) }
                } header: {
                    header(group.items[0].end)
                }
            }
            if !items.isEmpty {
                Section {} footer: { Text(footer) }
            }
        }
        .headerProminence(.increased)
        // 横に並べた一覧では標準の余白が半分になるので、ほかの画面とそろえる
        .contentMargins(.horizontal, margin, for: .scrollContent)
        .stateOverlay {
            if items.isEmpty, model.syncProgress == nil {
                ContentUnavailableView("\(filter.rawValue)の課題はありません", systemImage: "checkmark.circle",
                                       description: Text(footer))
            }
        }
        .refreshable { model.startSync() }
    }

    private func header(_ end: Date?) -> some View {
        ListHeader(end?.jpDay ?? "締切なし") {
            if let end, filter == .open {
                if end.isUrgent {
                    MarkedText(end.deadlineLabel, symbol: "clock.badge.exclamationmark.fill", color: .red)
                } else {
                    Text(end.deadlineLabel)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var footer: String {
        guard let date = model.snapshot?.lastFullSync else { return "下に引くと、全コースの課題を確認します。" }
        let failed = model.failedCourses > 0 ? "。\(model.failedCourses)件のコースは確認できませんでした。" : ""
        return "\(date.jpDateTime)に更新\(failed)"
    }
}
