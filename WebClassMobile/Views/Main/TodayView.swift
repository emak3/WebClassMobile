import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Binding var tab: AppTab
    @State private var showsSettings = false
    @State private var path = NavigationPath()

    /// 今日に授業がなければ、次に授業がある曜日を出す
    private var classes: (day: Int, slots: [Slot]) {
        let all = model.currentSlots.filter { $0.day < 5 }
        for offset in 0..<7 {
            let day = (DayName.today + offset) % 7
            let slots = all.filter { $0.day == day }.sorted { $0.periodOrder < $1.periodOrder }
            if !slots.isEmpty { return (day, slots) }
        }
        return (DayName.today, [])
    }

    private func date(of day: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: (day - DayName.today + 7) % 7, to: .now) ?? .now
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                StatusSection()

                let classes = classes
                Section {
                    if classes.slots.isEmpty {
                        Text("この学期の授業はありません").foregroundStyle(.secondary)
                    }
                    ForEach(classes.slots) { ClassRow(slot: $0) }
                } header: {
                    ListHeader(classes.day == DayName.today ? "今日の授業" : "次の授業") { Text(date(of: classes.day).jpDay) }
                }

                Section {
                    let tasks = model.openTasks.prefix(3)
                    if tasks.isEmpty {
                        Text(model.syncProgress == nil ? "受付中の課題はありません" : "課題を確認しています")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(tasks) { TaskRow(item: $0) }
                } header: {
                    ListHeader("締切が近い課題") {
                        if model.openTasks.count > 3 {
                            Button("すべて表示") { tab = .tasks }
                                .accessibilityLabel("すべての課題を表示、\(model.openTasks.count)件")
                        }
                    }
                }

                Section {
                    let notices = model.home?.notices ?? []
                    if notices.isEmpty { Text("新しいお知らせはありません").foregroundStyle(.secondary) }
                    ForEach(notices.prefix(3)) { NoticeRow(notice: $0) }
                } header: {
                    ListHeader("お知らせ") {
                        Button("すべて表示") { path.append(AllNotices()) }.accessibilityLabel("すべてのお知らせを表示")
                    }
                }
            }
            .headerProminence(.increased)
            .navigationTitle("今日")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // Label だとバッジの「1項目」が読み上げの値として優先されるため、画像だけを渡す
                    Button { path.append(MessagesRoute()) } label: { Image(systemName: "envelope") }
                        .accessibilityLabel("メッセージ")
                        .badge(model.unreadMessages)
                        .accessibilityValue(model.unreadMessages > 0 ? "未読\(model.unreadMessages)件" : "")
                        // ツールバーのバッジは数が変わっても描き直されないので、ボタンごと作り直す
                        .id(model.unreadMessages)
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("設定", systemImage: "gearshape") { showsSettings = true }
                }
            }
            .refreshable {
                await model.refreshHome()
                await model.refreshUnread()
            }
            .sheet(isPresented: $showsSettings) { SettingsView() }
            .courseDestination()
        }
        // アプリや「今日」に戻るたびに読み直す
        .task(id: scenePhase) { if scenePhase == .active { await model.todayOpened() } }
        .onChange(of: AppRouter.shared.today, initial: true) { _, route in
            guard let route else { return }
            path = NavigationPath()
            switch route {
            case .notice(let notice): path.append(notice)
            case .messages: path.append(MessagesRoute())
            }
            AppRouter.shared.today = nil
        }
    }
}
