import SwiftUI

/// 学校の WebClass と学務システムのアドレスを入力する画面
struct SchoolForm: View {
    @Environment(AppModel.self) private var model
    @Environment(GakumuModel.self) private var gakumu
    /// 保存できたとき
    let onSave: () -> Void
    @State private var webClass = School.shared.webClass?.absoluteString ?? ""
    @State private var gakumuAddress = School.shared.gakumu?.absoluteString ?? ""
    @State private var usesSSO = School.shared.usesSSO
    @State private var confirms = false
    @State private var isBusy = false
    @FocusState private var focus: Field?
    private enum Field { case webClass, gakumu }

    private var webClassURL: URL? { School.webClassRoot(webClass) }
    private var gakumuURL: URL? { School.gakumuRoot(gakumuAddress) }
    private var hasGakumu: Bool { !gakumuAddress.trimmingCharacters(in: .whitespaces).isEmpty }
    private var canSave: Bool { webClassURL != nil && (!hasGakumu || gakumuURL != nil) && !isBusy }
    /// 前の学校の内容が残っているので、消してから切り替える
    private var movesWebClass: Bool { model.home != nil && !model.isDemo && webClassURL != School.shared.webClass }
    private var movesGakumu: Bool { (gakumu.hasContent || gakumu.savesLogin) && !gakumu.isDemo && gakumuURL != School.shared.gakumu }

    var body: some View {
        Form {
            Section {
                address("https://", text: $webClass, field: .webClass).accessibilityLabel("WebClass のアドレス")
                Toggle("学校の共通アカウントでログイン", isOn: $usesSSO)
            } header: { Text("WebClass") } footer: {
                note(webClass, webClassURL, "学校の WebClass を Safari で開き、アドレスをコピーして貼り付けます。")
            }
            Section {
                address("https://", text: $gakumuAddress, field: .gakumu).accessibilityLabel("学務システムのアドレス")
            } header: { Text("学務システム(省略可)") } footer: {
                note(gakumuAddress, gakumuURL, "UNIPROVE/AS の学務システムに対応しています。")
            }
        }
        .tightTop()
        .disabled(isBusy)
        .scrollDismissesKeyboard(.interactively)
        .startBar("保存", isBusy: isBusy, isEnabled: canSave) {
            focus = nil
            if movesWebClass || movesGakumu { confirms = true } else { save() }
        }
        .confirmationDialog("接続先を変更しますか?", isPresented: $confirms, titleVisibility: .visible) {
            Button("ログアウトして変更", role: .destructive) { save() }
        } message: { Text("今の学校からログアウトし、この端末に保存した内容を消去します。") }
        .navigationTitle("学校の接続先")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func address(_ prompt: String, text: Binding<String>, field: Field) -> some View {
        TextField(prompt, text: text)
            .keyboardType(.URL).textContentType(.URL)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .focused($focus, equals: field).submitLabel(.done)
    }

    @ViewBuilder private func note(_ text: String, _ url: URL?, _ help: String) -> some View {
        if text.trimmingCharacters(in: .whitespaces).isEmpty || url != nil { Text(help) } else {
            Text("https:// で始まるアドレスを入力してください。").foregroundStyle(.red)
        }
    }

    private func save() {
        guard let webClassURL else { return }
        // ログアウトすると、この画面は先に消えることがある
        let next = (gakumu: hasGakumu ? gakumuURL : nil, usesSSO: usesSSO), leaves = (webClass: movesWebClass, gakumu: movesGakumu)
        isBusy = true
        Task {
            // 前の接続先にログアウトを伝えてから切り替える
            if leaves.webClass || leaves.gakumu { await gakumu.signOut() }
            if leaves.webClass { await model.signOut() }
            School.shared.save(webClass: webClassURL, gakumu: next.gakumu, usesSSO: next.usesSSO)
            gakumu.addressChanged()
            isBusy = false
            onSave()
        }
    }
}

/// 設定から開くとき
struct SchoolScreen: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { SchoolForm { dismiss() } }
}
