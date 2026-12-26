import QuickLook
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// 読み取ったページを、アプリの一覧と入力欄で表示する
struct LivePageList: View {
    @Bindable var page: LivePage
    /// 画像を、ログインしたまま読み込む
    let loadImage: (URL) async -> UIImage?
    /// 画面の題名。同じ見出しは繰り返さない
    var title = ""
    @State private var confirms: PageControl?
    @State private var filePicker: PageControl?
    @FocusState private var typing: Bool

    private struct Group: Identifiable { let id: String; var title = ""; var blocks: [PageBlock] = [] }

    /// 見出しごとに分ける。表はそれだけでまとまりになる
    private var groups: [Group] {
        var result: [Group] = []
        for block in page.content?.blocks ?? [] {
            if block.kind == .heading {
                result.append(Group(id: block.id, title: block.text))
            } else if result.isEmpty || (result.last?.blocks.last.map { ($0.kind == .table) != (block.kind == .table) } ?? false) {
                result.append(Group(id: block.id, blocks: [block]))
            } else {
                result[result.count - 1].blocks.append(block)
            }
        }
        if !title.isEmpty, result.first?.title == title { result[0].title = "" }
        // 中身のない見出しは、次の見出しがあるときや、受付期間外などの案内が出ているときは省く
        let warns = result.contains { $0.blocks.contains { $0.kind == .alert } }
        return result.enumerated().filter { index, group in
            !group.blocks.isEmpty || !group.title.isEmpty && !warns && (index == result.count - 1 || result[index + 1].title.isEmpty)
        }.map(\.element)
    }

    var body: some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.blocks) { block in
                        if block.kind == .table {
                            ForEach(block.rows ?? []) { TableRow(row: $0) { item($0, in: true) } }
                        } else { item(block, in: false) }
                    }
                } header: { if !group.title.isEmpty { Text(group.title) } }
            }
        }
        // 一覧の別のページに移ったら、先頭から見せる
        .id(page.content?.pager?.page ?? 0)
        .headerProminence(.increased)
        .scrollDismissesKeyboard(.interactively)
        .disabled(page.isWorking)
        .stateOverlay {
            if page.content == nil {
                ProgressView("ページを読み込んでいます").multilineTextAlignment(.center).padding()
            } else if groups.isEmpty, !page.isWorking {
                ContentUnavailableView("表示する内容はありません", systemImage: "doc")
            }
        }
        .safeAreaBar(edge: .bottom) {
            if page.isWorking, page.content != nil {
                ProgressView("読み込んでいます").padding(.horizontal, 20).padding(.vertical, 12)
                    .glassEffect().padding(.bottom, 8)
            } else if typing {
                Button("入力を終える", systemImage: "keyboard.chevron.compact.down") { typing = false }
                    .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
                    .frame(maxWidth: .infinity, alignment: .trailing).listMargin().padding(.bottom, 8)
            } else if let pager = page.content?.pager { PagerBar(page: page, pager: pager) }
        }
        .alert("「\(confirms?.label ?? "")」を実行しますか?", isPresented: Binding(get: { confirms != nil }, set: { if !$0 { confirms = nil } }),
               presenting: confirms) { control in
            Button("キャンセル", role: .cancel) {}
            Button(control.label, role: control.isDestructive ? .destructive : nil) { Task { await page.press(control) } }
        } message: { _ in Text("入力した内容が送られます。取り消せない場合があります。") }
        .fileImporter(isPresented: Binding(get: { filePicker != nil }, set: { if !$0 { filePicker = nil } }), allowedContentTypes: [.item]) { [filePicker] result in
            if case .success(let url) = result, let filePicker { Task { await page.attach(url, to: filePicker) } }
        }
        .alert("操作できませんでした", isPresented: Binding(get: { page.errorMessage != nil }, set: { if !$0 { page.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(page.errorMessage ?? "") }
    }

    @ViewBuilder private func item(_ block: PageBlock, in table: Bool) -> some View {
        switch block.kind {
        case .heading: RichText(block.text).font(.headline)
        case .text: RichText(block.runs ?? [])
        case .alert: MarkedText(block.text, symbol: "exclamationmark.triangle.fill", color: .red)
        case .control: if let control = block.control { field(control, in: table) }
        case .image: if let url = block.url.flatMap(URL.init(string:)) { PageImage(url: url, name: block.text, load: loadImage) }
        case .media: if let url = block.url.flatMap(URL.init(string:)) { LessonMediaView(url: url, kind: block.media ?? .video, title: block.text) }
        case .embed:
            if let url = block.url.flatMap(URL.init(string:)) {
                EmbedView(url: url, base: block.base.flatMap(URL.init(string:)), title: block.text, size: CGSize(width: block.width ?? 16, height: block.height ?? 9))
            }
        case .file: if let url = block.url.flatMap(URL.init(string:)) { FileRow(url: url, name: block.text) }
        case .live: LiveRegionRow(id: block.id, title: block.text, least: page.leastWidth) { page.webView }
        case .table: ForEach(block.rows ?? []) { row in TableRow(row: row) { AnyView(item($0, in: true)) } }
        }
    }

    @ViewBuilder private func field(_ control: PageControl, in table: Bool) -> some View {
        let text = Binding { page.value(control) } set: { new in
            page.set(control, control.maxLength.map { String(new.prefix($0)) } ?? new)
        }
        let title = control.label.isEmpty ? "入力" : control.label
        // 項目名は欄の上に出しているので、欄の中では繰り返さない
        let prompt = Text("入力")
        SwiftUI.Group {
            switch control.kind {
            case .text:
                labeled(control.label) { TextField(title, text: text, prompt: prompt).textInputAutocapitalization(.never).autocorrectionDisabled().focused($typing) }
            case .number:
                labeled(control.label) { TextField(title, text: text, prompt: prompt).keyboardType(.numbersAndPunctuation).focused($typing) }
            case .date, .time:
                DateField(title: control.label.isEmpty ? (control.kind == .date ? "日付" : "時刻") : control.label, isTime: control.kind == .time, text: text)
            case .multiline:
                labeled(control.label) { TextField(title, text: text, prompt: prompt, axis: .vertical).lineLimit(4...).focused($typing) }
            case .password: SecureField(title, text: text).focused($typing)
            case .checkbox:
                Toggle(control.label.isEmpty || control.namedByRow ? "この行を選ぶ" : control.label, isOn: Binding { page.value(control) == "1" } set: { page.set(control, $0 ? "1" : "") })
                    .accessibilityLabel(control.label.isEmpty ? "選ぶ" : control.label)
            case .select:
                Picker(control.label.isEmpty ? "選択" : control.label, selection: text) {
                    ForEach(control.options, id: \.value) { Text($0.label.plainMath).tag($0.value) }
                }
            case .radio:
                VStack(alignment: .leading, spacing: 0) {
                    if !control.label.isEmpty { Text(control.label).font(.subheadline).foregroundStyle(.secondary) }
                    ForEach(control.options, id: \.value) { option in
                        let chosen = page.value(control) == option.value
                        Button { page.set(control, option.value) } label: {
                            HStack(spacing: 12) {
                                OpticalSymbol(chosen ? "checkmark.circle.fill" : "circle").imageScale(.large)
                                    .foregroundStyle(chosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                                RichText(control.namedByRow ? "この行を選ぶ" : option.label).multilineTextAlignment(.leading).foregroundStyle(Color.primary)
                                Spacer()
                            }
                            .frame(minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(option.label)
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
            case .file:
                Button { filePicker = control } label: {
                    Label { Text(page.value(control).isEmpty ? (control.label.isEmpty ? "ファイルを選ぶ" : "\(control.label)を選ぶ") : page.value(control)) } icon: { OpticalSymbol("folder") }
                }
                .buttonStyle(.borderless)
            case .button, .link:
                Button(role: control.isDestructive ? .destructive : nil) {
                    typing = false
                    if control.isConsequential { confirms = control } else { Task { await page.press(control) } }
                } label: {
                    HStack {
                        Text(control.label).multilineTextAlignment(.leading)
                            .foregroundStyle(control.kind == .link && !table ? AnyShapeStyle(Color.primary) : control.isDestructive ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                        if control.kind == .link, !table {
                            Spacer()
                            OpticalSymbol("chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Color(.tertiaryLabel)).accessibilityHidden(true)
                        }
                    }
                    .frame(maxWidth: table ? nil : .infinity, minHeight: table ? 44 : nil, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.borderless)
            }
        }
        .disabled(control.disabled)
    }

    private func labeled(_ label: String, @ViewBuilder _ field: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if !label.isEmpty { Text(label).font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true) }
            field()
        }
    }

    /// 表の1行。横に広い表でも、項目名と値を縦に並べて読めるようにする
    private struct TableRow<Content: View>: View {
        let row: PageBlock.Row
        @ViewBuilder let content: (PageBlock) -> Content

        /// 押すものは、何の行かがわかってから読めるように最後へ回す
        private func isAction(_ cell: PageBlock.Cell) -> Bool {
            cell.blocks.allSatisfy { $0.control.map { $0.kind == .button || $0.kind == .link || $0.namedByRow } ?? false }
        }

        /// 文字だけが入った最初の列は、行の題名として見せる
        private var title: String? {
            guard row.cells.count > 1, let first = row.cells.first, !first.head.isEmpty, first.blocks.count == 1, first.blocks[0].kind == .text,
                  (first.blocks[0].runs ?? []).map(\.text).joined().contains(/\p{L}/) else { return nil }
            return first.head
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array((row.cells.filter { !isAction($0) } + row.cells.filter(isAction)).enumerated()), id: \.offset) { _, cell in
                    if isAction(cell) || cell.head == title && !cell.head.isEmpty {
                        ForEach(cell.blocks) { content($0) }
                    } else if cell.head.isEmpty || cell.blocks.contains(where: { $0.kind == .control }) {
                        if !cell.head.isEmpty, !cell.blocks.contains(where: { $0.control?.namedByRow == true }) { Text(cell.head).font(.subheadline).foregroundStyle(.secondary) }
                        ForEach(cell.blocks) { content($0) }
                    } else {
                        RowLayout {
                            Text(cell.head).font(.subheadline).foregroundStyle(.secondary)
                        } detail: {
                            VStack(alignment: .trailing) { ForEach(cell.blocks) { content($0) } }.font(.subheadline).multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 前後のページ、ページの一覧、表示件数。一覧の下に浮かべる
private struct PagerBar: View {
    let page: LivePage
    let pager: PagePager

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 12) {
                step("前のページ", "chevron.backward", pager.previous)
                Menu {
                    if let size = pager.size, let apply = pager.apply {
                        Picker("1ページの\(size.label)", selection: Binding { size.value } set: { new in
                            guard new != size.value else { return }
                            Task { await page.apply(new, to: size.id, press: apply) }
                        }) { ForEach(size.options, id: \.value) { Text($0.label).tag($0.value) } }
                            .pickerStyle(.menu)
                    }
                    Picker("ページ", selection: Binding { pager.page } set: { new in
                        guard new != pager.page else { return }
                        Task { await page.apply("\(new)", to: pager.field, press: pager.go) }
                    }) { ForEach(1...pager.pages, id: \.self) { Text("\($0)ページ").tag($0) } }
                        .pickerStyle(.inline)
                } label: {
                    Text("\(pager.page) / \(pager.pages)").monospacedDigit().padding(.horizontal, 4)
                }
                .menuOrder(.fixed)
                .accessibilityLabel("ページの一覧。\(pager.pages)ページ中\(pager.page)ページ目")
                step("次のページ", "chevron.forward", pager.next)
            }
            .buttonStyle(.glass)
            .controlSize(.extraLarge)
        }
        .padding(.bottom, 8)
    }

    private func step(_ title: String, _ symbol: String, _ id: String?) -> some View {
        Button(title, systemImage: symbol) { if let id { Task { await page.press(id: id) } } }
            .labelStyle(.iconOnly)
            .disabled(id == nil)
    }
}

private struct PageImage: View {
    let url: URL
    let name: String
    let load: (URL) async -> UIImage?
    @State private var image: UIImage?
    @State private var failed = false

    /// ページの図を絵にしたもの
    private var drawn: UIImage? {
        guard url.scheme == "data", let comma = url.absoluteString.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(url.absoluteString[comma...].dropFirst())).flatMap { UIImage(data: $0, scale: 3) }
    }

    var body: some View {
        Group {
            if let image = image ?? drawn {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: image.size.width)
                    .accessibilityLabel(name.isEmpty ? "画像" : name)
            } else if failed {
                Text(name.isEmpty ? "画像を読み込めませんでした" : name).foregroundStyle(.secondary)
            } else { ProgressView().frame(maxWidth: .infinity) }
        }
        .task(id: url) {
            guard drawn == nil else { return }
            image = await load(url)
            failed = image == nil
        }
    }
}

/// ページに埋め込まれた PDF などの文書
private struct FileRow: View {
    let url: URL
    let name: String
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            HStack {
                Label { Text(name).foregroundStyle(Color.primary) } icon: { OpticalSymbol("doc.text") }
                Spacer()
                OpticalSymbol("chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Color(.tertiaryLabel)).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .sheet(isPresented: $isOpen) {
            NavigationStack {
                RemoteFileView(url: url, name: name.contains(".") ? name : "\(name).\(url.pathExtension.isEmpty ? "pdf" : url.pathExtension)", web: nil, isSheet: true)
                    .navigationTitle(name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる", systemImage: "xmark", role: .close) { isOpen = false } } }
            }
        }
    }
}

/// WebClass や学務システムのページ1つを、アプリの部品で開く画面
struct LivePageScreen: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let subtitle: String
    let controller: WebController
    /// 履歴で戻れるか。学務システムは、戻ると手続きの順番が崩れる
    let allowsBack: Bool
    let start: () async -> Void
    @State private var page: LivePage
    @State private var showsWeb = false

    init(title: String, subtitle: String, controller: WebController, allowsBack: Bool, start: @escaping () async -> Void) {
        (self.title, self.subtitle, self.controller, self.allowsBack, self.start) = (title, subtitle, controller, allowsBack, start)
        _page = State(initialValue: LivePage { controller.top })
    }

    private var canGoBack: Bool { allowsBack ? controller.canGoBack : controller.stack.count > 1 }

    var body: some View {
        NavigationStack {
            Group {
                if showsWeb {
                    WebStack(controller: controller).ignoresSafeArea(edges: .bottom)
                } else {
                    LivePageList(page: page, loadImage: controller.image, title: title)
                }
            }
            .modifier(WebContainer(controller: controller))
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる", systemImage: "xmark", role: .close) { dismiss() }
                }
                if canGoBack {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("前のページ", systemImage: "chevron.backward") {
                            page.begin()
                            if allowsBack { controller.back() } else { controller.closeTop() }
                        }
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Menu("その他", systemImage: "ellipsis") {
                        if allowsBack { Button("再読み込み", systemImage: "arrow.clockwise") { page.begin(); controller.top?.reload() } }
                        Button(showsWeb ? "アプリの表示に戻す" : "元のページを表示", systemImage: showsWeb ? "list.bullet.rectangle" : "globe") { showsWeb.toggle() }
                    }
                }
            }
            // 動く教材は部品に分けると動かなくなるので、ページのまま見せる
            .task {
                while !Task.isCancelled, !showsWeb {
                    try? await Task.sleep(for: .seconds(1.5))
                    if let view = controller.top, (try? await view.callAsyncJavaScript(EmbedScripts.player, arguments: [:], in: nil, contentWorld: .page)) as? Bool == true { showsWeb = true }
                }
            }
        }
        .task {
            controller.savesFiles = true
            await start()
            await page.follow()
        }
    }
}

/// 日付か時刻の欄。空のままにもできる
private struct DateField: View {
    let title: String
    let isTime: Bool
    @Binding var text: String

    private var formatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = isTime ? "HH:mm" : "yyyy-MM-dd"
        return f
    }

    var body: some View {
        if let date = formatter.date(from: text) {
            HStack {
                DatePicker(title, selection: Binding { date } set: { text = formatter.string(from: $0) },
                           displayedComponents: isTime ? .hourAndMinute : .date)
                Button("消去", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
            }
        } else {
            Button { text = formatter.string(from: .now) } label: {
                LabeledContent { Text(isTime ? "時刻を選ぶ" : "日付を選ぶ").foregroundStyle(.tint) } label: { Text(title).foregroundStyle(Color.primary) }
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
        }
    }
}

/// 端末に保存したファイルを表示するシート
struct SavedFileSheet: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL

    var body: some View {
        NavigationStack {
            SavedFileView(url: url)
                .navigationTitle(url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("閉じる", systemImage: "xmark", role: .close) { dismiss() } }
                    ToolbarItem(placement: .topBarLeading) { ShareLink("共有", item: url) }
                }
        }
    }
}
