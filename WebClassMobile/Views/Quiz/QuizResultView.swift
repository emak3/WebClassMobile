import SwiftUI

/// 前回までの結果で公開された、この問題の答え
struct QuizSolution: View {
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
struct ChoiceRow: View {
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

extension QuizField {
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
