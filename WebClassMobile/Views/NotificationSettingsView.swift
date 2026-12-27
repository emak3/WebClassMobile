import SwiftUI

struct NotificationSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var notifier = Notifier.shared
    private let login = WebClassLogin.shared

    private var isOn: Binding<Bool> {
        Binding { notifier.settings.isOn && !notifier.isDenied } set: { on in
            if on { Task { await notifier.turnOn(model) } } else { change { $0.isOn = false } }
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("通知", isOn: isOn).disabled(notifier.isDenied)
                if notifier.isDenied {
                    Button("iPhone の設定を開く") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            } footer: {
                if notifier.isDenied { Text("このアプリの通知は、iPhone の設定でオフになっています。") }
            }
            if isOn.wrappedValue {
                Section {
                    ForEach(Notifier.leads, id: \.seconds) { lead in
                        Toggle(lead.name, isOn: Binding { notifier.settings.leads.contains(lead.seconds) } set: { on in
                            change { if on { $0.leads.insert(lead.seconds) } else { $0.leads.remove(lead.seconds) } }
                        })
                    }
                } header: { Text("課題の締切") } footer: { Text("提出を確認できた課題は通知しません。") }
                Section {
                    toggle("課題と資料", \.newItems)
                    toggle("お知らせ", \.notices)
                    toggle("メッセージ", \.messages)
                    toggle("採点", \.grades)
                } header: { Text("新しく届いたもの") } footer: {
                    Text(Signal.isAvailable ? "アプリを閉じている間に、30分ほどの間隔で WebClass を確認します。iPhone の状態によっては遅れることがあります。アプリを上にスワイプして終了すると、次に開くまで止まります。"
                         : "アプリを閉じている間に、WebClass をときどき確認します。確認する時刻は iPhone が決めるため、すぐには届かないことがあります。")
                }
                if notifier.settings.watches {
                    Section {
                        LabeledContent("前回の確認", value: notifier.checkedAt?.jpDateTime ?? "まだありません")
                        NavigationLink { WebClassLoginView() } label: {
                            LabeledContent("自動ログイン", value: !login.isSaved ? "オフ" : login.problem == nil ? "オン" : "停止中")
                        }
                        if !Signal.isAvailable { NavigationLink("確認の回数を増やす") { AutomationGuideView() } }
                    } header: { Text("裏での確認") } footer: {
                        if !login.isSaved { Text("オンにすると、WebClass のログインが切れても確認を続けられます。") }
                    }
                }
            }
        }
        .headerProminence(.increased)
        .navigationTitle("通知")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase) { await notifier.checkPermission() }
    }

    private func toggle(_ title: String, _ path: WritableKeyPath<Notifier.Settings, Bool>) -> some View {
        Toggle(title, isOn: Binding { notifier.settings[keyPath: path] } set: { on in change { $0[keyPath: path] = on } })
    }

    private func change(_ edit: (inout Notifier.Settings) -> Void) {
        var next = notifier.settings
        edit(&next)
        notifier.change(next, model)
    }
}

/// 課題の画面で一度だけ出す、締切の通知の案内
struct NotificationOffer: View {
    @Environment(AppModel.self) private var model
    @AppStorage("answeredNotificationOffer") private var isAnswered = false
    @State private var notifier = Notifier.shared

    var body: some View {
        if !isAnswered, !model.isDemo, !notifier.settings.isOn, !model.openTasks.isEmpty {
            Section {
                Button("締切の前に通知を受け取る", systemImage: "bell") {
                    Task { await notifier.turnOn(model); isAnswered = true }
                }
                Button("今はしない") { withAnimation { isAnswered = true } }.foregroundStyle(.secondary)
            } footer: { Text("設定の「通知」で、いつでも変えられます。") }
        }
    }
}
