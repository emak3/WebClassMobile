import AVFoundation
import SwiftUI
import WebKit

/// 自習・テスト・アンケート。説明を読む → 答える → 確かめて採点する → 結果を見る
struct QuizView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Bindable var session: QuizSession

    @State private var asksToClose = false
    @State private var asksToGrade = false
    @State private var asksToCheck = false
    @State private var question: PageQuestion?
    /// 入力中の回答欄
    @FocusState private var typing: String?
    @State private var tab = QuizTab.question

    enum QuizTab { case question, answer }

    /// WebClass のページが出した確認
    struct PageQuestion {
        let message: String
        let cancellable: Bool
        let answer: (Bool) -> Void
    }

    private var item: CourseItem { session.item }

    var body: some View {
        Group {
            if session.phase == .player {
                NavigationStack { PlayerView(client: session.client, title: item.title, subtitle: item.courseName.shortCourseName) }
            } else { answering }
        }
        // 次の問題に進んだら、答えが先に目に入らないように問題へ戻す
        .onChange(of: session.page?.page) { tab = .question }
        .interactiveDismissDisabled(session.isAnswering || session.isBusy)
        .alert("WebClass", isPresented: Binding(get: { session.alert != nil }, set: { if !$0 { session.alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(session.alert ?? "") }
        .alert("WebClass からの確認", isPresented: Binding(get: { question != nil }, set: { if !$0 { reply(false) } })) {
            if question?.cancellable == true { Button("キャンセル", role: .cancel) { reply(false) } }
            Button("OK") { reply(true) }
        } message: { Text(question?.message ?? "") }
        .task {
            session.client.asksUser = { message, cancellable in
                await withCheckedContinuation { next in
                    question = PageQuestion(message: message, cancellable: cancellable) { next.resume(returning: $0) }
                }
            }
            await model.quizOpened(session)
        }
        .onDisappear {
            reply(false)
            session.stop()
            session.client.asksUser = nil
            model.quizClosed(session)
        }
    }

    private var answering: some View {
        NavigationStack {
            content
                .navigationTitle(session.isAnswering ? item.title : item.category)
                .navigationSubtitle(item.courseName.shortCourseName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
                .navigationDestination(for: QuizResultLink.self) { PastResultView(session: session, link: $0) }
                .navigationDestination(for: QuizResult.Question.self) { QuizAnswerView(session: session, question: $0) }
        }
    }

    private func reply(_ agreed: Bool) {
        let current = question
        question = nil
        current?.answer(agreed)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("閉じる", systemImage: "xmark", role: .close) { session.isAnswering ? (asksToClose = true) : dismiss() }
                .disabled(session.isBusy && session.started)
                .confirmationDialog("途中で閉じますか?", isPresented: $asksToClose, titleVisibility: .visible) {
                    if session.phase == .question, session.page?.canSave == true {
                        Button("途中保存して閉じる") { Task { await session.move(.save) } }
                    }
                    Button("保存せずに閉じる", role: .destructive) { dismiss() }
                } message: {
                    Text("\(session.page?.isDrill == true ? "答え合わせをした問題までの結果は、WebClass に残ります。" : "まだ提出していません。このページの回答は保存されません。")\(session.hasLimit ? "閉じても制限時間は進みます。" : "")")
                }
        }
        if session.phase == .question, let page = session.page {
            ToolbarItem(placement: .topBarLeading) {
                Menu("その他", systemImage: "ellipsis") {
                    if page.hasNext || page.canCheck, !page.gradeLabel.isEmpty {
                        Button(page.isDrill ? "ここで終えて\(gradeLabel)" : gradeLabel, systemImage: "checkmark") { askToGrade() }
                    }
                    if page.canSave {
                        Button("途中保存して終了", systemImage: "square.and.arrow.down") { Task { await session.move(.save) } }
                    }
                    Button("元のページで答える", systemImage: "globe") { session.showWeb() }
                }
            }
        } else if session.phase == .web, session.prefersWeb {
            ToolbarItem(placement: .topBarLeading) {
                Button("アプリの画面", systemImage: "list.bullet.rectangle") { Task { await session.showNative() } }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch session.phase {
        case .loading where !session.started: intro
        case .loading(let message):
            ProgressView { Text(message) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))
        case .intro: intro
        case .question:
            if let page = session.page {
                Group {
                    if let review = page.review { reviewed(page, review) } else if tab == .answer { QuizSolution(session: session) } else { form(page) }
                }
                .id("\(page.page) \(page.review != nil)")
                .safeAreaBar(edge: .top) { header }
                .safeAreaBar(edge: .bottom) { if typing == nil { controls(page) } else { typingBar(page) } }
            }
        case .player: ProgressView()
        case .web:
            OtherQuiz(session: session)
                .task { await session.watchWeb() }
        case .finished:
            if let result = session.result {
                QuizResultList(result: result, title: item.title)
            } else {
                notice("提出できました", "checkmark.circle.fill", .green,
                       "WebClass に新しい結果があることを確認しました。結果の内容は表示できません。") { Button("完了") { dismiss() }.buttonStyle(.glassProminent).tint(.prominent) }
            }
        case .saved:
            notice("途中保存しました", "square.and.arrow.down", .secondary,
                   "まだ提出していません。続きは、同じ項目をもう一度開いて回答してください。") { Button("完了") { dismiss() }.buttonStyle(.glassProminent).tint(.prominent) }
        case .unknown:
            notice("提出を確認できません", "questionmark.circle.fill", .secondary,
                   session.latest == nil ? "WebClass に結果がまだありません。届いていないか、結果が公開されない設定の可能性があります。"
                   : "今回の回答が WebClass に届いたかを判定できません。最新の結果を開き、今回の回答が載っていれば届いています。") {
                Button("もう一度確認") { Task { await session.confirm() } }.buttonStyle(.glassProminent).tint(.prominent)
                if let latest = session.latest { NavigationLink("最新の結果を見る", value: latest) }
                if let text = session.typedText {
                    Button("入力した回答をコピー") { UIPasteboard.general.string = text }
                }
                Button("WebClass のページを表示") { model.openInWebClass() }
            }
        case .failed(let message):
            notice("問題を開けません", "exclamationmark.triangle", .secondary, message) {
                if !session.started { Button("もう一度試す") { Task { await session.open() } }.buttonStyle(.glassProminent).tint(.prominent) }
                Button("WebClass のページを表示") { model.openInWebClass() }
            }
        case .unsupported:
            notice("アプリでは開けません", "doc.questionmark", .secondary,
                   "受付が終わっているか、パスワードなどの入力が必要な項目です。") {
                Button("WebClass のページを表示") { model.openInWebClass() }
            }
        }
    }

    private func notice(_ title: String, _ symbol: String, _ color: Color, _ message: String,
                        @ViewBuilder actions: () -> some View) -> some View {
        ContentUnavailableView {
            Label { Text(title) } icon: { OpticalSymbol(symbol).foregroundStyle(color) }
        } description: { Text(message) } actions: { actions() }
            .background(Color(.systemGroupedBackground))
    }

    // MARK: 開始前

    private var hasLimitNote: Bool {
        let text = session.note.map(\.text).joined()
        return text.contains("制限時間") || text.contains("時間制限")
    }

    private var intro: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.headline)
                    if let end = item.end { DeadlineLine(end: end) }
                }
            }
            if session.isBusy {
                Section("WebClass の説明") { ProgressView("読み込んでいます").frame(maxWidth: .infinity) }
            } else {
                Section {
                    if session.note.isEmpty { Text("説明はありません。").foregroundStyle(.secondary) }
                    else { RichText(session.note) }
                } header: { Text("WebClass の説明") } footer: {
                    Text(session.skippedInfo ? "WebClass に開始画面がない課題です。開いた時点で、利用した記録が残っています。"
                         : hasLimitNote ? "始めると時間を計ります。時間切れの自動送信は、アプリを開いている間だけ動きます。"
                         : "始めると、WebClass に利用した記録が残ります。")
                }
            }
            if !session.history.isEmpty {
                Section {
                    ForEach(Array(session.history.enumerated()), id: \.element.id) { index, link in
                        NavigationLink(link.title ?? (session.history.count == 1 ? "前回の結果" : "結果 \(index + 1)"), value: link)
                    }
                } header: { Text("これまでの結果") } footer: {
                    Text(session.isReadingAnswers ? "公開されている答えを確認しています。"
                         : !session.hasAnswers ? "WebClass は、この教材の答えをまだ公開していません。"
                         : "答えが公開されています。回答中に「答え」のタブで確認できます。")
                }
            }
        }
        .tightTop()
        .headerProminence(.increased)
        .opensWebClassLinks()
        .startBar("\(item.category.isEmpty ? "回答" : item.category)を開始", isEnabled: !session.isBusy) { Task { await session.start() } }
    }

    // MARK: 問題

    /// 残り時間と、問題と答えの切り替え。答えを見ている間も時間は見えるようにする
    private var header: some View {
        VStack(spacing: 4) {
            if let end = session.endsAt, session.hasLimit || end.timeIntervalSinceNow < 3600 {
                QuizCountdown(end: end, title: session.hasLimit ? "残り" : "締切まで")
            }
            if session.hasAnswers, session.page?.review == nil {
                Picker("表示", selection: $tab) {
                    Text("問題").tag(QuizTab.question)
                    Text("答え").tag(QuizTab.answer)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 480)
                .listMargin().padding(.vertical, 6)
                .onChange(of: tab) { typing = nil }
            }
        }
    }

    private func form(_ page: QuizPage) -> some View {
        List {
            Section {
                if !page.note.isEmpty { RichText(page.note) }
                ForEach(page.media, id: \.self) { QuizMediaView(client: session.client, media: $0) }
                if page.note.isEmpty, page.media.isEmpty { Text("問題文はありません。").foregroundStyle(.secondary) }
            } header: {
                ListHeader("問 \(page.page)") { if !page.points.isEmpty { Text("\(page.points)点") } }
            }
            ForEach(page.rows, id: \.field.id) { row in
                answer(row.field, lead: row.lead, title: row.field == page.fields.first ? "回答" : "")
            }
            if !page.closing.isEmpty { Section { leads(page.closing) } }
        }
        .tightTop()
        .headerProminence(.increased)
        .scrollDismissesKeyboard(.interactively)
        .opensWebClassLinks()
    }

    /// 一問一答の答え合わせ。選んだ答えと正解、解説を見てから次に進む
    private func reviewed(_ page: QuizPage, _ review: QuizPage.Review) -> some View {
        List {
            Section {
                LabeledContent {
                    if !page.points.isEmpty { Text("配点 \(page.points)点").monospacedDigit() }
                } label: {
                    switch review.mark {
                    case "○", "〇", "◯": MarkedText("正解", symbol: "checkmark.circle.fill", color: .green)
                    case "×", "✕": MarkedText("不正解", symbol: "xmark.circle.fill", color: .red)
                    default: Text(review.mark.isEmpty ? "結果" : review.mark)
                    }
                }
                .fontWeight(.semibold)
            }
            Section("問 \(page.page)") {
                if !page.note.isEmpty { RichText(page.note) }
                ForEach(page.media, id: \.self) { QuizMediaView(client: session.client, media: $0) }
            }
            if !review.options.isEmpty {
                Section("選択肢") {
                    ForEach(review.options, id: \.self) {
                        ChoiceRow(choice: .init(text: $0.text, isMine: $0.isMine, isCorrect: $0.isCorrect), note: $0.note, media: $0.media, client: session.client)
                    }
                }
            }
            if !review.mine.isEmpty { Section("自分の回答") { RichText(review.mine) } }
            if !review.correct.isEmpty { Section("正解") { RichText(review.correct) } }
            if !review.note.isEmpty || !review.media.isEmpty {
                Section("解説") {
                    if !review.note.isEmpty { RichText(review.note) }
                    ForEach(review.media, id: \.self) { QuizMediaView(client: session.client, media: $0) }
                }
            }
        }
        .tightTop()
        .headerProminence(.increased)
        .opensWebClassLinks()
    }

    /// キーボードの上に浮かべる、文字数と、入力を終えるボタン。長い回答では欄の下の表示が隠れるので、書いている間もここで見える
    private func typingBar(_ page: QuizPage) -> some View {
        GlassEffectContainer {
            HStack(spacing: 12) {
                if let field = page.fields.first(where: { $0.name == typing }), field.kind == .text {
                    LengthLine(field: field, text: session.answers[field.name]?.first ?? "", isShort: true)
                        .padding(.horizontal, 16).frame(minHeight: 44).glassEffect()
                }
                Spacer(minLength: 0)
                Button("入力を終える", systemImage: "keyboard.chevron.compact.down") { typing = nil }
                    .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
            }
        }
        .listMargin()
        .padding(.bottom, 8)
    }

    @ViewBuilder private func answer(_ field: QuizField, lead: [QuizPage.Lead], title: String) -> some View {
        let values = session.answers[field.name] ?? []
        switch field.kind {
        case .text:
            Section {
                leads(lead)
                TextField("回答を入力", text: text(field), axis: .vertical)
                    .lineLimit((field.multiline ? 4 : 1)...)
                    .keyboardType(field.keyboard)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($typing, equals: field.name)
            } header: { if !title.isEmpty { Text(title) } } footer: {
                if field.multiline || field.minLength != nil || field.maxLength != nil {
                    LengthLine(field: field, text: values.first ?? "")
                }
            }
        case .radio, .checkbox:
            Section {
                leads(lead)
                ForEach(field.options, id: \.self) { option in
                    let chosen = values.contains(option.value)
                    Button { choose(option.value, in: field) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 8) {
                                if !option.label.isEmpty { RichText(option.label).foregroundStyle(Color.primary) }
                                // 音声は選ぶボタンと重ならないよう、下の行に出す
                                ForEach(option.media.filter { $0.kind == .image }, id: \.self) { QuizMediaView(client: session.client, media: $0) }
                            }
                            Spacer()
                            if chosen { OpticalSymbol("checkmark").fontWeight(.semibold) }
                        }
                        .contentShape(.rect)
                    }
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    ForEach(option.media.filter { $0.kind != .image }, id: \.self) { QuizMediaView(client: session.client, media: $0) }
                }
            } header: {
                if !title.isEmpty || field.kind == .checkbox {
                    ListHeader(title) { if field.kind == .checkbox { Text("複数選べます") } }
                }
            }
        case .select:
            Section {
                leads(lead)
                Picker("回答", selection: text(field)) {
                    ForEach(field.options, id: \.self) { Text($0.label.isEmpty ? "未選択" : $0.label.plainMath).tag($0.value) }
                }
            }
        }
    }

    private func leads(_ leads: [QuizPage.Lead]) -> some View {
        ForEach(Array(leads.enumerated()), id: \.offset) { _, lead in
            switch lead {
            case .text(let text): RichText(text)
            case .media(let media): QuizMediaView(client: session.client, media: media)
            }
        }
    }

    private func text(_ field: QuizField) -> Binding<String> {
        Binding { session.answers[field.name]?.first ?? "" } set: { session.answers[field.name] = [$0] }
    }

    private func choose(_ value: String, in field: QuizField) {
        var values = session.answers[field.name] ?? []
        if field.kind == .radio {
            values = [value]
        } else if let index = values.firstIndex(of: value) {
            values.remove(at: index)
        } else {
            values.append(value)
        }
        session.answers[field.name] = values
    }

    private func controls(_ page: QuizPage) -> some View {
        GlassEffectContainer {
            HStack(spacing: 12) {
                if page.pages.count > 1, !page.canJump, !page.hasPrevious {
                    Text("\(page.page) / \(page.pages.count)").monospacedDigit()
                        .padding(.horizontal, 20).frame(minHeight: 50).glassEffect()
                        .accessibilityLabel("\(page.pages.count)問中\(page.page)問目")
                } else if page.pages.count > 1 {
                    Button("前の問題", systemImage: "chevron.backward") { Task { await session.move(.previous) } }
                        .labelStyle(.iconOnly)
                        .disabled(!page.hasPrevious)
                    Menu {
                        ForEach(page.pages, id: \.self) { number in
                            Button { Task { await session.move(.page(number.number)) } } label: {
                                Text("問 \(number.number)")
                                if number.number == page.page { Text("表示中") } else if !number.answered { Text("未回答") }
                            }
                            .disabled(number.number == page.page)
                        }
                    } label: {
                        Text("\(page.page) / \(page.pages.count)").monospacedDigit().padding(.horizontal, 4)
                    }
                    .menuOrder(.fixed)
                    .accessibilityLabel("問題の一覧。\(page.pages.count)問中\(page.page)問目")
                }
                if page.canCheck {
                    Button { typing = nil; if session.isBlank { asksToCheck = true } else { Task { await session.move(.check) } } } label: {
                        Text("答え合わせ").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent).tint(.prominent)
                    .confirmationDialog("回答せずに答え合わせしますか?", isPresented: $asksToCheck, titleVisibility: .visible) {
                        Button("答え合わせする") { Task { await session.move(.check) } }
                    } message: { Text("この問題は不正解になり、答え直せません。") }
                } else if page.hasNext {
                    Button { Task { await session.move(.next) } } label: { Text("次の問題").frame(maxWidth: .infinity) }
                        .buttonStyle(.glassProminent).tint(.prominent)
                } else {
                    Button { askToGrade() } label: { Text(gradeLabel).frame(maxWidth: .infinity) }
                        .buttonStyle(.glassProminent).tint(.prominent)
                }
            }
            .buttonStyle(.glass)
            .controlSize(.extraLarge)
        }
        .frame(maxWidth: 480)
        .listMargin()
        .padding(.bottom, 8)
        .confirmationDialog("\(gradeLabel)しますか?", isPresented: $asksToGrade, titleVisibility: .visible) {
            Button("\(gradeLabel)する") { Task { await session.grade() } }
        } message: { Text(session.gradeWarning) }
    }

    private var gradeLabel: String {
        let label = session.page?.gradeLabel ?? ""
        // レポートでは「終了」が提出にあたる
        if item.isReport, label.isEmpty || label == "終了" { return "提出" }
        return label.isEmpty ? "終了" : label
    }

    private func askToGrade() {
        typing = nil
        asksToGrade = true
    }
}

/// 回答の文字数と、最小文字数まであと何文字か
private struct LengthLine: View {
    let field: QuizField
    let text: String
    /// キーボードの上の1行に収める
    var isShort = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let count = QuizField.length(text), least = field.minLength ?? 0, most = field.maxLength ?? .max
        let stacks = !isShort && typeSize.isAccessibilitySize
        let layout = stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : isShort ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            if isShort { counter(count, least) }
            if count > most {
                MarkedText("\(count - most)文字超えています", symbol: "exclamationmark.triangle.fill", color: .red)
            } else if count < least {
                MarkedText(count == 0 ? "最小\(least)文字" : isShort ? "あと\(least - count)文字" : "最小\(least)文字まで、あと\(least - count)文字",
                           symbol: "circle.dashed", color: .gray)
            } else if least > 0, most - count > most / 10 {
                MarkedText(isShort ? "最小文字数クリア" : "最小\(least)文字を満たしています", symbol: "checkmark.circle.fill", color: .green)
            } else if most < .max, most <= 2000 || most - count <= most / 10 {
                Text("最大\(most)文字").foregroundStyle(.secondary)
            }
            if !isShort {
                if !stacks { Spacer(minLength: 0) }
                counter(count, least)
            }
        }
        .font(.subheadline)
        // 一覧の補足は初めから薄いので、本文の色に戻す
        .foregroundStyle(Color.primary, Color.secondary)
        .lineLimit(isShort ? 1 : nil)
        .accessibilityElement(children: .combine)
    }

    private func counter(_ count: Int, _ least: Int) -> some View {
        Text(least > 0 && count < least ? "\(count) / \(least)" : "\(count)文字").monospacedDigit().fixedSize()
            .foregroundStyle(.secondary)
            .accessibilityLabel("現在\(count)文字")
    }
}

/// 前回までの結果で公開された、この問題の答え
private struct QuizSolution: View {
    let session: QuizSession

    var body: some View {
        List {
            if let (item, isCertain) = session.currentAnswer {
                if !item.answer.isDisclosed {
                    Section { Text("WebClass は、この問題の正解を公開していません。") }
                }
                let now = session.renumbered(item.answer)
                if let now {
                    if !now.correct.isEmpty {
                        Section("正解") { ForEach(now.correct, id: \.self) { MarkedText($0, symbol: "checkmark.circle.fill", color: .green) } }
                    }
                    if !now.notes.isEmpty { Section("解説") { RichText(now.notes.joined(separator: "\n")) } }
                } else {
                    ForEach(item.answer.solutions, id: \.self) { part in
                        Section(part.title) { RichText(part.text) }
                    }
                    if item.answer.isDisclosed, session.page?.fields.contains(where: { $0.kind == .radio || $0.kind == .checkbox }) == true {
                        Section {} footer: { MarkedText("選択肢の番号は前回のものです。今の並びと違うことがあります。", symbol: "exclamationmark.triangle.fill", color: .orange) }
                    }
                }
                if let mine = item.answer.mine {
                    Section {
                        if let now, !now.mine.isEmpty { RichText(now.mine.joined(separator: "\n")) } else { RichText(mine.text) }
                    } header: { Text("前回の自分の回答") } footer: {
                        if !item.answer.status.isEmpty { Text(item.answer.isWaiting ? "前回の回答は採点待ちです。" : "前回の結果: \(item.answer.status)") }
                    }
                }
                Section {} footer: {
                    Text(isCertain ? "前回までの結果で、WebClass が公開した内容です。"
                         : "問題文だけでは見分けられないため、前回の問 \(item.number) の答えを表示しています。今の問題と同じか確かめてください。")
                }
            }
        }
        .tightTop()
        .background(Color(.systemGroupedBackground))
        .headerProminence(.increased)
        .opensWebClassLinks()
        .stateOverlay {
            if session.currentAnswer == nil {
                ContentUnavailableView("この問題の答えはありません", systemImage: "eye.slash",
                                       description: Text("前回までの結果に、同じ問題の公開された答えが見つかりません。"))
            }
        }
    }
}

// MARK: 残り時間

private struct QuizCountdown: View {
    let end: Date
    let title: String

    var body: some View {
        TimelineView(.periodic(from: end, by: 1)) { context in
            let left = max(0, Int(end.timeIntervalSince(context.date).rounded(.up)))
            let urgent = left <= 60
            Label {
                Text("\(title) \(text(left))").monospacedDigit()
            } icon: {
                OpticalSymbol(urgent ? "exclamationmark.triangle.fill" : "timer").foregroundStyle(urgent ? .red : .secondary)
            }
            .font(.headline)
            .padding(.vertical, 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title)\(left / 60)分\(left % 60)秒")
            .onChange(of: left) { _, now in
                if now == 300 || now == 60 { AccessibilityNotification.Announcement("\(title)\(now / 60)分です").post() }
            }
            .sensoryFeedback(.warning, trigger: urgent) { _, now in now }
        }
    }

    private func text(_ left: Int) -> String {
        left >= 3600 ? String(format: "%d:%02d:%02d", left / 3600, left / 60 % 60, left % 60) : String(format: "%d:%02d", left / 60, left % 60)
    }
}

// MARK: 結果

struct QuizResultList: View {
    let result: QuizResult
    let title: String

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    // 先生が採点するまでは0点と「不合格」になるので、点として見せない
                    if result.isWaiting { Text("採点待ち").font(.largeTitle.bold()) }
                    else if let score = result.score { Text(score).font(.largeTitle.bold()).monospacedDigit() }
                    if !result.message.isEmpty, !result.isWaiting { Text(result.message).foregroundStyle(.secondary) }
                }
                ForEach(result.others, id: \.self) { LabeledContent($0.label, value: $0.value) }
            }
            if !result.questions.isEmpty {
                Section("問題ごとの結果") {
                    ForEach(result.questions) { question in
                        NavigationLink(value: question) {
                            LabeledContent {
                                Text(question.mark == "未" ? "採点待ち" : "\(question.points)点").monospacedDigit()
                            } label: {
                                Label { Text("問 \(question.number)") } icon: { mark(question.mark) }
                            }
                        }
                    }
                }
            }
        }
        .tightTop()
        .headerProminence(.increased)
        .navigationTitle("結果")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func mark(_ mark: String) -> some View {
        switch mark {
        case "○", "〇": OpticalSymbol("checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("正解")
        case "×": OpticalSymbol("xmark.circle.fill").foregroundStyle(.red).accessibilityLabel("不正解")
        case "未": OpticalSymbol("clock").foregroundStyle(.secondary).accessibilityLabel("未採点")
        default: Text(mark).foregroundStyle(.secondary)
        }
    }
}

struct PastResultView: View {
    let session: QuizSession
    let link: QuizResultLink
    @State private var result: QuizResult?
    @State private var error: String?

    var body: some View {
        Group {
            if let result {
                QuizResultList(result: result, title: session.item.title)
            } else if let error {
                ContentUnavailableView("結果を読み込めません", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                ProgressView()
            }
        }
        .navigationTitle("結果")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard result == nil else { return }
            do { result = try await session.client.quizResult(link) } catch { self.error = error.localizedDescription }
        }
    }
}

struct QuizAnswerView: View {
    let session: QuizSession
    let question: QuizResult.Question
    @State private var answer: QuizAnswer?
    @State private var error: String?

    var body: some View {
        List {
            if let answer {
                Section { status(answer) }
                if let (text, list) = answer.choices {
                    Section("問題") {
                        if !text.isEmpty { RichText([TextRun(text: text, href: nil)]) }
                        media(answer)
                    }
                    Section("選択肢") { ForEach(list, id: \.self) { ChoiceRow(choice: $0) } }
                } else {
                    let asked = answer.asked
                    if !asked.text.isEmpty || !answer.media.isEmpty {
                        Section {
                            if !asked.text.isEmpty { RichText(asked.text) }
                            media(answer)
                        } header: { Text("問題") } footer: { if !asked.limit.isEmpty { Text(asked.limit) } }
                    }
                    if let mine = answer.mine { Section("自分の回答") { RichText(mine.text) } }
                }
                if !answer.comment.isEmpty { Section("先生のコメント") { Text([TextRun(text: answer.comment, href: nil)].linked).textSelection(.enabled) } }
                ForEach(answer.solutions.filter { answer.choices == nil || !$0.title.contains(/正解|正答/) }, id: \.self) { part in
                    Section(part.title) { RichText(part.text) }
                }
            } else if let error {
                Text(error).foregroundStyle(.secondary)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .tightTop()
        .headerProminence(.increased)
        .navigationTitle("問 \(question.number)")
        .navigationBarTitleDisplayMode(.inline)
        .opensWebClassLinks()
        .task {
            guard answer == nil else { return }
            do { answer = try await session.client.quizAnswer(question) } catch { self.error = error.localizedDescription }
        }
    }

    private func status(_ answer: QuizAnswer) -> some View {
        LabeledContent {
            if !answer.isWaiting, !question.points.isEmpty { Text("\(question.points)点").monospacedDigit() }
        } label: {
            if answer.isWaiting { MarkedText("採点待ち", symbol: "clock", color: .secondary) }
            else if answer.isCorrect { MarkedText("正解", symbol: "checkmark.circle.fill", color: .green) }
            else if answer.status.hasPrefix("不正解") { MarkedText("不正解", symbol: "xmark.circle.fill", color: .red) }
            else if answer.status.hasPrefix("採点済み") { MarkedText("採点済み", symbol: "checkmark.circle.fill", color: .green) }
            else { Text(answer.status.isEmpty ? "結果" : answer.status) }
        }
        .fontWeight(.semibold)
    }

    private func media(_ answer: QuizAnswer) -> some View {
        ForEach(answer.media, id: \.self) { QuizMediaView(client: session.client, media: $0) }
    }
}

/// 選んだものと正解がわかる、選択肢の1行
private struct ChoiceRow: View {
    let choice: QuizAnswer.Choice
    /// この選択肢についての解説
    var note = ""
    /// 選択肢に添えられた図や音声
    var media: [QuizMedia] = []
    var client: WebClassClient?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            RichText(choice.text)
            if let client { ForEach(media, id: \.self) { QuizMediaView(client: client, media: $0) } }
            if choice.isCorrect { MarkedText(choice.isMine ? "正解、自分の回答" : "正解", symbol: "checkmark.circle.fill", color: .green).font(.subheadline) }
            else if choice.isMine { MarkedText("自分の回答", symbol: "person.crop.circle", color: .secondary).font(.subheadline) }
            if !note.isEmpty { RichText(note).font(.subheadline).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: media.isEmpty ? .combine : .contain)
    }
}

private extension QuizField {
    var keyboard: UIKeyboardType {
        switch input {
        case "number": .numbersAndPunctuation
        case "tel": .phonePad
        case "email": .emailAddress
        case "url": .URL
        default: .default
        }
    }
}

// MARK: 音声と画像

struct QuizMediaView: View {
    let client: WebClassClient
    let media: QuizMedia
    @State private var image: UIImage?
    @State private var sound = QuizSound()
    @State private var failed = false
    @State private var loading = false

    var body: some View {
        switch media.kind {
        case .image:
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: image.size.width)
                        .accessibilityLabel("問題の画像")
                } else if failed {
                    Button("画像をもう一度読み込む") { Task { await loadImage() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .task { if image == nil { await loadImage() } }
        case .audio:
            Button { Task { await toggle() } } label: {
                Label {
                    Text(failed ? "音声を読み込めません。もう一度試す" : sound.isPlaying ? "音声を止める" : "音声を再生")
                } icon: {
                    if loading { ProgressView() } else { OpticalSymbol(sound.isPlaying ? "stop.fill" : "play.fill") }
                }
            }
            .disabled(loading)
            .onDisappear { sound.stop() }
        case .video: if let url = URL(string: media.url) { LessonMediaView(url: url, kind: .video) }
        case .embed: if let url = URL(string: media.url) { EmbedView(url: url, base: Site.root) }
        }
    }

    private func file() async throws -> URL {
        guard let url = URL(string: media.url) else { throw ClientError.unsupported }
        return try await client.file(url, name: url.lastPathComponent)
    }

    private func loadImage() async {
        failed = false
        image = (try? await file()).flatMap { UIImage(contentsOfFile: $0.path()) }
        failed = image == nil
    }

    private func toggle() async {
        if sound.isPlaying { return sound.stop() }
        failed = false
        loading = true
        defer { loading = false }
        do {
            if !sound.isLoaded { try sound.load(await file()) }
            sound.play()
        } catch { failed = true }
    }
}

@Observable
final class QuizSound: NSObject, AVAudioPlayerDelegate {
    private(set) var isPlaying = false
    @ObservationIgnored private var player: AVAudioPlayer?
    var isLoaded: Bool { player != nil }

    func load(_ url: URL) throws {
        // 消音モードでも、聞き取りの問題を聞けるようにする
        try AVAudioSession.sharedInstance().setCategory(.playback, options: .duckOthers)
        player = try AVAudioPlayer(contentsOf: url)
        player?.delegate = self
    }
    func play() { isPlaying = player?.play() ?? false }
    func stop() {
        player?.stop()
        player?.currentTime = 0
        isPlaying = false
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in isPlaying = false }
    }
}

// MARK: 形が決まっていない問題

/// 形が決まっていない問題。ページの部品をそのまま SwiftUI に置き換える
private struct OtherQuiz: View {
    let session: QuizSession
    @State private var page: LivePage

    init(session: QuizSession) {
        self.session = session
        let client = session.client
        let page = LivePage { client.liveView }
        page.leastWidth = 800
        _page = State(initialValue: page)
    }

    var body: some View {
        Group {
            if session.prefersWeb {
                LiveHost(view: session.client.liveView).ignoresSafeArea(edges: .bottom)
            } else {
                LivePageList(page: page) { url in
                    (try? await session.client.file(url, name: url.lastPathComponent)).flatMap { UIImage(contentsOfFile: $0.path()) }
                }
            }
        }
        .onAppear { session.client.showsLive = true }
        .onDisappear { session.client.showsLive = false }
        .task { await page.follow() }
    }
}
