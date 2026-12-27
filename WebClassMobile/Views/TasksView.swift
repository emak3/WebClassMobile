import SwiftUI

struct TasksView: View {
    fileprivate enum Filter: String, CaseIterable, Identifiable {
        case open = "未提出", done = "提出済み", past = "期限切れ"
        var id: Self { self }
    }

    @SceneStorage("taskFilter") private var filter = Filter.open

    var body: some View {
        NavigationStack {
            SwipePages(title: "表示する課題", selection: $filter) { TaskList(filter: $0) }
                .navigationTitle("課題")
                .toolbarTitleDisplayMode(.inlineLarge)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink { CourseStatusView() } label: { Label("実施状況", systemImage: "list.bullet.clipboard") }
                    }
                }
        }
    }
}

/// 1つの区分の課題。左右にスワイプして隣の区分へ移る
private struct TaskList: View {
    @Environment(AppModel.self) private var model
    let filter: TasksView.Filter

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
            if filter == .open { NotificationOffer() }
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
