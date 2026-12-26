import SwiftUI

/// お知らせ一覧への行き先
struct AllNotices: Hashable {}

struct NoticesView: View {
    @Environment(AppModel.self) private var model
    @State private var list: NoticeList?

    var body: some View {
        List {
            Section { ForEach(list?.notices ?? model.home?.notices ?? []) { NoticeRow(notice: $0) } }
            if list?.hasMore == true {
                Section {
                    Button("過去のお知らせを WebClass で表示") { model.open(WebTarget(title: "お知らせ", url: Site.url("information.php/"))) }
                }
            }
        }
        .tightTop()
        .navigationTitle("お知らせ")
        .toolbarTitleDisplayMode(.inlineLarge)
        .refreshable { await load() }
        .task { if list == nil { await load() } }
    }

    private func load() async {
        guard !model.isDemo else { return }
        // 読めなかったときは、ホームで取得済みのお知らせを表示し続ける
        if let latest = try? await model.client.noticeList() { list = latest }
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
                    RichText(document.body)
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
            guard Site.contains(url) else { return .systemAction }
            model.open(WebTarget(title: "WebClass", url: url))
            return .handled
        })
    }
}

extension View {
    /// WebClass 内へのリンクはログイン済みのアプリ内で、それ以外は Safari で開く
    func opensWebClassLinks() -> some View { modifier(WebClassLinks()) }
}
