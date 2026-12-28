import SwiftUI

/// 出題分野ごとの正答率。期間を選んで集計し直せる
struct AreaScoreView: View {
    @Environment(AppModel.self) private var model
    let tool: CourseTool
    @State private var start = Self.yearStart
    @State private var end = Date.now
    @State private var scores: AreaScores?
    @State private var error: String?

    /// 今の年度の4月1日
    private static var yearStart: Date {
        let calendar = Calendar(identifier: .gregorian), now = calendar.dateComponents([.year, .month], from: .now)
        return calendar.date(from: DateComponents(year: now.year! - (now.month! < 4 ? 1 : 0), month: 4, day: 1)) ?? .now
    }

    var body: some View {
        List {
            Section("集計する期間") {
                DatePicker("開始", selection: $start, in: ...end, displayedComponents: .date)
                DatePicker("終了", selection: $end, in: start...Date.now, displayedComponents: .date)
            }
            if let scores, !scores.rows.isEmpty {
                let rows = scores.rows.sorted { ($0.percent ?? 101) < ($1.percent ?? 101) }
                Section {
                    ForEach(rows) { AreaRow(row: $0) }
                } header: { Text("正答率") } footer: { Text("正答率の低い分野から並べています。") }
                if let total = scores.total {
                    Section("合計") {
                        LabeledContent("正答率", value: total.rate)
                        LabeledContent("得点", value: total.total)
                    }
                }
            } else {
                Section("正答率") {
                    if scores != nil { Text("この期間の成績はありません").foregroundStyle(.secondary) }
                    else if let error {
                        Text(error).foregroundStyle(.secondary)
                        if !model.isDemo { Button("もう一度試す") { Task { await load() } } }
                    } else { ProgressView().frame(maxWidth: .infinity) }
                }
            }
        }
        .headerProminence(.increased)
        .refreshable { await load() }
        .task(id: [start, end]) { await load() }
    }

    private func load() async {
        guard !model.isDemo else { error = "サンプル表示中は読み込めません。"; return }
        do {
            // 日付を続けて変えたときは、最後の日付だけを読む
            if scores != nil { try await Task.sleep(for: .milliseconds(400)) }
            let new = try await model.client.areaScores(course: tool.course.id, from: start, to: end)
            guard !Task.isCancelled else { return }
            (scores, error) = (new, nil)
        } catch is CancellationError {
        } catch { if !Task.isCancelled { (scores, self.error) = (nil, error.localizedDescription) } }
    }
}

private struct AreaRow: View {
    let row: AreaScores.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RowLayout { Text(row.name) } detail: { Text(row.rate).monospacedDigit() }
            if let percent = row.percent {
                ProgressView(value: min(max(percent, 0), 100), total: 100).accessibilityHidden(true)
            }
            FactLine(["平均 \(row.average)点", "最低 \(row.lowest)点", "最高 \(row.highest)点"])
        }
        .accessibilityElement(children: .combine)
    }
}

/// 名前を選んで開く、SCORM の成績と学習カルテ
struct ChoiceView: View {
    @Environment(AppModel.self) private var model
    let tool: CourseTool
    var choice: ChoicePage.Choice?

    private var path: String { tool.kind == .scorm ? "scormResultView.php" : "carte.php" }
    private var empty: String { tool.kind == .scorm ? "SCORM の教材はありません" : "利用できるカルテはありません" }

    var body: some View {
        Loaded(empty: choice == nil ? empty : "記録はありません", isEmpty: { $0.page.isEmpty && (choice != nil || $0.choices.isEmpty) }) {
            tool.kind == .scorm ? try await $0.scormScores(course: tool.course.id, choice: choice?.id) : try await $0.carte(course: tool.course.id, choice: choice?.id)
        } content: { found in
            if choice == nil, !found.choices.isEmpty {
                Section { ForEach(found.choices) { item in NavigationLink(item.name) { ChoiceView(tool: tool, choice: item).navigationTitle(item.name) } } }
            }
            PlainPageContent(tool: tool, path: path, content: found.page)
        }
    }
}

/// WebClass のマニュアルと動作環境
struct ManualView: View {
    @State private var file: Attachment?

    var body: some View {
        Loaded(empty: "マニュアルはありません", isEmpty: { $0.files.isEmpty && $0.sections.isEmpty }) { try await $0.manual() } content: { page in
            if !page.files.isEmpty {
                Section { ForEach(page.files) { item in Button(item.name, systemImage: "doc.text") { file = item } } }
            }
            ForEach(page.sections, id: \.self) { section in Section(section.title) { RichText(section.body) } }
        }
        .navigationTitle("WebClass のマニュアル")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $file) { FileSheet(file: $0, web: nil) }
    }
}

/// WebClass に登録されている情報と、Web 版の見た目の設定
struct AccountView: View {
    @Environment(AppModel.self) private var model
    @State private var page: AccountPage?
    @State private var settings: [AccountPage.Setting] = []
    @State private var error: String?
    @State private var isSaving = false

    var body: some View {
        Form {
            if let page {
                Section { ForEach(page.entries, id: \.self) { entry in LabeledContent(entry.name) { Text(entry.value).textSelection(.enabled) } } }
                if !settings.isEmpty {
                    Section {
                        ForEach($settings) { $setting in
                            Picker(setting.name, selection: $setting.value) { ForEach(setting.options) { Text($0.name).tag($0.value) } }
                        }
                    } header: { Text("Web 版の見た目") } footer: { Text("ブラウザで開いた WebClass に使われます。このアプリの見た目は変わりません。") }
                    Section {
                        if let error { MarkedText(error, symbol: "exclamationmark.triangle.fill", color: .red) }
                        Button("変更を保存") { Task { await save() } }.disabled(isSaving || settings == page.settings)
                    }
                }
            }
        }
        .headerProminence(.increased)
        .stateOverlay {
            if page == nil {
                if let error {
                    ContentUnavailableView { Label("表示できません", systemImage: "exclamationmark.triangle") } description: { Text(error) } actions: {
                        Button("もう一度試す") { Task { await load() } }
                    }
                } else { ProgressView("読み込んでいます") }
            }
        }
        .navigationTitle("アカウント情報")
        .navigationBarTitleDisplayMode(.inline)
        .task { if page == nil { await load() } }
    }

    private func load() async {
        error = nil
        do { show(try await model.client.account()) } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    private func show(_ new: AccountPage) { (page, settings) = (new, new.settings) }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        error = nil
        let wanted = settings
        do {
            show(try await model.client.saveAccount(wanted))
            if settings != wanted { error = "WebClass に保存されませんでした。" }
        } catch { self.error = "保存できたか確認できませんでした。\(error.localizedDescription)" }
    }
}

/// 自分で登録できるコース
struct OpenCoursesView: View {
    @Environment(AppModel.self) private var model
    /// 設定のシートを閉じてから WebClass のページを開く
    let showsWeb: (_ title: String, _ url: URL) -> Void
    @State private var year: String?
    @State private var found: OpenCourses?
    @State private var error: String?

    var body: some View {
        List {
            ForEach(found?.groups ?? [], id: \.self) { group in
                Section(group.title) {
                    ForEach(group.courses) { course in
                        Button { if let url = URL(string: course.url) { showsWeb(course.title, url) } } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(course.title)
                                FactLine([course.info, course.memo])
                            }
                        }
                        .foregroundStyle(.primary)
                        .accessibilityHint("WebClass の登録ページを開きます")
                    }
                }
            }
            if found?.groups.isEmpty == false {
                Section {} footer: { Text("コースを選ぶと、WebClass の登録ページが開きます。選んだだけでは登録されません。") }
            }
        }
        .headerProminence(.increased)
        .stateOverlay {
            if let found {
                if found.groups.isEmpty { ContentUnavailableView("参加できるコースはありません", systemImage: "books.vertical") }
            } else if let error {
                ContentUnavailableView { Label("表示できません", systemImage: "exclamationmark.triangle") } description: { Text(error) } actions: {
                    Button("もう一度試す") { Task { await load() } }
                }
            } else { ProgressView("読み込んでいます") }
        }
        .navigationTitle("参加可能なコース")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let years = found?.years, years.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Picker("年度", selection: Binding { year ?? years.first(where: \.selected)?.value ?? "" } set: { year = $0 }) {
                        ForEach(years) { Text($0.label.wholeMatch(of: /\d{4}/) != nil ? "\($0.label)年度" : $0.label == "All" ? "すべて" : $0.label).tag($0.value) }
                    }
                    .pickerStyle(.menu)
                }
            }
        }
        .task(id: year) { await load() }
    }

    private func load() async {
        do { (found, error) = (try await model.client.openCourses(year: year), nil) }
        catch is CancellationError {} catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
