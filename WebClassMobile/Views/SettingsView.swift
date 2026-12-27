import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(GakumuModel.self) private var gakumu
    @Environment(\.dismiss) private var dismiss
    @State private var confirms = false
    @State private var confirmsForget = false
    @State private var icon = AppIcon.current

    var body: some View {
        NavigationStack {
            Form {
                Section("アカウント") {
                    if model.isDemo {
                        LabeledContent("表示中", value: "サンプルデータ")
                    } else {
                        LabeledContent("WebClass", value: model.auth == .signedIn ? "ログイン中" : model.auth == .checking ? "確認中" : "未ログイン")
                        LabeledContent("学務システム", value: gakumu.auth == .signedIn ? "ログイン中" : "未ログイン")
                    }
                }
                if !model.isDemo {
                    Section {
                        NavigationLink { SchoolScreen() } label: { LabeledContent("学校の接続先", value: School.shared.webClass?.host() ?? "未設定") }
                        if School.shared.webClass != nil {
                            NavigationLink { WebClassLoginView() } label: {
                                LabeledContent("WebClass の自動ログイン", value: !WebClassLogin.shared.isSaved ? "オフ" : WebClassLogin.shared.problem == nil ? "オン" : "停止中")
                            }
                        }
                    }
                    Section {
                        if gakumu.savesLogin {
                            Button("保存した ID とパスワードを削除", role: .destructive) { confirmsForget = true }
                                .confirmationDialog("自動ログインをやめますか?", isPresented: $confirmsForget, titleVisibility: .visible) {
                                    Button("削除", role: .destructive) { gakumu.forgetLogin() }
                                } message: { Text("次からは、学務システムを使うときに ID とパスワードの入力が必要です。") }
                        } else {
                            LabeledContent("自動ログイン", value: "オフ")
                        }
                    } header: { Text("学務システムの自動ログイン") } footer: {
                        Text(gakumu.savesLogin ? "ID とパスワードは暗号化して、この端末のキーチェーンにだけ保存しています。"
                             : "ログインするときに「次から自動でログイン」をオンにすると使えます。")
                    }
                }
                Section {
                    Button(model.isDemo ? "サンプルを終了" : "ログアウト", role: .destructive) { confirms = true }
                        .confirmationDialog(model.isDemo ? "サンプルを終了しますか?" : "ログアウトしますか?",
                                            isPresented: $confirms, titleVisibility: .visible) {
                            Button(model.isDemo ? "終了" : "ログアウト", role: .destructive) {
                                dismiss()
                                Task {
                                    await gakumu.signOut()
                                    await model.signOut()
                                }
                            }
                        }
                } footer: {
                    Text("WebClass と学務システムからログアウトし、保存した ID とパスワードを含めて、この端末の内容をすべて消去します。")
                }
                Section {
                    if !model.isDemo {
                        NavigationLink { NotificationSettingsView() } label: { LabeledContent("通知", value: Notifier.shared.settings.isOn ? "オン" : "オフ") }
                    }
                    if UIApplication.shared.supportsAlternateIcons {
                        NavigationLink { AppIconView(icon: $icon) } label: {
                            LabeledContent("アプリアイコン") {
                                Image(icon.preview).resizable().frame(width: 26, height: 26).accessibilityLabel(icon.name)
                            }
                        }
                    }
                    NavigationLink("Siri とショートカット") { SiriGuideView() }
                }
                if !model.isDemo {
                    Section {
                        NavigationLink("参加可能なコース") { OpenCoursesView { web($0, $1) } }
                        NavigationLink("アカウント情報") { AccountView() }
                        NavigationLink("WebClass のマニュアル") { ManualView() }
                        Link("WebClass のよくある質問", destination: URL(string: "https://datapacific.zohodesk.com/portal/ja/kb/webclass-faq")!)
                    } header: { Text("WebClass") }
                }
                Section {
                    LabeledContent("バージョン", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                } header: { Text("このアプリについて") } footer: {
                    Text("このアプリは非公式です。課題の一覧には漏れや誤りの可能性があります。大切な締切は WebClass でも確認してください。")
                }
            }
            .headerProminence(.increased)
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("閉じる", systemImage: "xmark", role: .close) { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func web(_ title: String, _ url: URL) {
        dismiss()
        // シートが閉じ終わってから全画面を開く
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            model.open(WebTarget(title: title, url: url))
        }
    }
}
