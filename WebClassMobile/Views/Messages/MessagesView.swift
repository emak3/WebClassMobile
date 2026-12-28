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
