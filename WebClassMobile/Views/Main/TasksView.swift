import SwiftUI

struct TasksView: View {
    @SceneStorage("taskFilter") private var filter = TaskFilter.open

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
    let filter: TaskFilter

    private var items: [CourseItem] { filter.items(in: model.tasks) }

    var body: some View {
        List {
            let items = items
            StatusSection()
            if filter == .open { NotificationOffer() }
            if let progress = model.syncProgress {
                Section { ProgressView(model.syncMessage, value: progress) }
            }
            ForEach(TaskGroup.make(items)) { group in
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
        ListHeader(end?.deadlineDay.jpDay ?? "締切なし") {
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
