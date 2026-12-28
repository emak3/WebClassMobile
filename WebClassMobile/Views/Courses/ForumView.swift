import SwiftUI

/// 掲示板のテーマ1つへの行き先
struct ForumTopicRoute: Hashable {
    let item: CourseItem
    let topic: ForumIndex.Topic
}

/// 掲示板のテーマの一覧
struct ForumView: View {
    @Environment(AppModel.self) private var model
    let item: CourseItem
    @State private var topics: [ForumIndex.Topic] = []
    @State private var found: [ForumPost]?
    @State private var query = ""
    @State private var page = 0
    @State private var hasMore = false
    @State private var canPost = false
    @State private var isSearching = false
    @State private var error: String?
    @State private var composes = false

    var body: some View {
        List {
            if let found {
                Section {
                    ForEach(found) { ForumPostContent(post: $0, item: item) }
                } header: { if !found.isEmpty { Text("検索結果") } }
            } else if !topics.isEmpty {
                Section {
                    ForEach(topics) { topic in
                        NavigationLink(value: ForumTopicRoute(item: item, topic: topic)) { TopicRow(topic: topic) }
                    }
                    if hasMore { ProgressView().frame(maxWidth: .infinity).id(page).onAppear { Task { await load(page + 1) } } }
                }
            }
        }
        .tightTop()
        .stateOverlay {
            if isSearching {
                ProgressView("検索しています")
            } else if let found {
                if found.isEmpty { ContentUnavailableView.search(text: query) }
            } else if topics.isEmpty {
                if let error {
                    ContentUnavailableView {
                        Label("掲示板を表示できません", systemImage: "bubble.left.and.bubble.right")
                    } description: { Text(error) } actions: {
                        if !model.isDemo {
                            Button("もう一度試す") { Task { await load(1) } }
                            Button("WebClass のページを表示") { model.open(.item(item)) }
                        }
                    }
                } else if page > 0 {
                    ContentUnavailableView("まだ投稿はありません", systemImage: "bubble.left.and.bubble.right")
                } else {
                    ProgressView("読み込んでいます")
                }
            }
        }
        .navigationTitle(item.title)
        .navigationSubtitle(item.courseName.shortCourseName)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "投稿を検索")
        .onSubmit(of: .search) { Task { await search() } }
        .onChange(of: query) { _, text in if text.isEmpty { found = nil } }
        .toolbar {
            if canPost {
                ToolbarItem(placement: .topBarTrailing) { Button("新しいテーマ", systemImage: "square.and.pencil") { composes = true } }
            }
        }
        .sheet(isPresented: $composes) { ForumComposeView(item: item, topic: nil, replyTo: nil) { Task { await load(1) } } }
        .refreshable { found == nil ? await load(1) : await search() }
        // テーマで既読にした数を、戻ったときに反映する
        .onAppear { Task { await load(1) } }
    }

    private func load(_ number: Int) async {
        guard !model.isDemo else { error = "サンプル表示中は読み込めません。"; return }
        do {
            let index = try await model.client.forumTopics(item, page: number)
            let known = number == 1 ? [] : Set(topics.map(\.id))
            let new = index.topics.filter { !known.contains($0.id) }
            topics = (number == 1 ? [] : topics) + new
            (page, hasMore, canPost, error) = (number, index.hasMore && !new.isEmpty, index.canPost, nil)
        } catch is CancellationError {
        } catch { (self.error, hasMore) = (error.localizedDescription, false) }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !model.isDemo else { return }
        isSearching = true
        defer { isSearching = false }
        do { found = try await model.client.searchForum(item, text) } catch { model.errorMessage = error.localizedDescription }
    }
}

private struct TopicRow: View {
    let topic: ForumIndex.Topic

    var body: some View {
        RowLayout {
            VStack(alignment: .leading, spacing: 2) {
                Text(topic.title).fontWeight(topic.unread > 0 ? .semibold : .regular)
                if !topic.summary.isEmpty { Text(topic.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                FactLine([topic.author, ForumPost.short(topic.date)])
            }
        } detail: {
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(topic.count)件").monospacedDigit().foregroundStyle(.secondary)
                if topic.unread > 0 { MarkedText("未読 \(topic.unread)", symbol: "circle.fill", color: .blue) }
            }
            .font(.subheadline)
        }
        .accessibilityElement(children: .combine)
    }
}

/// テーマの投稿を、古い順に読む
struct ForumTopicView: View {
    @Environment(AppModel.self) private var model
    let route: ForumTopicRoute
    @State private var posts: [ForumPost]?
    @State private var error: String?
    @State private var replyTo: ForumPost?

    var body: some View {
        List {
            ForEach(posts ?? []) { post in
                Section {
                    ForumPostContent(post: post, item: route.item, parent: posts?.first { $0.id == post.parent }?.author)
                    if post.canReply { Button("返信", systemImage: "arrowshape.turn.up.left") { replyTo = post } }
                }
            }
        }
        .tightTop()
        .stateOverlay {
            if let posts {
                if posts.isEmpty { ContentUnavailableView("表示できる投稿はありません", systemImage: "bubble.left") }
            } else if let error {
                ContentUnavailableView {
                    Label("表示できません", systemImage: "exclamationmark.triangle")
                } description: { Text(error) } actions: { Button("もう一度試す") { Task { await load() } } }
            } else { ProgressView("読み込んでいます") }
        }
        .navigationTitle(route.topic.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if posts?.contains(where: \.isUnread) == true {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("すべて既読にする", systemImage: "envelope.open") { Task { await markRead() } }
                }
            }
        }
        .sheet(item: $replyTo) { post in
            ForumComposeView(item: route.item, topic: route.topic, replyTo: post) { Task { await load() } }
        }
        .opensWebClassLinks()
        .refreshable { await load() }
        .task { if posts == nil { await load() } }
    }

    private func load() async {
        do { (posts, error) = (try await model.client.forumPosts(route.item, topic: route.topic.id), nil) }
        catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    private func markRead() async {
        do {
            try await model.client.markForumRead(route.item, topic: route.topic.id)
            await load()
        } catch { model.errorMessage = error.localizedDescription }
    }
}

private struct ForumPostContent: View {
    @Environment(AppModel.self) private var model
    let post: ForumPost
    let item: CourseItem
    var parent: String?
    @State private var attachment: Attachment?

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if post.isUnread { Image(systemName: "circle.fill").font(.caption2).foregroundStyle(.blue).accessibilityLabel("未読") }
                        Text(post.author).fontWeight(.semibold)
                    }
                    FactLine([post.shortDate, parent.map { "\($0)への返信" } ?? ""])
                }
                .accessibilityElement(children: .combine)
                RichText(post.body)
            }
            ForEach(post.attachments) { file in Button(file.name, systemImage: "paperclip") { attachment = file } }
            if post.hasMedia { Button("画像や表を WebClass で表示") { model.open(.item(item)) } }
        }
        .sheet(item: $attachment) { FileSheet(file: $0, web: .item(item)) }
    }
}

/// 新しいテーマか返信の投稿
private struct ForumComposeView: View {
    private enum Phase { case editing, sending, sent, unknown }
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: CourseItem
    let topic: ForumIndex.Topic?
    let replyTo: ForumPost?
    let onSent: () -> Void

    @State private var original: ForumDraft?
    @State private var title = ""
    @State private var text = ""
    @State private var file: PickedFile?
    @State private var phase = Phase.editing
    @State private var problem: String?
    @State private var picksFile = false
    @State private var asksToClose = false
    @State private var asksToPost = false
    @FocusState private var focused: Bool

    private var hasDraft: Bool { phase == .editing && original != nil && (file != nil || title != original?.title || text != original?.body) }
    private var canPost: Bool {
        original != nil && text != original?.body && [title, text].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(replyTo == nil ? "新しいテーマ" : "返信")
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
        case .sending: ProgressView("投稿しています").frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemGroupedBackground))
        case .sent:
            ContentUnavailableView {
                Label { Text("投稿しました") } icon: { OpticalSymbol("checkmark.circle.fill").foregroundStyle(.green) }
            } description: { Text("掲示板に載ったことを確認しました。") } actions: {
                Button("完了") { dismiss() }.buttonStyle(.glassProminent).tint(.prominent)
            }
        case .unknown:
            ContentUnavailableView {
                Label("投稿を確認できません", systemImage: "questionmark.circle.fill")
            } description: { Text("載っている場合もあります。もう一度投稿する前に、掲示板を確認してください。") } actions: {
                Button("本文をコピー") { UIPasteboard.general.string = text }
                Button("閉じる") { dismiss() }.buttonStyle(.glassProminent).tint(.prominent)
            }
        }
    }

    private var form: some View {
        Form {
            if let problem { Section { MarkedText(problem, symbol: "exclamationmark.triangle.fill", color: .red) } }
            Section("題名") { TextField("題名を入力", text: $title, axis: .vertical).focused($focused) }
            Section("本文") { TextField("本文を入力", text: $text, axis: .vertical).lineLimit(8...).focused($focused) }
            Section {
                if let file {
                    LabeledContent(file.name, value: file.sizeText)
                    Button("添付を外す", role: .destructive) { self.file = nil }
                } else { Button("ファイルを添付", systemImage: "paperclip") { picksFile = true } }
            }
        }
        .headerProminence(.increased)
        .disabled(original == nil)
        .scrollDismissesKeyboard(.interactively)
        .startBar("投稿", isEnabled: canPost) { focused = false; asksToPost = true }
        .confirmationDialog("この内容を投稿しますか?", isPresented: $asksToPost, titleVisibility: .visible) {
            Button("投稿") { Task { await post() } }
        } message: { Text("このコースの人に、名前と一緒に表示されます。") }
    }

    private func prepare() async {
        guard original == nil else { return }
        do {
            let draft = try await model.client.forumDraft(item, replyTo: replyTo?.id)
            (original, title, text) = (draft, draft.title, draft.body)
        } catch { problem = "投稿の画面を読み込めませんでした。\(error.localizedDescription)" }
    }

    private func post() async {
        guard canPost else { return }
        (phase, problem) = (.sending, nil)
        do {
            let result = try await model.client.postToForum(item, topic: topic?.id, replyTo: replyTo?.id, title: title, body: text, file: file)
            switch result.state {
            case "sent": phase = .sent; onSent()
            case "rejected":
                phase = .editing
                problem = "WebClass が受け付けませんでした。まだ投稿されていません。" + (result.message.isEmpty ? "" : "\n\(result.message)")
            default: phase = .unknown
            }
        } catch ClientError.needsLogin {
            (phase, problem) = (.editing, "ログインが切れています。まだ投稿されていません。")
        } catch { phase = .unknown }
    }
}
