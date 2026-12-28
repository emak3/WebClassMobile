import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// レポートの提出。課題を読む → ファイルを選ぶ → 確認する → 送る → 届いたかを確かめる
struct SubmissionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let submission: ReportSubmission

    @State private var file: PickedFile?
    @State private var picksFile = false
    @State private var showsReview = false
    @State private var asksToClose = false
    @State private var preview: URL?
    @State private var pickError: String?

    private var item: CourseItem { submission.item }
    /// 送っていないファイルがあるうちは、確かめずに閉じない
    private var hasDraft: Bool { file != nil && !submission.sent }

    var body: some View {
        ZStack {
            if let quiz = submission.quiz { QuizView(session: quiz) } else { filing }
        }
        .task { await model.submissionOpened(submission) }
        .onDisappear { model.submissionClosed(submission) }
    }

    private var filing: some View {
        NavigationStack {
            content
                .navigationTitle("レポートの提出")
                .navigationSubtitle(item.courseName.shortCourseName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("閉じる", systemImage: "xmark", role: .close) { hasDraft ? (asksToClose = true) : dismiss() }
                            .disabled(submission.isBusy && submission.sent)
                            .confirmationDialog("提出せずに閉じますか?", isPresented: $asksToClose, titleVisibility: .visible) {
                                Button("提出せずに閉じる", role: .destructive) { dismiss() }
                            } message: { Text("選んだファイルは送られません。") }
                    }
                }
                .navigationDestination(isPresented: $showsReview) { review }
        }
        .interactiveDismissDisabled(hasDraft || submission.isBusy)
        .fileImporter(isPresented: $picksFile, allowedContentTypes: contentTypes) { pick($0) }
        .quickLookPreview($preview)
    }

    @ViewBuilder private var content: some View {
        switch submission.phase {
        case .loading where submission.isOpening: intro
        case .loading(let message):
            ProgressView { Text(message).multilineTextAlignment(.center) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))
        case .intro: intro
        case .form, .rejected: form
        case .arrived(let name):
            result("提出できました", "checkmark.circle.fill", .green,
                   "WebClass の回答ページで、ファイルが届いたことを確認しました。\n\(name)")
        case .missing:
            result("提出を確認できません", "exclamationmark.triangle.fill", .red,
                   "送信しましたが、WebClass の回答ページに新しいファイルがありません。まだ提出できていない可能性があります。", recheck: true)
        case .unknown:
            result("届いたか確認できません", "questionmark.circle.fill", .secondary,
                   "送信しましたが、通信などの理由で回答ページを読めませんでした。届いている場合もあるので、送り直す前に確認してください。", recheck: true)
        case .failed(let message):
            ContentUnavailableView {
                Label("提出ページを開けません", systemImage: "exclamationmark.triangle")
            } description: {
                Text("\(message)\nファイルは送っていません。")
            } actions: {
                Button("もう一度試す") { Task { await submission.open() } }.buttonStyle(.glassProminent).tint(.prominent)
                Button("WebClass のページを表示") { model.openInWebClass() }
            }
        case .unsupported:
            ContentUnavailableView {
                Label("アプリでは提出できません", systemImage: "doc.questionmark")
            } description: {
                Text("受付が終わっているか、アプリが対応していない形の課題です。WebClass のページで確認してください。")
            } actions: {
                Button("WebClass のページを表示") { model.openInWebClass() }
            }
        }
    }

    // MARK: 開始前

    private var intro: some View {
        List {
            summary
            if submission.isBusy {
                Section("WebClass の説明") { ProgressView("読み込んでいます").frame(maxWidth: .infinity) }
            } else {
                Section {
                    if submission.note.isEmpty { Text("説明はありません。").foregroundStyle(.secondary) }
                    else { RichText(submission.note) }
                } header: { Text("WebClass の説明") } footer: { Text(submission.skippedInfo ? "WebClass に開始画面がない課題です。開いた時点で、利用した記録が残っています。"
                         : "始めると、WebClass に利用した記録が残ります。") }
            }
        }
        .tightTop()
        .headerProminence(.increased)
        .startBar("課題を開始", isEnabled: !submission.isBusy) { Task { await submission.start() } }
    }

    private var summary: some View {
        Section {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.headline)
                if let end = item.end { DeadlineLine(end: end) }
            }
            ForEach(submission.previous.filter { !$0.id.isEmpty }, id: \.id) { old in
                LabeledContent("提出済みのファイル", value: old.name)
            }
        }
    }

    // MARK: ファイル選択

    private var form: some View {
        List {
            if case .rejected(let message) = submission.phase {
                Section {
                    MarkedText(message, symbol: "exclamationmark.triangle.fill", color: .red)
                } footer: { Text("ファイルはまだ送られていません。") }
            }
            summary
            if let page = submission.page {
                Section {
                    if !page.note.isEmpty { RichText(page.note) }
                    ForEach(page.media, id: \.self) { QuizMediaView(client: submission.client, media: $0) }
                    if page.note.isEmpty && page.media.isEmpty || page.hasMedia {
                        Text(page.hasMedia ? "課題文に、アプリで表示できない部分が含まれています。WebClass で確認してください。"
                             : "課題文はありません。").foregroundStyle(.secondary)
                    }
                } header: { Text("課題") }

                Section {
                    if let file {
                        Button { preview = file.url } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(file.name).foregroundStyle(Color.primary)
                                    Text(file.sizeText).font(.subheadline).foregroundStyle(Color.secondary)
                                }
                            } icon: { OpticalSymbol("doc") }
                        }
                        .accessibilityHint("中身を表示します")
                        if let problem = file.problem(for: page) {
                            MarkedText(problem, symbol: "exclamationmark.triangle.fill", color: .red).font(.subheadline)
                        }
                        Button("別のファイルを選ぶ") { picksFile = true }
                    } else {
                        Button("ファイルを選ぶ", systemImage: "folder") { picksFile = true }
                    }
                    if let pickError {
                        MarkedText(pickError, symbol: "exclamationmark.triangle.fill", color: .red).font(.subheadline)
                    }
                } header: { Text("提出するファイル") } footer: { Text(page.tips.joined(separator: "\n")) }
            }
        }
        .tightTop()
        .headerProminence(.increased)
        .opensWebClassLinks()
        .startBar("提出内容を確認", isEnabled: isReady) { showsReview = true }
    }

    private var isReady: Bool {
        guard let file, let page = submission.page else { return false }
        return file.problem(for: page) == nil
    }

    private var contentTypes: [UTType] {
        guard let allowed = submission.page?.allowedExtensions else { return [.item] }
        let types = allowed.compactMap { UTType(filenameExtension: $0) }
        return types.isEmpty ? [.item] : types
    }

    private func pick(_ result: Result<URL, Error>) {
        do {
            file = try PickedFile(copying: result.get())
            pickError = nil
        } catch {
            pickError = "ファイルを読み込めませんでした。\(error.localizedDescription)"
        }
    }

    // MARK: 確認

    private var review: some View {
        List {
            if let file {
                Section {
                    LabeledContent("コース", value: item.courseName.shortCourseName)
                    LabeledContent("課題", value: item.title)
                    if let end = item.end { LabeledContent("締切", value: end.deadlineDate) }
                }
                Section {
                    LabeledContent("ファイル", value: file.name)
                    LabeledContent("大きさ", value: file.sizeText)
                    Button("中身を見る") { preview = file.url }
                }
                if submission.page?.overwrites == true {
                    Section {
                        MarkedText("前に提出したファイルは、このファイルに置き換わります。元には戻せません。",
                                   symbol: "exclamationmark.triangle.fill", color: .red)
                    }
                }
            }
        }
        .tightTop()
        .headerProminence(.increased)
        .navigationTitle("提出内容の確認")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) {
            Button {
                guard let file else { return }
                showsReview = false
                Task { await submission.send(file) }
            } label: { Text("提出する").frame(maxWidth: .infinity) }
                .buttonStyle(.glassProminent).tint(.prominent)
                .controlSize(.extraLarge)
                .frame(maxWidth: 480)
                .listMargin()
                .padding(.bottom, 8)
        }
    }

    // MARK: 結果

    private func result(_ title: String, _ symbol: String, _ color: Color, _ message: String, recheck: Bool = false) -> some View {
        ContentUnavailableView {
            Label { Text(title) } icon: { OpticalSymbol(symbol).foregroundStyle(color) }
        } description: {
            Text(message)
        } actions: {
            if recheck {
                Button("もう一度確認") { Task { await submission.confirm() } }.buttonStyle(.glassProminent).tint(.prominent)
                Button("WebClass のページを表示") { model.openInWebClass() }
            } else {
                Button("完了") { dismiss() }.buttonStyle(.glassProminent).tint(.prominent)
            }
        }
    }
}
