import QuickLook
import SwiftUI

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
                if let url = match.url, url.isSafeLink { link.link = url }
                result += link
                end = match.range.upperBound
            }
            result += AttributedString(text.substring(from: end))
        }
    }
}
