import SwiftUI

/// 色のついた記号と文字を詰めて並べる。色だけに頼らず、必ず文字を添える
struct MarkedText: View {
    let text: String
    let symbol: String
    let color: Color
    init(_ text: String, symbol: String, color: Color) { (self.text, self.symbol, self.color) = (text, symbol, color) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            OpticalSymbol(symbol).foregroundStyle(color).accessibilityHidden(true)
            // 注意や完了を表す色のない状態は、題名より控えめにする
            Text(text).foregroundStyle(color == .secondary ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        }
    }
}

/// 先生と教室のような短い事実を、記号でつながずに間隔を空けて並べる。入りきらなければ縦に並べる
struct FactLine: View {
    let facts: [String]
    /// 検索で目立たせる語
    let words: [String]
    init(_ facts: [String], words: [String] = []) { (self.facts, self.words) = (facts.filter { !$0.isEmpty }, words) }

    var body: some View {
        if !facts.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { ForEach(facts, id: \.self) { Text($0.highlighted(words)).lineLimit(1) } }
                VStack(alignment: .leading, spacing: 2) { ForEach(facts, id: \.self) { Text($0.highlighted(words)) } }
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

/// 提出や回答の画面の先頭に出す、締切と残り
struct DeadlineLine: View {
    let end: Date

    var body: some View {
        RowLayout { Text("\(end.deadlineDate)まで").foregroundStyle(.secondary) } detail: {
            if end.isUrgent {
                MarkedText(end.deadlineLabel, symbol: "clock.badge.exclamationmark.fill", color: .red).fontWeight(.semibold)
            } else { Text(end.deadlineLabel).foregroundStyle(.secondary) }
        }
        .font(.subheadline)
    }
}

/// 一覧の見出し。右側に補足か「すべて表示」を置く
struct ListHeader<Detail: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    @ViewBuilder var detail: Detail
    init(_ title: String, @ViewBuilder detail: () -> Detail) { (self.title, self.detail) = (title, detail()) }

    var body: some View {
        // 大きな文字サイズでは、右側の情報を下に折り返す
        let stacks = typeSize.isAccessibilitySize
        let layout = stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        layout {
            Text(title).accessibilityAddTraits(.isHeader)
            if !stacks { Spacer() }
            detail.font(.subheadline).foregroundStyle(.secondary).buttonStyle(HeaderButtonStyle(leading: stacks ? 0 : 20))
        }
    }
}

private struct HeaderButtonStyle: ButtonStyle {
    let leading: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.tint)
            .opacity(configuration.isPressed ? 0.4 : 1)
            .padding(.vertical, 12).padding(.leading, leading)
            .contentShape(.rect)
            .padding(.vertical, -12)
    }
}

/// 大きな文字サイズでは、右側の情報を下に折り返す
struct RowLayout<Main: View, Detail: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var main: Main
    @ViewBuilder var detail: Detail

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) { main; detail }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                main.frame(maxWidth: .infinity, alignment: .leading)
                detail.layoutPriority(1)
            }
        }
    }
}

/// 資料と掲示板は次の画面に進み、レポートやテストは専用の画面で開く
struct ItemLink<Content: View>: View {
    @Environment(AppModel.self) private var model
    let item: CourseItem
    @ViewBuilder var content: Content

    var body: some View {
        Group {
            if item.isMaterial || item.isForum, item.canOpen {
                NavigationLink(value: item) { content }
            } else {
                Button { model.start(item) } label: { content }
                    .accessibilityHint(item.opensSubmission ? "提出画面を開きます" : item.opensQuiz ? "問題を開きます" : item.canOpen ? "ページを開きます" : "")
            }
        }
        .disabled(!item.canOpen)
    }
}

extension AppModel {
    /// 種類に合った画面で課題を開く
    func start(_ item: CourseItem) {
        if item.opensSubmission { submit(item) } else if item.opensQuiz { startQuiz(item) } else { open(.item(item)) }
    }
}

/// ログイン切れや更新の失敗を、操作を止めずに一覧の先頭で伝える
struct StatusSection: View {
    @Environment(AppModel.self) private var model
    private let login = WebClassLogin.shared

    var body: some View {
        if model.auth == .signedOut, model.isLoadingHome {
            Section {
                HStack(spacing: 12) { ProgressView(); Text("ログインしています") }.accessibilityElement(children: .combine)
            }
        } else if model.auth == .signedOut {
            Section {
                Button("ログイン") { Task { await model.signInAgain() } }
                if !login.isSaved { Button("自動ログインを設定") { model.setsLogin = true } }
            } header: {
                Label("ログインが必要です", optical: "person.crop.circle.badge.exclamationmark")
            } footer: {
                Text(login.problem.map { "自動ログインを止めています。\n\($0)" } ?? "前回取得した内容を表示しています。")
            }
        } else if let error = model.refreshError {
            Section {
                Button("もう一度試す") { Task { login.retryNow(); await model.refresh() } }
            } header: {
                Label("更新できませんでした", optical: "exclamationmark.triangle")
            } footer: {
                Text(error)
            }
        }
    }
}

/// 一覧と同じ左右の余白。システムは幅の広い iPhone で 20pt を使う
private struct ListMargin: ViewModifier {
    @State private var margin: CGFloat = 16
    func body(content: Content) -> some View {
        content.padding(.horizontal, margin).frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { margin = $0 >= 414 ? 20 : 16 }
    }
}

extension ShapeStyle where Self == Color {
    /// 主ボタンの地の色。暗い画面でも、白い文字が読める濃さを保つ
    static var prominent: Color {
        Color(UIColor { traits in
            (UIColor(named: "AccentColor") ?? .systemBlue).resolvedColor(with: traits.modifyingTraits { $0.userInterfaceStyle = .light })
        })
    }
}

extension View {
    /// 一覧の上下に置く切り替えやボタンを、一覧の左右の端にそろえる
    func listMargin() -> some View { modifier(ListMargin()) }

    /// 見出しのない一覧の上には見出し1つ分の空きができるので、見出しのある一覧と同じ間隔に詰める
    func tightTop() -> some View { contentMargins(.top, 10, for: .scrollContent) }

    /// 補足のない行も、題名と補足の2行がある行と同じ高さにする
    func twoLineHeight() -> some View {
        ZStack(alignment: .leading) {
            VStack(alignment: .leading, spacing: 2) { Text(" "); Text(" ").font(.subheadline) }.hidden()
            self
        }
    }

    /// 一覧に重ねる、空や失敗、読み込み中の表示。重ねると一覧の背景が白に変わるので、いつもの灰色を保つ
    func stateOverlay<State: View>(@ViewBuilder _ state: () -> State) -> some View {
        let state = state()
        return scrollContentBackground(.hidden).background(Color(.systemGroupedBackground)).overlay { state }
    }

    /// 画面の下に浮かぶ、Liquid Glass の主ボタン
    func startBar(_ title: String, isBusy: Bool = false, isEnabled: Bool = true, action: @escaping () -> Void) -> some View {
        safeAreaBar(edge: .bottom) {
            VStack {
                Button(action: action) {
                    Group { if isBusy { ProgressView() } else { Text(title) } }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent).tint(.prominent)
                .controlSize(.extraLarge)
                .disabled(isBusy || !isEnabled)
            }
            .frame(maxWidth: 480)
            .listMargin()
            .padding(.bottom, 8)
        }
    }

    func courseDestination() -> some View {
        navigationDestination(for: Course.self) { CourseView(course: $0) }
            .navigationDestination(for: CourseItem.self) { if $0.isForum { ForumView(item: $0) } else { MaterialView(item: $0) } }
            .navigationDestination(for: ForumTopicRoute.self) { ForumTopicView(route: $0) }
            .navigationDestination(for: MaterialPageRoute.self) { MaterialPageView(item: $0.item, page: $0.page, title: $0.title) }
            .navigationDestination(for: CourseTools.self) { CourseToolsView(course: $0.course) }
            .navigationDestination(for: CourseTool.self) { CourseToolView(tool: $0) }
            .navigationDestination(for: CourseAttendanceRoute.self) { CourseAttendanceDetailView(route: $0) }
            .navigationDestination(for: TimelinePostRoute.self) { TimelinePostView(route: $0) }
            .navigationDestination(for: MessagesRoute.self) { MessagesView(course: $0.course) }
            .navigationDestination(for: MessageRoute.self) { MessageView(route: $0) }
            .navigationDestination(for: AllNotices.self) { _ in NoticesView() }
            .navigationDestination(for: Notice.self) { NoticeView(notice: $0) }
    }
}
