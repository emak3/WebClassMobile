import PDFKit
import QuickLook
import SwiftUI
import WebKit

/// 目次から開くページへの行き先
struct MaterialPageRoute: Hashable {
    let item: CourseItem
    let page: MaterialPage
    let title: String
}

/// 資料をアプリの画面で見る
struct MaterialView: View {
    @Environment(AppModel.self) private var model
    let item: CourseItem
    @State private var document: MaterialDocument?
    @State private var error: String?
    @State private var isStarting = false

    var body: some View {
        Group {
            if let document {
                if document.state == "player" {
                    PlayerView(client: model.client, title: item.title, subtitle: item.courseName.shortCourseName) { model.materialPlayed(item) }
                        .navigationBarBackButtonHidden()
                        .toolbarVisibility(.hidden, for: .tabBar)
                } else if document.state == "info" {
                    intro(document)
                } else if document.pages.count == 1, let page = document.pages.first {
                    MaterialPageView(item: item, page: page, title: item.title)
                } else {
                    contents(document)
                }
            } else if let error {
                ContentUnavailableView {
                    Label("資料を表示できません", systemImage: "doc.questionmark")
                } description: {
                    Text(error)
                } actions: {
                    if !model.isDemo {
                        Button("もう一度試す") { Task { await load() } }
                        Button("WebClass のページを表示") { model.open(.item(item)) }
                    }
                }
            } else {
                ProgressView("資料を開いています")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .navigationTitle(item.title)
        .navigationSubtitle(item.courseName.shortCourseName)
        .navigationBarTitleDisplayMode(.inline)
        .task { if document == nil { await load() } }
    }

    private func intro(_ document: MaterialDocument) -> some View {
        List {
            Section { RichText(document.note) }
        }
        .tightTop()
        .opensWebClassLinks()
        .startBar(document.canStart ? "資料を開く" : "WebClass のページを表示", isBusy: isStarting) {
            if document.canStart { Task { await load(start: true) } } else { model.open(.item(item)) }
        }
    }

    private func contents(_ document: MaterialDocument) -> some View {
        List {
            Section("目次") {
                ForEach(document.pages) { page in
                    let title = page.title.isEmpty ? "ページ \(page.number)" : page.title
                    NavigationLink(value: MaterialPageRoute(item: item, page: page, title: title)) {
                        HStack {
                            Text(title)
                            if !page.attachments.isEmpty {
                                Spacer()
                                OpticalSymbol("paperclip").foregroundStyle(.secondary).accessibilityLabel("添付あり")
                            }
                        }
                    }
                }
            }
        }
        .tightTop()
        .headerProminence(.increased)
    }

    private func load(start: Bool = false) async {
        guard !model.isDemo else { error = "サンプル表示中は資料を開けません。"; return }
        error = nil
        isStarting = start
        defer { isStarting = false }
        do {
            document = try await model.client.material(item, start: start)
        } catch {
            document = nil
            self.error = error.localizedDescription
        }
    }
}

/// 資料の1ページ。添付があればツールバーから開く
struct MaterialPageView: View {
    let item: CourseItem
    let page: MaterialPage
    let title: String
    @State private var attachment: Attachment?

    var body: some View {
        Group {
            if let url = page.fileURL {
                RemoteFileView(url: url, name: "\(title).\(url.pathExtension)", web: .item(item))
            } else if let url = URL(string: page.url) {
                MaterialArticle(url: url, title: title)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !page.attachments.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("添付資料", systemImage: "paperclip") {
                        ForEach(page.attachments) { file in Button(file.name) { attachment = file } }
                    }
                }
            }
        }
        .sheet(item: $attachment) { file in
            NavigationStack {
                Group {
                    if let url = URL(string: file.url) { RemoteFileView(url: url, name: file.name, web: .item(item), isSheet: true) }
                }
                .navigationTitle(file.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("閉じる", systemImage: "xmark", role: .close) { attachment = nil } }
                }
            }
        }
    }
}

/// WebClass のファイルを取得し、PDF や Office 文書、画像、動画として表示する
struct RemoteFileView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let name: String
    /// 開けないときに代わりに開くページ
    let web: WebTarget?
    /// シートでは✕が右上にあるので、共有を左に置く
    var isSheet = false
    /// 動画や音声は、全体の保存を待たずに再生する
    @State private var streams = true
    @State private var file: URL?
    @State private var pdf: PDFDocument?
    @State private var error: String?

    var body: some View {
        Group {
            if streams, let kind = MediaKind(fileExtension: url.pathExtension) {
                LessonMediaView(url: url, kind: kind, fills: true)
            } else if let pdf {
                PDFPages(document: pdf).ignoresSafeArea()
            } else if let file, QLPreviewController.canPreview(file as NSURL) {
                FilePreview(url: file).ignoresSafeArea(edges: .bottom)
            } else if file != nil {
                ContentUnavailableView("プレビューできない形式です", systemImage: "doc",
                                       description: Text("共有ボタンから、対応するアプリで開けます。"))
            } else if let error {
                ContentUnavailableView {
                    Label("ファイルを開けません", systemImage: "doc.questionmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("もう一度試す") { Task { await load() } }
                    if let web { Button("WebClass のページを表示") { dismiss(); model.open(web) } }
                }
            } else {
                ProgressView("ファイルを読み込んでいます")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            if let file {
                ToolbarItem(placement: isSheet ? .topBarLeading : .topBarTrailing) { ShareLink("共有", item: file) }
            } else if streams, isMedia {
                ToolbarItem(placement: isSheet ? .topBarLeading : .topBarTrailing) {
                    Button("保存して共有", systemImage: "square.and.arrow.down") { streams = false; Task { await load() } }
                }
            }
        }
        .task { if file == nil, !(streams && isMedia) { await load() } }
    }

    private var isMedia: Bool { MediaKind(fileExtension: url.pathExtension) != nil }

    private func load() async {
        error = nil
        do {
            let saved = try await model.client.file(url, name: name)
            if saved.pathExtension.lowercased() == "pdf" { pdf = PDFDocument(url: saved) }
            file = saved
        } catch is CancellationError {
        } catch let failure as URLError where failure.code == .cancelled {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// 端末に保存済みのファイルの中身
struct SavedFileView: View {
    let url: URL
    @State private var pdf: PDFDocument?

    var body: some View {
        Group {
            if let pdf {
                PDFPages(document: pdf).ignoresSafeArea()
            } else if url.pathExtension.lowercased() != "pdf", QLPreviewController.canPreview(url as NSURL) {
                FilePreview(url: url).ignoresSafeArea(edges: .bottom)
            } else {
                ContentUnavailableView("プレビューできない形式です", systemImage: "doc", description: Text("共有ボタンから、対応するアプリで開けます。"))
            }
        }
        .onAppear { if url.pathExtension.lowercased() == "pdf" { pdf = PDFDocument(url: url) } }
    }
}

private struct PDFPages: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.backgroundColor = .systemGroupedBackground
        view.document = document
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}

private struct FilePreview: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Source { Source(url: url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Source: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}

/// 先生が WebClass 上で書いた文章のページ。文章、数式、図、動画をアプリの部品で表示する
private struct MaterialArticle: View {
    let url: URL
    let title: String
    @State private var controller: WebController
    @State private var page: LivePage
    @State private var showsWeb = false

    init(url: URL, title: String) {
        (self.url, self.title) = (url, title)
        let controller = WebController()
        _controller = State(initialValue: controller)
        _page = State(initialValue: LivePage { controller.top })
    }

    var body: some View {
        Group {
            if showsWeb {
                WebStack(controller: controller).ignoresSafeArea(edges: .bottom)
            } else {
                LivePageList(page: page, loadImage: controller.image, title: title)
            }
        }
        .modifier(WebContainer(controller: controller))
        .toolbar {
            if controller.canGoBack {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("前のページ", systemImage: "arrow.uturn.backward") { page.begin(); controller.back() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("その他", systemImage: "ellipsis") {
                    Button(showsWeb ? "アプリの表示に戻す" : "元のページを表示", systemImage: showsWeb ? "list.bullet.rectangle" : "globe") { showsWeb.toggle() }
                }
            }
        }
        .task {
            if controller.top == nil {
                controller.savesFiles = true
                controller.fitsText = true
                controller.onFinish = { view in if controller.homeDepth == nil { controller.homeDepth = view.backForwardList.backList.count } }
                controller.load(url)
            }
            await page.follow()
        }
    }
}
