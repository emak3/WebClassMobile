import SwiftUI

/// 学務システムの入口
struct GakumuView: View {
    @Environment(GakumuModel.self) private var gakumu
    @State private var path = NavigationPath()
    @State private var opening: GakumuPage?
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var setsAddress = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if gakumu.auth != .signedIn, !gakumu.hasContent {
                    if gakumu.isReconnecting { ProgressView("ログインしています").frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemGroupedBackground)) } else { signedOut }
                } else { menu }
            }
            .navigationTitle("学務")
            .toolbarTitleDisplayMode(.inlineLarge)
            .gakumuDestinations { path.append($0) }
        }
        .sheet(isPresented: $setsAddress) {
            NavigationStack {
                SchoolForm { setsAddress = false }
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる", systemImage: "xmark", role: .close) { setsAddress = false } } }
            }
        }
        .onChange(of: AppRouter.shared.gakumu, initial: true) { _, routes in
            guard let routes else { return }
            path = NavigationPath(routes)
            AppRouter.shared.gakumu = nil
        }
        .alert("開けませんでした", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .task(id: gakumu.session) {
            guard gakumu.hasContent || gakumu.savesLogin || gakumu.auth == .signedIn, !gakumu.isDemo else { return }
            await refresh()
        }
    }

    private var signedOut: some View {
        ContentUnavailableView {
            Label("学務システム", systemImage: "building.columns")
        } description: {
            Text(GakumuSite.isSet ? "WebClass とは別のユーザー ID とパスワードでログインします。" : "使うには、学務システムのアドレスを設定してください。")
        } actions: {
            Button(GakumuSite.isSet ? "ログイン" : "アドレスを設定") { if GakumuSite.isSet { gakumu.showsLogin = true } else { setsAddress = true } }.buttonStyle(.glassProminent).tint(.prominent).controlSize(.large)
        }
        .background(Color(.systemGroupedBackground))
    }

    private var menu: some View {
        List {
            GakumuStatusSection()
            Section("授業と成績") {
                link("出席状況", "person.crop.circle.badge.checkmark", .attendance)
                link("成績", "chart.bar", .grades)
                link("授業予定", "calendar.badge.clock", .week)
                link("シラバス", "book", .syllabus)
            }
            Section("お知らせ") {
                if let notice = gakumu.cache.notice, !notice.title.isEmpty {
                    NavigationLink(value: GakumuRoute.notice) { Text(notice.title) }
                } else {
                    Text(isLoading ? "読み込んでいます" : "お知らせはありません").foregroundStyle(.secondary)
                }
            }
            if !gakumu.isDemo {
                Section {
                    web(.registration, "square.and.pencil")
                    web(.survey, "list.bullet.clipboard")
                    web(.documents, "printer")
                } header: { Text("申請と印刷") }
            }
        }
        .headerProminence(.increased)
        .refreshable { await refresh() }
    }

    private func link(_ title: String, _ symbol: String, _ route: GakumuRoute) -> some View {
        NavigationLink(value: route) { Label(title, optical: symbol) }
    }

    private func web(_ page: GakumuPage, _ symbol: String) -> some View {
        Button {
            Task {
                opening = page
                defer { opening = nil }
                do { try await gakumu.open(page) }
                catch GakumuError.needsLogin { gakumu.showsLogin = true }
                catch { errorMessage = error.localizedDescription }
            }
        } label: {
            HStack {
                Label { Text(page.title).foregroundStyle(Color.primary) } icon: { OpticalSymbol(symbol) }
                Spacer()
                if opening == page { ProgressView() }
            }
            .contentShape(.rect)
        }
        .disabled(opening != nil)
            }

    private func refresh() async {
        isLoading = true
        defer { isLoading = false }
        // ログイン切れは一覧の先頭で、そのほかの失敗は各画面で伝える
        try? await gakumu.refreshNotice()
    }
}

enum GakumuRoute: Hashable {
    case attendance, grades, week, syllabus, notice
    case attendanceCourse(AttendanceCourse)
    case lesson(WeekLesson)
    case syllabusResults(SyllabusQuery)
    case syllabusDetail(LessonKey, String)
}

extension View {
    func gakumuDestinations(open: @escaping (GakumuRoute) -> Void) -> some View {
        navigationDestination(for: GakumuRoute.self) { route in
            switch route {
            case .attendance: AttendanceView()
            case .grades: GradesView()
            case .week: WeekPlanView()
            case .syllabus: SyllabusSearchView(open: open)
            case .notice: GakumuNoticeView()
            case .attendanceCourse(let course): AttendanceCourseView(course: course)
            case .lesson(let lesson): LessonView(lesson: lesson)
            case .syllabusResults(let query): SyllabusResultsView(query: query)
            case .syllabusDetail(let key, let title): SyllabusView(key: key, title: title)
            }
        }
    }
}

/// 前に読んだ内容を見せているときに、一覧の先頭でログインを案内する
struct GakumuStatusSection: View {
    @Environment(GakumuModel.self) private var gakumu
    var updated: Date?
    var error: String?

    var body: some View {
        if gakumu.auth == .signedOut {
            Section {
                Button("ログイン") { gakumu.showsLogin = true }
            } header: {
                Label("ログインが必要です", optical: "person.crop.circle.badge.exclamationmark")
            } footer: {
                Text(updated.map { "\($0.jpDateTime)に取得した内容を表示しています。" } ?? (gakumu.reconnectError == nil ? "学務システムからログアウトしました。" : "自動ログインできませんでした。\n\(gakumu.reconnectError ?? "")"))
            }
        } else if let error {
            Section {} header: { Label("更新できませんでした", optical: "exclamationmark.triangle") } footer: { Text(error) }
        }
    }
}

/// 読み込み中、失敗、ログイン切れの表示をまとめたもの
struct GakumuLoaded<Value, Content: View>: View {
    @Environment(GakumuModel.self) private var gakumu
    let load: (Bool) async throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var value: Value?
    @State private var error: Error?

    var body: some View {
        Group {
            if let value {
                content(value)
            } else {
                List {}.stateOverlay {
                    if let error { GakumuFailure(error: error) { Task { await run(true) } } } else { ProgressView("読み込んでいます") }
                }
            }
        }
        .refreshable { await run(true) }
        .task(id: gakumu.session) { if value == nil { await run(false) } }
    }

    private func run(_ fresh: Bool) async {
        if value == nil { error = nil }
        do { value = try await load(fresh) } catch is CancellationError {} catch { self.error = error }
    }
}

struct GakumuFailure: View {
    @Environment(GakumuModel.self) private var gakumu
    let error: Error
    let retry: () -> Void

    var body: some View {
        if case GakumuError.needsLogin = error {
            ContentUnavailableView {
                Label("ログインが必要です", systemImage: "person.crop.circle.badge.exclamationmark")
            } actions: {
                Button("ログイン") { gakumu.showsLogin = true }.buttonStyle(.glassProminent).tint(.prominent)
            }
        } else {
            ContentUnavailableView {
                Label("表示できませんでした", systemImage: "exclamationmark.triangle")
            } description: { Text(error.localizedDescription) } actions: {
                Button("もう一度試す", action: retry)
            }
        }
    }
}

private struct GakumuNoticeView: View {
    @Environment(GakumuModel.self) private var gakumu

    var body: some View {
        List {
            if let notice = gakumu.cache.notice {
                Text(notice.attributed).textSelection(.enabled)
            }
        }
        .tightTop()
        .navigationTitle("お知らせ")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { try? await gakumu.refreshNotice() }
    }
}

/// 学務システムのログイン。保存を選ぶと、次からは自動でログインする
struct GakumuLoginView: View {
    @Environment(GakumuModel.self) private var gakumu
    @Environment(\.dismiss) private var dismiss
    @State private var user = ""
    @State private var password = ""
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var usesPage = false
    @State private var saves = true
    @State private var failedToSave = false
    @FocusState private var focus: Field?
    private enum Field { case user, password }

    private var canSubmit: Bool { !user.isEmpty && !password.isEmpty && !isBusy }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("ユーザー ID", text: $user)
                        .textContentType(.username).keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focus, equals: .user)
                        .submitLabel(.next).onSubmit { focus = .password }
                    SecureField("パスワード", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go).onSubmit { submit() }
                } footer: {
                    Text("WebClass とは別の ID とパスワードです。\(GakumuSite.host) に送ります。")
                }
                Section {
                    Toggle("次から自動でログイン", isOn: $saves)
                } footer: {
                    Text("ID とパスワードを暗号化して、この端末のキーチェーンにだけ保存します。")
                }
                if errorMessage == nil, let reason = gakumu.reconnectError {
                    Section { MarkedText("自動ログインできませんでした。\n\(reason)", symbol: "exclamationmark.triangle.fill", color: .red) }
                }
                if let errorMessage {
                    Section {
                        MarkedText(errorMessage, symbol: "exclamationmark.triangle.fill", color: .red)
                        Button("学務システムのページでログイン") { focus = nil; usesPage = true }
                    }
                }
            }
            .tightTop()
            .disabled(isBusy)
            .startBar("ログイン", isBusy: isBusy, isEnabled: canSubmit) { submit() }
            .navigationTitle("学務システム")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる", systemImage: "xmark", role: .close) { dismiss() }
                }
            }
            .onAppear { focus = .user }
            .alert("自動ログインを設定できませんでした", isPresented: $failedToSave) {
                Button("OK", role: .cancel) { dismiss() }
            } message: { Text("ログインはできましたが、ID とパスワードをキーチェーンに保存できませんでした。") }
        }
        .interactiveDismissDisabled(isBusy)
        .fullScreenCover(isPresented: $usesPage) {
            GakumuLoginPage(page: .login) {
                usesPage = false
                gakumu.signedInOnPage()
                dismiss()
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        isBusy = true
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                let saved = try await gakumu.signIn(user: user, password: password, saves: saves)
                password = ""
                if saved { dismiss() } else { failedToSave = true }
            } catch is CancellationError {
            } catch {
                errorMessage = error.localizedDescription
                AccessibilityNotification.Announcement(error.localizedDescription).post()
            }
        }
    }
}

/// 学務システムの、期間中だけ中身が変わる手続きのページ
struct GakumuPageScreen: View {
    let page: GakumuPage
    @State private var controller = WebController()

    var body: some View {
        LivePageScreen(title: page.title, subtitle: "学務システム", controller: controller, allowsBack: false) {
            controller.load(GakumuSite.url(page.path))
        }
    }
}

/// アプリの入力欄でログインできないときの、学務システムのログインページ
struct GakumuLoginPage: View {
    @Environment(\.dismiss) private var dismiss
    let page: GakumuPage
    /// ログインが済んでメニューに着いたとき
    var onMenu: (() -> Void)?
    @State private var controller = WebController()

    var body: some View {
        NavigationStack {
            WebStack(controller: controller)
                .ignoresSafeArea(edges: .bottom)
                .modifier(WebContainer(controller: controller))
                .navigationTitle(page.title)
                .navigationSubtitle("学務システム")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("閉じる", systemImage: "xmark", role: .close) { dismiss() }
                    }
                    // 履歴で戻ると手続きの順番が崩れるため、別ウィンドウを閉じるときだけ出す
                    if controller.stack.count > 1 {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("前のページ", systemImage: "chevron.backward") { controller.closeTop() }
                        }
                    }
                }
        }
        .task {
            if let onMenu {
                controller.onFinish = { view in
                    Task {
                        guard view.url?.host() == GakumuSite.host,
                              (try? await view.evaluateJavaScript("!!document.querySelector('form[name^=\"CMA020\"]')")) as? Bool == true else { return }
                        controller.onFinish = nil
                        onMenu()
                    }
                }
            }
            controller.load(GakumuSite.url(page.path))
        }
    }
}
