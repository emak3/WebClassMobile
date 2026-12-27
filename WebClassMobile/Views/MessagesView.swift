import QuickLook
import SwiftUI

/// メッセージ一覧への行き先。course が nil なら全コース
struct MessagesRoute: Hashable { var course: Course? }

struct MessagesView: View {
    @Environment(AppModel.self) private var model
    let course: Course?
    @State private var box = MessageBox.inbox
    @State private var messages: [Message] = []
    @State private var page = 0
    @State private var pages = 1
    @State private var isLoading = false
    @State private var error: String?
    @State private var composes: ComposeRequest?
    /// 表示中の箱が変わったら、前の読み込みの結果を捨てる
    @State private var loadID = UUID()

    var body: some View {
        List {
            Section {
                ForEach(messages) { message in
                    NavigationLink(value: MessageRoute(message: message, box: box)) { MessageRow(message: message, box: box) }
                        .swipeActions(edge: .leading) {
                            if box == .inbox, !message.unread {
                                Button("未読に戻す", systemImage: "envelope.badge") { Task { await markUnread(message) } }.tint(.blue)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            if box == .recyclebox {
                                Button("元に戻す", systemImage: "arrow.uturn.backward") { Task { await move(message) } }.tint(.blue)
                            } else {
                                Button("ごみ箱に入れる", systemImage: "trash", role: .destructive) { Task { await move(message) } }
                            }
                        }
                }
                if let error, !messages.isEmpty {
                    Text(error).foregroundStyle(.secondary)
                    Button("もう一度試す") { Task { await load(page + 1) } }
                } else if page > 0, page < pages {
                    ProgressView().frame(maxWidth: .infinity).id(page)
                        .onAppear { Task { await load(page + 1) } }
                }
            }
        }
        .tightTop()
        .stateOverlay {
            if messages.isEmpty {
                if isLoading {
                    ProgressView("メッセージを読み込んでいます")
                } else if let error {
                    ContentUnavailableView {
                        Label("メッセージを表示できません", systemImage: "envelope")
                    } description: { Text(error) } actions: {
                        if !model.isDemo { Button("もう一度試す") { Task { await load(1) } } }
                    }
                } else if page > 0 {
                    ContentUnavailableView("メッセージはありません", systemImage: "envelope")
                }
            }
        }
        .safeAreaBar(edge: .top) {
            Picker("箱", selection: $box) { ForEach(MessageBox.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented)
                .listMargin().padding(.bottom, 8)
        }
        .navigationTitle("メッセージ")
        .navigationSubtitle(course?.shortName ?? "")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("新規メッセージ", systemImage: "square.and.pencil") { composes = ComposeRequest(course: course) }.disabled(model.isDemo)
            }
        }
        .sheet(item: $composes) { request in
            ComposeView(request: request) { if box == .outbox { Task { await load(1) } } }
        }
        .refreshable { await load(1) }
        .task(id: box) {
            messages = []
            page = 0
            await load(1)
        }
        // 開いたメッセージの既読を、戻ったときに反映する
        .onAppear { if page > 0 { Task { await load(1) } } }
    }

    private func load(_ number: Int) async {
        guard !model.isDemo else { error = "サンプル表示中はメッセージを読めません。"; return }
        let id = UUID()
        loadID = id
        isLoading = true
        error = nil
        do {
            let list = try await model.client.messages(box, course: course?.id, page: number)
            guard loadID == id else { return }
            let known = number == 1 ? [] : Set(messages.map(\.id))
            messages = (number == 1 ? [] : messages) + list.messages.filter { !known.contains($0.id) }
            (page, pages) = (number, list.pages)
            if course == nil, let unread = list.unread { model.unreadMessages = unread }
        } catch {
            guard loadID == id else { return }
            if !(error is CancellationError) { self.error = error.localizedDescription }
        }
        isLoading = false
    }

    /// ごみ箱に入れるか、元に戻す
    private func move(_ message: Message) async {
        do {
            if box == .recyclebox { try await model.client.restore(message.id) } else { try await model.client.moveToTrash(message.id, from: box) }
        } catch { model.errorMessage = error.localizedDescription }
        await load(1)
    }

    private func markUnread(_ message: Message) async {
        do { try await model.client.markUnread(message.id) } catch { self.error = error.localizedDescription }
        await load(1)
    }
}

struct MessageRoute: Hashable {
    let message: Message
    let box: MessageBox
}

private struct MessageRow: View {
    let message: Message
    let box: MessageBox

    var body: some View {
        RowLayout {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if message.unread {
                        Image(systemName: "circle.fill").font(.caption2).foregroundStyle(.blue).accessibilityLabel("未読")
                    }
                    Text(message.subject.isEmpty ? "件名なし" : message.shortSubject).fontWeight(message.unread ? .semibold : .regular).lineLimit(2)
                }
                FactLine([message.person, message.course.shortCourseName])
            }
        } detail: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if message.hasAttachment { Image(systemName: "paperclip").accessibilityLabel("添付あり") }
                Text(message.dateText.prefix { $0 != " " }).monospacedDigit()
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct MessageView: View {
    @Environment(AppModel.self) private var model
    let route: MessageRoute
    @State private var document: MessageDocument?
    @State private var error: String?
    @State private var composes: ComposeRequest?
    @State private var attachment: Attachment?

    private var web: WebTarget {
        WebTarget(title: "メッセージ", url: Site.url("messages.php/\(route.box.rawValue)/\(route.message.id)"))
    }

    var body: some View {
        List {
            Section {
                let from = document?.from ?? (route.box == .outbox ? "" : route.message.person)
                VStack(alignment: .leading, spacing: 6) {
                    Text(document?.subject ?? route.message.subject).font(.title3.bold()).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 2) {
                        if !from.isEmpty { fact("差出人", from) }
                        if let to = document?.to, !to.isEmpty { fact("宛先", to) }
                        if !route.message.course.isEmpty { fact("コース", route.message.course.shortCourseName) }
                        fact("日時", document?.date ?? route.message.date)
                    }
                    .font(.subheadline)
                }
                if let document {
                    Text(document.body.linked).textSelection(.enabled)
                    ForEach(document.attachments) { file in
                        Button(file.name, systemImage: "paperclip") { attachment = file }
                    }
                } else if let error {
                    Text(error).foregroundStyle(.secondary)
                    Button("もう一度試す") { Task { await load() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            if let document, document.hasMedia || (route.message.hasAttachment && document.attachments.isEmpty) {
                Section { Button("WebClass のページを表示") { model.open(web) } } footer: {
                    Text("このメッセージには、アプリで表示できない内容が含まれています。")
                }
            }
        }
        .tightTop()
        .navigationTitle("メッセージ")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("その他", systemImage: "ellipsis") {
                    Button("WebClass のページを表示", systemImage: "safari") { model.open(web) }
                }
            }
            if let reply = document?.reply, !reply.isEmpty {
                ToolbarSpacer(placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button("返信", systemImage: "arrowshape.turn.up.left") { composes = ComposeRequest(reply: reply, name: document?.from ?? "") }
                }
            }
        }
        .toolbarVisibility(document?.reply.isEmpty == false ? .hidden : .automatic, for: .tabBar)
        .sheet(item: $composes) { ComposeView(request: $0) {} }
        .sheet(item: $attachment) { FileSheet(file: $0, web: web) }
        .opensWebClassLinks()
        .task { if document == nil { await load() } }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        error = nil
        do {
            document = try await model.client.message(route.message.id, in: route.box)
            if route.message.unread { await model.refreshUnread() }
        } catch { self.error = error.localizedDescription }
    }
}

/// WebClass のファイル1つを表示するシート
struct FileSheet: View {
    @Environment(\.dismiss) private var dismiss
    let file: Attachment
    let web: WebTarget?

    var body: some View {
        NavigationStack {
            Group { if let url = URL(string: file.url) { RemoteFileView(url: url, name: file.name, web: web, isSheet: true) } }
                .navigationTitle(file.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("閉じる", systemImage: "xmark", role: .close) { dismiss() } }
                }
        }
    }
}

extension [TextRun] {
    /// 文章の中に書かれた URL も押せるようにする
    var linked: AttributedString {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return attributed }
        return reduce(into: AttributedString()) { result, run in
            guard run.href == nil else { result += [run].attributed; return }
            let text = run.text as NSString
            var end = 0
            for match in detector.matches(in: run.text, range: NSRange(location: 0, length: text.length)) {
                result += AttributedString(text.substring(with: NSRange(location: end, length: match.range.location - end)))
                var link = AttributedString(text.substring(with: match.range))
                link.link = match.url
                result += link
                end = match.range.upperBound
            }
            result += AttributedString(text.substring(from: end))
        }
    }
}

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
