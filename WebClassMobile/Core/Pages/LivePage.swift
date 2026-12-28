import SwiftUI
import WebKit

/// ページから読み取った部品。SwiftUI の部品に置き換えて表示する
struct PageBlock: Decodable, Hashable, Identifiable {
    enum Kind: String, Decodable { case heading, text, alert, control, table, image, media, embed, file, live }
    struct Cell: Decodable, Hashable { let head: String; let blocks: [PageBlock] }
    struct Row: Decodable, Hashable, Identifiable { let id: String; let cells: [Cell] }
    let id: String
    let kind: Kind
    var runs: [TextRun]?
    var control: PageControl?
    var rows: [Row]?
    var url: String?
    /// 動画か音声か
    var media: MediaKind?
    /// 埋め込みが置かれていたページと、そこでの大きさ
    var base: String?
    var width: Double?
    var height: Double?

    var text: String { (runs ?? []).map(\.text).joined() }
}

struct PageControl: Decodable, Hashable, Identifiable {
    enum Kind: String, Decodable { case text, number, date, time, multiline, password, radio, checkbox, select, file, button, link }
    struct Option: Decodable, Hashable { let value: String; let label: String }
    let id: String
    let kind: Kind
    let label: String
    let value: String
    let options: [Option]
    let disabled: Bool
    let maxLength: Int?
    /// 項目名がなく、表の行の内容を名前にしたもの。画面には行がそのまま出ているので、読み上げにだけ使う
    let namedByRow: Bool
    /// 押すと、ページが自分で確認を出す
    let asksItself: Bool

    /// 押すと内容が登録されたり消えたりするもの。押す前に確かめる
    var isConsequential: Bool {
        guard !asksItself, kind == .button || kind == .link else { return false }
        if label.contains(/確認表|通知書|検索|一覧|戻る|表示|ダウンロード/) { return false }
        return label.contains(/申請|登録|提出|送信|削除|確定|採点|回答|投稿|書き込|書込|保存|更新|変更|取消|取り消|実行|終了|参加|退出/)
    }
    var isDestructive: Bool { label.contains(/削除|取消|取り消/) }
}

/// 学務システムの一覧に付く、ページ送りと表示件数。1ページに収まるときは出さない
struct PagePager: Decodable, Equatable {
    let page, pages: Int
    /// 押せないときは nil
    let previous, next: String?
    let field, go: String
    let size: PageControl?
    let apply: String?
}

struct PageContent: Decodable, Equatable {
    /// 別のページに移ったことを見分ける印
    let token: String
    let title: String
    let ready: Bool
    let blocks: [PageBlock]
    var pager: PagePager?
}

/// WebClass や学務システムのページを裏で開いたまま、内容を読み取り、操作を本物の部品に伝える。
/// 送信の手順やページの検査は、元のページのものがそのまま働く
@Observable
final class LivePage {
    private(set) var content: PageContent?
    /// 操作に応じてページが変わるのを待っている
    private(set) var isWorking = true
    /// 入力した内容。ページが変わるまで、ページの値より優先する
    private(set) var edits: [String: String] = [:]
    var errorMessage: String?

    @ObservationIgnored private let view: () -> WKWebView?
    @ObservationIgnored private var last = ""
    @ObservationIgnored private var actedAt = Date.now
    @ObservationIgnored private var pushes: [String: Task<Void, Never>] = [:]

    init(view: @escaping () -> WKWebView?) { self.view = view }

    var webView: WKWebView? { view() }
    /// 図を大きく開くときのページの最小の幅。問題のページは、狭くすると別のページに移る
    @ObservationIgnored var leastWidth = 0.0

    func value(_ control: PageControl) -> String { edits[control.id] ?? control.value }

    /// 画面に出ている間、ページの変化を追いかける
    func follow() async {
        while !Task.isCancelled {
            await read()
            try? await Task.sleep(for: .milliseconds(content == nil || isWorking ? 250 : 800))
        }
    }

    private func read() async {
        guard let view = view(), view.url != nil else { return }
        let loading = view.isLoading
        guard let json = try? await view.callAsyncJavaScript(LivePageScripts.read, arguments: [:], in: nil, contentWorld: .defaultClient) as? String,
              let next = try? JSONDecoder().decode(PageContent.self, from: Data(json.utf8)) else { return }
        if json != last, next.ready || !next.blocks.isEmpty {
            // 移動の途中の空のページで、今の内容を消さない
            guard next.ready || content == nil else { return }
            last = json
            if content?.token != next.token { edits = [:] }
            content = next
            if !loading { isWorking = false }
        } else if !loading, next.ready, Date.now.timeIntervalSince(actedAt) > 1.2 {
            if content == nil { content = next }
            isWorking = false
        }
    }

    func set(_ control: PageControl, _ value: String) {
        edits[control.id] = value
        // 入力した順にページへ伝える
        let previous = pushes[control.id]
        previous?.cancel()
        pushes[control.id] = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            _ = await run(LivePageScripts.set, ["id": control.id, "value": value])
        }
    }

    func press(_ control: PageControl) async { await press(id: control.id) }

    /// 値を入れてから押す。ページ番号や表示件数を選んだら、すぐに移る
    func apply(_ value: String, to field: String, press button: String) async {
        guard !isWorking else { return }
        guard await run(LivePageScripts.set, ["id": field, "value": value]) else { return }
        await press(id: button)
    }

    func press(id: String) async {
        guard !isWorking else { return }
        begin()
        // 直前の入力が届く前に送信しない
        for task in pushes.values { await task.value }
        for (field, value) in edits { _ = await run(LivePageScripts.set, ["id": field, "value": value]) }
        guard await run(LivePageScripts.press, ["id": id]) else {
            isWorking = false
            errorMessage = "ページの内容が変わっていたため、操作できませんでした。もう一度お試しください。"
            return
        }
    }

    func attach(_ url: URL, to control: PageControl) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count <= 30_000_000 else {
            errorMessage = "ファイルを読み込めないか、大きすぎます(30 MB まで)。"
            return
        }
        guard await run(LivePageScripts.attach, ["id": control.id, "name": url.lastPathComponent, "data": data.base64EncodedString()]) else {
            errorMessage = "ページがファイルを受け付けませんでした。"
            return
        }
        edits[control.id] = url.lastPathComponent
    }

    /// 読み込みを始めたときや、戻るとき
    func begin() {
        actedAt = .now
        isWorking = true
    }

    private func run(_ script: String, _ arguments: [String: Any]) async -> Bool {
        (try? await view()?.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .defaultClient) as? Bool) ?? false
    }
}
