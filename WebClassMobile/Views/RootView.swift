import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(GakumuModel.self) private var gakumu
    @Environment(\.scenePhase) private var scenePhase
    @SceneStorage("selectedTab") private var tab = AppTab.today
    @State private var leftAt: Date?
    @State private var query = ""
    private let router = AppRouter.shared

    var body: some View {
        @Bindable var model = model
        @Bindable var gakumu = gakumu
        Group {
            if model.home != nil {
                tabs
            } else if model.auth == .signedOut {
                WelcomeView()
            } else {
                ProgressView("時間割を読み込んでいます")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground))
            }
        }
        .fullScreenCover(isPresented: $model.showsLogin) { LoginFlow() }
        .fullScreenCover(item: $model.webTarget) { WebScreen(target: $0) }
        // 回答は長く続く作業なので全画面、ファイルを1つ渡すだけの提出はシートで開く
        .fullScreenCover(item: $model.quiz) { QuizView(session: $0) }
        .fullScreenCover(item: $gakumu.webPage) { GakumuPageScreen(page: $0) }
        .sheet(isPresented: $gakumu.showsLogin) { GakumuLoginView() }
        .sheet(item: $model.submission) { SubmissionView(submission: $0) }
        .alert("開けませんでした", isPresented: Binding(get: { model.errorMessage != nil },
                                              set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
        .onAppear {
            // 確認用に「-tab tasks」のような起動引数で最初のタブを選べる
            if let name = UserDefaults.standard.string(forKey: "tab"), let value = AppTab(rawValue: name) { tab = value }
        }
        .onChange(of: router.tab, initial: true) { _, wanted in
            guard let wanted else { return }
            if let text = router.query { (query, router.query) = (text, nil) }
            tab = wanted
            router.tab = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { leftAt = .now }
            if phase == .active { gakumu.restore() }
            if phase == .active, let left = leftAt {
                leftAt = nil
                if left.timeIntervalSinceNow < -15 * 60, model.auth == .signedIn { Task { await model.refresh() } }
            }
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            Tab("今日", systemImage: "sun.max.fill", value: AppTab.today) { TodayView(tab: $tab) }
            Tab("時間割", systemImage: "calendar", value: AppTab.timetable) { TimetableView() }
            Tab("課題", systemImage: "checklist", value: AppTab.tasks) { TasksView() }
                .badge(model.urgentTasks.count)
            Tab("学務", systemImage: "building.columns.fill", value: AppTab.gakumu) { GakumuView() }
            Tab(value: AppTab.search, role: .search) { SearchView(query: $query) }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.never)
    }
}

enum AppTab: String, Hashable { case today, timetable, tasks, gakumu, search }

struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("WebClass")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 64).padding(.bottom, 12)
                feature("calendar", "時間割", "今日の授業と週の予定をすぐに確認できます。")
                feature("checklist", "課題", "全コースの課題を締切順にまとめます。")
                feature("lock", "安全なログイン", "WebClass には学校のログインページから直接ログインし、そのパスワードは保存しません。")
            }
            .frame(maxWidth: 480, alignment: .leading)
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                Button { model.showsLogin = true } label: { Text("ログイン").frame(maxWidth: .infinity) }
                    .buttonStyle(.glassProminent).tint(.prominent)
                Button { model.enterDemo() } label: { Text("サンプルを見る").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderless)
            }
            .controlSize(.extraLarge)
            .frame(maxWidth: 480)
            .padding(.horizontal, 32)
            .padding(.bottom, 12)
        }
    }

    private func feature(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            OpticalSymbol(symbol).font(.title).foregroundStyle(.tint).frame(width: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
