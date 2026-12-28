import SwiftUI

// MARK: 作成

struct ComposeRequest: Identifiable {
    let id = UUID()
    var course: Course?
    var to: [Recipient] = []
    /// 返信するページ
    var reply: String?

    init(course: Course?, to: [Recipient] = []) { (self.course, self.to) = (course, to) }
    init(reply: String, name: String) { (self.reply, to) = (reply, [Recipient(id: "", name: name, isTeacher: false)]) }
}

struct ComposeView: View {
    private enum Phase { case editing, sending, sent, unknown }
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let request: ComposeRequest
    let onSent: () -> Void

    @State private var course: Course?
    @State private var to: [Recipient] = []
    @State private var subject = ""
    @State private var text = ""
    @State private var file: PickedFile?
    @State private var original: MessageDraft?
    @State private var phase = Phase.editing
    @State private var problem: String?
    @State private var picksFile = false
    @State private var picksRecipients = false
    @State private var asksToClose = false
    @State private var asksToSend = false
    private enum Field { case subject, body }
    @FocusState private var focus: Field?

    private var isReply: Bool { request.reply != nil }
    private var path: String? { request.reply ?? course.map { "/webclass/messages.php/course/\($0.id)/compose" } }
    private var hasDraft: Bool {
        phase == .editing && (file != nil || subject != (original?.subject ?? "") || text != (original?.body ?? ""))
    }
    private var canSend: Bool {
        phase == .editing && !to.isEmpty && (!isReply || (original != nil && text != original?.body))
            && [subject, text].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(isReply ? "返信" : "新規メッセージ")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("閉じる", systemImage: "xmark", role: .close) { hasDraft ? (asksToClose = true) : dismiss() }
                            .disabled(phase == .sending)
                            .confirmationDialog("書いた内容を破棄しますか?", isPresented: $asksToClose, titleVisibility: .visible) {
                                Button("破棄", role: .destructive) { dismiss() }
                            }
                    }
                }
        }
        .interactiveDismissDisabled(hasDraft || phase == .sending)
        .fileImporter(isPresented: $picksFile, allowedContentTypes: [.item]) { result in
            do {
                let picked = try PickedFile(copying: result.get())
                guard picked.bytes <= PickedFile.limit else { problem = "ファイルが大きすぎます(\(picked.sizeText))。"; return }
                (file, problem) = (picked, nil)
            } catch { problem = "ファイルを読み込めませんでした。\(error.localizedDescription)" }
        }
        .task { await prepare() }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .editing: form
        case .sending:
            ProgressView("送信しています").frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemGroupedBackground))
        case .sent:
            ContentUnavailableView {
                Label { Text("送信しました") } icon: { OpticalSymbol("checkmark.circle.fill").foregroundStyle(.green) }
            } description: { Text("WebClass の送信済みに載ったことを確認しました。") } actions: {
                Button("完了") { dismiss() }.buttonStyle(.glassProminent).tint(.prominent)
            }
        case .unknown:
            ContentUnavailableView {
                Label("送信を確認できません", systemImage: "questionmark.circle.fill")
            } description: {
                Text("届いている場合もあります。送り直す前に、メッセージの「送信済み」を確認してください。")
            } actions: {
                Button("本文をコピー") { UIPasteboard.general.string = text }
                Button("閉じる") { dismiss() }.buttonStyle(.glassProminent).tint(.prominent)
            }
        }
    }

    private var form: some View {
        Form {
            if let problem {
                Section { MarkedText(problem, symbol: "exclamationmark.triangle.fill", color: .red) }
            }
            Section {
                if isReply {
                    LabeledContent("宛先", value: to.map(\.name).joined(separator: "、"))
                } else {
                    Picker("コース", selection: $course) {
                        Text("選択").tag(Course?.none)
                        ForEach(model.home?.allCourses ?? []) { Text($0.shortName).tag(Course?.some($0)) }
                    }
                    .onChange(of: course) { old, _ in if old != nil { to = [] } }
                    if let course {
                        NavigationLink { RecipientPicker(course: course, selection: $to) } label: {
                            LabeledContent("宛先", value: to.isEmpty ? "選択" : to.map(\.name).joined(separator: "、"))
                        }
                    }
                }
                LabeledContent("件名") {
                    TextField("件名", text: $subject, prompt: Text("入力")).multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing).focused($focus, equals: .subject)
                }
            } footer: {
                if !isReply { Text("複数の人に送っても、ほかの宛先は相手に表示されません。") }
            }
            Section("本文") {
                TextField("本文を入力", text: $text, axis: .vertical).lineLimit(8...).focused($focus, equals: .body)
            }
            Section {
                if let file {
                    LabeledContent(file.name, value: file.sizeText)
                    Button("添付を外す", role: .destructive) { self.file = nil }
                } else {
                    Button("ファイルを添付", systemImage: "paperclip") { picksFile = true }
                }
            }
        }
        .tightTop()
        .headerProminence(.increased)
        .disabled(isReply && original == nil && problem == nil)
        .scrollDismissesKeyboard(.interactively)
        .startBar("送信", isEnabled: canSend) { focus = nil; asksToSend = true }
        .confirmationDialog("このメッセージを送信しますか?", isPresented: $asksToSend, titleVisibility: .visible) {
            Button("送信") { Task { await send() } }
        } message: { Text("宛先: \(to.map(\.name).joined(separator: "、"))\n送信後は取り消せません。") }
    }

    private func prepare() async {
        guard original == nil else { return }
        if course == nil { (course, to) = (request.course, request.to) }
        guard let reply = request.reply else { return }
        do {
            let draft = try await model.client.draft(path: reply)
            (original, subject, text) = (draft, draft.subject, draft.body)
        } catch { problem = "返信の画面を読み込めませんでした。\(error.localizedDescription)" }
    }

    private func send() async {
        guard canSend, let path else { return }
        phase = .sending
        problem = nil
        let ids = isReply ? original?.to ?? "" : to.map(\.id).joined(separator: ",")
        do {
            let result = try await model.client.send(path: path, to: ids, subject: subject, body: text, file: file)
            switch result.state {
            case "sent":
                phase = .sent
                onSent()
            case "rejected":
                phase = .editing
                problem = "WebClass が受け付けませんでした。まだ送信されていません。" + (result.message.isEmpty ? "" : "\n\(result.message)")
            default: phase = .unknown
            }
        } catch ClientError.needsLogin {
            phase = .editing
            problem = "ログインが切れています。まだ送信されていません。"
        } catch { phase = .unknown }
    }
}

private struct RecipientPicker: View {
    @Environment(AppModel.self) private var model
    let course: Course
    @Binding var selection: [Recipient]
    @State private var people: [Recipient]?
    @State private var error: String?
    @State private var query = ""

    var body: some View {
        List {
            if let people {
                let shown = people.filter(matches)
                section("先生", shown.filter(\.isTeacher))
                section("参加者", shown.filter { !$0.isTeacher })
            } else if let error {
                Text(error).foregroundStyle(.secondary)
                Button("もう一度試す") { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .stateOverlay {
            if let people {
                if people.isEmpty {
                    ContentUnavailableView("選べる宛先がありません", systemImage: "person.slash")
                } else if !query.isEmpty, !people.contains(where: matches) {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .headerProminence(.increased)
        .navigationTitle("宛先")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "名前かユーザ ID")
        .task { if people == nil { await load() } }
    }

    private func matches(_ person: Recipient) -> Bool {
        query.isEmpty || person.name.localizedStandardContains(query) || person.id.localizedStandardContains(query)
    }

    @ViewBuilder private func section(_ title: String, _ people: [Recipient]) -> some View {
        if !people.isEmpty {
            Section(title) {
                ForEach(people) { person in
                    let isOn = selection.contains { $0.id == person.id }
                    Button {
                        if isOn { selection.removeAll { $0.id == person.id } } else { selection.append(person) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(person.name)
                                Text(person.id).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if isOn { OpticalSymbol("checkmark").foregroundStyle(.tint) }
                        }
                        .contentShape(.rect)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }

    private func load() async {
        error = nil
        do { people = try await model.client.recipients(course: course.id) } catch { self.error = error.localizedDescription }
    }
}
