import SwiftUI

/// WebClass の自動ログインの設定。入力した ID とパスワードでログインできたときだけ保存する
struct WebClassLoginView: View {
    @Environment(AppModel.self) private var model
    @State private var login = WebClassLogin.shared
    @State private var user = ""
    @State private var password = ""
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var confirms = false
    /// 保存したものを、新しい ID とパスワードに入れ替える
    @State private var replaces = false
    @FocusState private var focus: Field?
    private enum Field { case user, password }

    private var usesSSO: Bool { School.shared.usesSSO }
    private var canSubmit: Bool { !user.isEmpty && !password.isEmpty && !isBusy }

    var body: some View {
        Group { if login.isSaved, !replaces { saved } else { form } }
            .navigationTitle("WebClass の自動ログイン")
            .navigationBarTitleDisplayMode(.inline)
    }

    private var saved: some View {
        Form {
            Section {
                LabeledContent("自動ログイン", value: login.problem == nil ? "オン" : "停止中")
                if let problem = login.problem { MarkedText(problem, symbol: "exclamationmark.triangle.fill", color: .red) }
            } footer: { Text("ログインが切れたときに、保存した ID とパスワードでログインし直します。") }
            Section {
                if login.problem != nil { Button("ID とパスワードを入れ直す") { replaces = true } }
                Button("保存した ID とパスワードを削除", role: .destructive) { confirms = true }
                    .confirmationDialog("自動ログインをやめますか?", isPresented: $confirms, titleVisibility: .visible) {
                        Button("削除", role: .destructive) { login.forget() }
                    } message: { Text("ログインが切れると、自分でログインするまで新しい課題などの通知が止まります。") }
            }
        }
    }

    private var form: some View {
        Form {
            Section {
                TextField(usesSSO ? "メールアドレス" : "ユーザー ID", text: $user)
                    .textContentType(.username).keyboardType(usesSSO ? .emailAddress : .asciiCapable)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focus, equals: .user)
                    .submitLabel(.next).onSubmit { focus = .password }
                SecureField("パスワード", text: $password)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .submitLabel(.go).onSubmit { submit() }
            } footer: {
                Text(usesSSO ? "WebClass で使う学校の Microsoft アカウントです。Microsoft のログインページに送ります。" : "\(Site.host) に送ります。")
            }
            if let message = errorMessage ?? login.problem {
                Section { MarkedText(message, symbol: "exclamationmark.triangle.fill", color: .red) }
            }
            Section {} footer: {
                Text("ログインできることを確かめてから、暗号化してこの端末のキーチェーンにだけ保存します。通知の確認に使うため、再起動後に一度ロックを外すと、ロック中もアプリが読み出せます。")
            }
        }
        .tightTop()
        .disabled(isBusy)
        .startBar("ログインして保存", isBusy: isBusy, isEnabled: canSubmit) { submit() }
        .navigationBarBackButtonHidden(isBusy)
        .interactiveDismissDisabled(isBusy)
    }

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                try await login.save(user: user.trimmingCharacters(in: .whitespaces), password: password)
                password = ""
                replaces = false
                if model.auth == .signedOut { model.loginSucceeded() }
            } catch {
                errorMessage = error.localizedDescription
                AccessibilityNotification.Announcement(error.localizedDescription).post()
            }
        }
    }
}

/// ログインの案内から開くとき。設定できたら閉じる
struct WebClassLoginSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WebClassLoginView()
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる", systemImage: "xmark", role: .close) { dismiss() } } }
        }
        .onChange(of: WebClassLogin.shared.isSaved) { _, isSaved in if isSaved { dismiss() } }
    }
}
