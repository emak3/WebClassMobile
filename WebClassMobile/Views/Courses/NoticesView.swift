import SwiftUI

/// お知らせ一覧への行き先
struct AllNotices: Hashable {}

struct NoticesView: View {
    @Environment(AppModel.self) private var model
    @State private var notices: [Notice]?
    @State private var page = 1
    @State private var hasMore = false

    var body: some View {
        List {
            Section {
                ForEach(notices ?? model.home?.notices ?? []) { NoticeRow(notice: $0) }
                if hasMore { ProgressView().frame(maxWidth: .infinity).id(page).onAppear { Task { await load(page + 1) } } }
            }
        }
        .tightTop()
        .navigationTitle("お知らせ")
        .toolbarTitleDisplayMode(.inlineLarge)
        .refreshable { await load(1) }
        .task { if notices == nil { await load(1) } }
    }

    private func load(_ number: Int) async {
        guard !model.isDemo else { return }
        // 読めなかったときは、ホームで取得済みのお知らせを表示し続ける
        guard let latest = try? await model.client.noticeList(page: number) else { hasMore = false; return }
        let old = number == 1 ? [] : notices ?? [], known = Set(old.map(\.id))
        let new = latest.notices.filter { !known.contains($0.id) }
        (notices, page, hasMore) = (old + new, number, latest.hasMore && !new.isEmpty)
    }
}

struct NoticeView: View {
    @Environment(AppModel.self) private var model
    let notice: Notice
    @State private var document: NoticeDocument?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    if notice.important {
                        MarkedText("重要", symbol: "exclamationmark.circle.fill", color: .red).font(.subheadline.weight(.semibold))
                    }
                    Text((document?.title ?? notice.title).replacing(/^\[重要\]\s*/, with: "")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Text([document?.issuer ?? notice.source, document?.date ?? notice.date].filter { !$0.isEmpty }.joined(separator: "\n"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let document {
                    if !document.body.isEmpty { RichText(document.body) }
                } else if let error {
                    Text(error).foregroundStyle(.secondary)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            if let document { SummarySection(text: document.body.map(\.text).joined()) }
            if document?.hasMedia == true || (error != nil && !model.isDemo) {
                Section {
                    Button("WebClass のページを表示") { model.open(.notice(notice)) }
                } footer: {
                    if document != nil { Text("このお知らせには、画像や表などが含まれています。") }
                }
            }
        }
        .tightTop()
        .navigationTitle("お知らせ")
        .navigationBarTitleDisplayMode(.inline)
        .opensWebClassLinks()
        .task {
            guard document == nil else { return }
            guard !model.isDemo else { error = "サンプルのお知らせです。"; return }
            do { document = try await model.client.notice(id: notice.id) } catch { self.error = error.localizedDescription }
        }
    }
}

private struct WebClassLinks: ViewModifier {
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            guard Site.contains(url) else { return url.isSafeLink ? .systemAction : .discarded }
            model.open(WebTarget(title: "WebClass", url: url))
            return .handled
        })
    }
}

extension View {
    /// WebClass 内へのリンクはログイン済みのアプリ内で、それ以外は Safari で開く
    func opensWebClassLinks() -> some View { modifier(WebClassLinks()) }
}
