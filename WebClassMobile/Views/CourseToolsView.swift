import SwiftUI

/// コースの、教材以外の機能の一覧
struct CourseToolsView: View {
    @Environment(AppModel.self) private var model
    let course: Course

    var body: some View {
        List {
            Section("学習の記録") {
                link("成績", "chart.bar", .scores)
                link("提出したレポート", "tray.full", .reports)
                link("ノート", "note.text", .note)
                link("出席", "person.crop.circle.badge.checkmark", .attendance)
            }
            Section("連絡") {
                link("お知らせ", "bell", .notices)
                link("タイムライン", "text.bubble", .timeline)
                NavigationLink(value: MessagesRoute(course: course)) { Label("メッセージ", optical: "envelope") }
            }
            Section("コース") {
                link("開講情報", "info.circle", .info)
                link("アクセスログ", "clock.arrow.circlepath", .accessLog)
            }
            Section("そのほか") {
                web("出題分野ごとの成績", "chart.pie", "course.php/\(course.id)/area-score")
                web("テスト結果", "checklist", "reslt_frame.php")
                web("SCORM の成績一覧", "play.rectangle", "course.php/\(course.id)/#scorm-report")
                web("学習カルテ", "person.text.rectangle", "course.php/\(course.id)/#carte")
            }
        }
        .headerProminence(.increased)
        .navigationTitle("成績、出席、連絡")
        .navigationSubtitle(course.shortName)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func link(_ title: String, _ symbol: String, _ kind: CourseTool.Kind) -> some View {
        NavigationLink(value: CourseTool(course: course, kind: kind, title: title)) { Label(title, optical: symbol) }
    }
    /// WebClass のページを読み取って、シートで表示する
    private func web(_ title: String, _ symbol: String, _ path: String) -> some View {
        Button { model.open(.tool(title, path, in: course)) } label: {
            Label { Text(title).foregroundStyle(Color.primary) } icon: { OpticalSymbol(symbol) }
        }
    }
}

struct CourseTools: Hashable { let course: Course }

struct CourseTool: Hashable {
    enum Kind: Hashable { case scores, reports, note, attendance, notices, timeline, info, accessLog }
    let course: Course
    let kind: Kind
    let title: String
}

struct CourseToolView: View {
    let tool: CourseTool

    var body: some View {
        Group {
            switch tool.kind {
            case .scores: ScoresView(course: tool.course)
            case .reports: ReportsView(course: tool.course)
            case .note: NoteView(course: tool.course)
            case .attendance: CourseAttendanceView(tool: tool)
            case .accessLog: PlainPageView(tool: tool, page: "access-log")
            case .notices: CourseNoticesView(course: tool.course)
            case .timeline: CourseTimelineView(course: tool.course)
            case .info: InfoView(course: tool.course)
            }
        }
        .navigationTitle(tool.title)
        .navigationSubtitle(tool.course.shortName)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 裏で読んだ内容を、読み込み中・失敗・空の表示も含めて一覧にする
struct Loaded<Value, Content: View>: View {
    @Environment(AppModel.self) private var model
    let empty: String
    let isEmpty: (Value) -> Bool
    let load: (WebClassClient) async throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var value: Value?
    @State private var error: String?

    var body: some View {
        List { if let value, !isEmpty(value) { content(value) } }
            .tightTop()
            .headerProminence(.increased)
            .stateOverlay {
                if let value {
                    if isEmpty(value) { ContentUnavailableView(empty, systemImage: "tray") }
                } else if let error {
                    ContentUnavailableView {
                        Label("表示できません", systemImage: "exclamationmark.triangle")
                    } description: { Text(error) } actions: {
                        if !model.isDemo { Button("もう一度試す") { Task { await reload() } } }
                    }
                } else {
                    ProgressView("読み込んでいます")
                }
            }
            .refreshable { await reload() }
            .task { if value == nil { await reload() } }
    }

    private func reload() async {
        guard !model.isDemo else { error = "サンプル表示中は読み込めません。"; return }
        do {
            value = try await load(model.client)
            error = nil
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }
}

private struct ScoresView: View {
    let course: Course

    var body: some View {
        Loaded(empty: "成績はまだありません", isEmpty: { !$0.contains { $0.kind == "item" } }) { try await $0.scores(course: course.id) } content: { rows in
            ForEach(Array(groups(rows).enumerated()), id: \.offset) { index, group in
                Section {
                    ForEach(Array(group.rows.enumerated()), id: \.offset) { _, row in
                        RowLayout { Text(row.title).fontWeight(row.kind == "foot" ? .semibold : .regular) } detail: {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(score(row.score)).monospacedDigit()
                                    .foregroundStyle(row.score.contains(/\d/) && !row.score.contains("*") ? .primary : .secondary)
                                if !row.average.isEmpty { Text("平均 \(row.average)").font(.subheadline).monospacedDigit().foregroundStyle(.secondary) }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: { if !group.title.isEmpty { Text(group.title) } } footer: {
                    if index == groups(rows).count - 1 {
                        Text("得点は最大得点です。未採点は 0 点として合計しています。")
                    }
                }
            }
        }
    }

    private func groups(_ rows: [ScoreRow]) -> [(title: String, rows: [ScoreRow])] {
        rows.reduce(into: []) { result, row in
            if row.kind == "head" { result.append((row.title, [])) }
            else if row.kind == "foot" { result.append(("", [row])) }
            else if result.isEmpty { result.append(("", [row])) }
            else { result[result.count - 1].rows.append(row) }
        }
    }

    /// 「*[0]」は、採点待ちの可能性がある 0 点
    private func score(_ text: String) -> String {
        switch text {
        case "": "—"
        case "未": "未実施"
        case "*[0]", "* [0]": "採点待ちか 0 点"
        default: text
        }
    }
}

private struct ReportsView: View {
    let course: Course

    var body: some View {
        Loaded(empty: "提出したレポートはありません", isEmpty: \.isEmpty) { try await $0.submittedReports(course: course.id) } content: { reports in
            Section {
                ForEach(Array(reports.enumerated()), id: \.offset) { _, report in
                    NavigationLink { ReportView(course: course, report: report) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(report.title)
                            Text(report.date).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                            report.mark.font(.subheadline)
                            if !report.comment.isEmpty || !report.returned.isEmpty {
                                MarkedText(report.comment.isEmpty ? "添削されたファイルあり" : "先生のコメントあり", symbol: "text.bubble", color: .secondary).font(.subheadline)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

private extension SubmittedReport {
    var mark: MarkedText {
        switch result {
        case "未", "": MarkedText("採点待ち", symbol: "clock", color: .secondary)
        case "×": MarkedText("不合格 \(points)点", symbol: "xmark.circle.fill", color: .orange)
        case "○", "〇": MarkedText("採点済み \(points)点", symbol: "checkmark.circle.fill", color: .green)
        default: MarkedText("\(result) \(points)点", symbol: "checkmark.circle", color: .secondary)
        }
    }
}

/// 提出したレポート1件。先に採点とコメントを、その後に提出した内容を見せる
private struct ReportView: View {
    let course: Course
    let report: SubmittedReport
    @State private var file: Attachment?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(report.title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    FactLine(["問\(report.question)", report.date])
                    report.mark
                }
            }
            if !report.comment.isEmpty { Section("先生のコメント") { Text([TextRun(text: report.comment, href: nil)].linked).textSelection(.enabled) } }
            if !report.returned.isEmpty { Section("添削されたファイル") { ForEach(report.returned, content: button) } }
            if !report.files.isEmpty { Section("提出したファイル") { ForEach(report.files, content: button) } }
            if !report.text.isEmpty { Section("提出した文章") { Text(report.text).textSelection(.enabled) } }
        }
        .tightTop()
        .headerProminence(.increased)
        .navigationTitle("提出したレポート")
        .navigationSubtitle(course.shortName)
        .navigationBarTitleDisplayMode(.inline)
        .opensWebClassLinks()
        .sheet(item: $file) { FileSheet(file: $0, web: .tool("マイレポート", "course.php/\(course.id)/my-reports", in: course)) }
    }

    private func button(_ target: Attachment) -> some View {
        Button { file = target } label: { Label { Text(target.name).foregroundStyle(Color.primary) } icon: { OpticalSymbol("doc") } }
    }
}

/// アクセスログのように、表をそのまま見せるページ
private struct PlainPageView: View {
    let tool: CourseTool
    let page: String

    var body: some View {
        Loaded(empty: "記録はありません", isEmpty: \.isEmpty) {
            try await $0.plainPage(course: tool.course.id, page)
        } content: { PlainPageContent(tool: tool, page: page, content: $0) }
    }
}

struct PlainPageContent: View {
    @Environment(AppModel.self) private var model
    let tool: CourseTool
    let page: String
    let content: PlainPage

    var body: some View {
        Group {
            if content.hasForm {
                Section { Button("WebClass のページを表示") { model.open(.tool(tool.title, "course.php/\(tool.course.id)/\(page)", in: tool.course)) } }
            }
            if !content.message.isEmpty { Section { Text(content.message) } }
            ForEach(Array(content.tables.enumerated()), id: \.offset) { _, table in
                Section {
                    ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                        PlainRow(head: table.head, cells: row)
                    }
                }
            }
        }
    }
}

/// 表の1行。最初の列を題名にし、残りの列は控えめに並べる
private struct PlainRow: View {
    let head: [String]
    let cells: [String]

    var body: some View {
        let shown = cells.enumerated().filter { !$0.element.isEmpty }
        VStack(alignment: .leading, spacing: 4) {
            ForEach(shown, id: \.offset) { index, cell in
                let name = index < head.count ? head[index] : ""
                if name.isEmpty || index == shown.first?.offset && cell.contains(/\p{L}/) {
                    Text(cell)
                } else {
                    RowLayout { Text(name).foregroundStyle(.secondary) } detail: { Text(cell).monospacedDigit().multilineTextAlignment(.trailing) }
                        .font(.subheadline)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CourseNoticesView: View {
    let course: Course
    var body: some View {
        Loaded(empty: "お知らせはありません", isEmpty: \.notices.isEmpty) { try await $0.courseNotices(course.id) } content: { list in
            ForEach(list.notices) { NoticeRow(notice: $0) }
        }
    }
}

private struct InfoView: View {
    let course: Course
    @State private var composes: ComposeRequest?

    var body: some View {
        Loaded(empty: "開講情報はありません", isEmpty: { $0.entries.isEmpty && $0.teachers.isEmpty }) { try await $0.info(course: course.id) } content: { info in
            Section { ForEach(info.entries, id: \.self) { LabeledContent($0.name, value: $0.value) } }
            if !info.teachers.isEmpty {
                Section {
                    ForEach(info.teachers) { teacher in
                        Button { composes = ComposeRequest(course: course, to: [teacher]) } label: {
                            Label { Text(teacher.name).foregroundStyle(Color.primary) } icon: { OpticalSymbol("envelope") }
                        }
                        .accessibilityHint("メッセージを書きます")
                    }
                } header: { Text("コースの先生") }
            }
        }
        .sheet(item: $composes) { ComposeView(request: $0) {} }
    }
}

/// コースごとのノート。WebClass に保存し、ほかの端末からも読める
private struct NoteView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let course: Course
    @State private var saved: String?
    @State private var text = ""
    @State private var error: String?
    @State private var problem: String?
    @State private var isSaving = false
    @State private var asksToLeave = false
    /// 別の場所で書き換えられていた内容
    @State private var newer: String?

    private static let limit = 50_000
    private var isDirty: Bool { saved != nil && text != saved }

    var body: some View {
        Group {
            if saved != nil {
                TextEditor(text: $text)
                    .padding(.horizontal, 12)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("このコースのメモを書けます").foregroundStyle(.tertiary).padding(.horizontal, 17).padding(.top, 8)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            } else if let error {
                ContentUnavailableView {
                    Label("ノートを表示できません", systemImage: "note.text")
                } description: { Text(error) } actions: {
                    if !model.isDemo { Button("もう一度試す") { Task { await load() } } }
                }
            } else {
                ProgressView("読み込んでいます")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationBarBackButtonHidden(isDirty || isSaving)
        .toolbar {
            if isDirty || isSaving {
                ToolbarItem(placement: .topBarLeading) {
                    Button("戻る", systemImage: "chevron.backward") { asksToLeave = true }
                        .disabled(isSaving)
                        .confirmationDialog("変更を保存しますか?", isPresented: $asksToLeave, titleVisibility: .visible) {
                            Button("保存") { Task { if await save() { dismiss() } } }
                            Button("保存しない", role: .destructive) { dismiss() }
                        }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button { Task { await save() } } label: { if isSaving { ProgressView() } else { Text("保存") } }
                    .disabled(!isDirty || isSaving)
            }
        }
        .alert("保存できませんでした", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
        .alert("ノートが別の場所で変更されています", isPresented: Binding(get: { newer != nil }, set: { if !$0 { newer = nil } })) {
            Button("両方を残す") { if let newer { (saved, text) = (newer, newer + "\n\n" + text) } }
            Button("キャンセル", role: .cancel) {}
        } message: { Text("「両方を残す」を選ぶと、WebClass の内容の後ろに、ここで書いた内容を付け足します。まだ保存はされません。") }
        .task { if saved == nil { await load() } }
    }

    private func load() async {
        guard !model.isDemo else { error = "サンプル表示中はノートを使えません。"; return }
        do {
            let note = try await model.client.note(course: course.id)
            (saved, text, error) = (note, note, nil)
        } catch is CancellationError {
        } catch { self.error = error.localizedDescription }
    }

    @discardableResult private func save() async -> Bool {
        guard let original = saved else { return false }
        guard text.utf8.count <= Self.limit else { problem = "ノートは約 50KB までです。文字を減らしてください。"; return false }
        isSaving = true
        defer { isSaving = false }
        let sent = text
        do {
            let result = try await model.client.saveNote(course: course.id, original: original, text: sent)
            switch result.state {
            case "saved": saved = sent; return true
            case "changed": newer = result.text
            default: problem = "WebClass に保存されたことを確認できませんでした。通信環境を確かめて、もう一度お試しください。"
            }
        } catch { problem = error.localizedDescription }
        return false
    }
}
