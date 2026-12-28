import Foundation

/// 回答ページにある、提出済みのファイル
struct ReportFile: Codable, Hashable {
    /// WebClass が提出のたびに付ける番号。空ならファイルは提出されていない
    let id: String
    let name: String
}

/// レポートの提出ページ
struct ReportPage: Decodable {
    /// info = 開始前の説明 / form = 提出欄 / unsupported = アプリでは扱えない形
    let state: String
    let note: [TextRun]
    let canStart: Bool
    /// 課題文に画像などが含まれる
    let hasMedia: Bool
    let media: [QuizMedia]
    /// 課題文の読み込みが終わったか
    let ready: Bool
    /// ファイルの大きさや形式の条件。WebClass の文のまま
    let tips: [String]
    /// すでに提出済みで、送ると前のファイルと置き換わる
    let overwrites: Bool

    /// 条件の文から読み取った上限のバイト数
    var maxBytes: Int? {
        tips.compactMap { tip -> Int? in
            guard let m = tip.firstMatch(of: /([0-9]+(?:\.[0-9]+)?)\s*(KB|MB|GB)/), let value = Double(m.1) else { return nil }
            let unit: Double = switch m.2 { case "KB": 1024; case "MB": 1_048_576; default: 1_073_741_824 }
            return Int(value * unit)
        }.min()
    }

    /// 「型式のファイルのみ -> PDF」のような条件から、確実にわかる形式だけを読み取る
    var allowedExtensions: Set<String>? {
        guard let list = tips.first(where: { $0.contains("->") })?.components(separatedBy: "->").last else { return nil }
        let known: [String: Set<String>] = [
            "PDF": ["pdf"], "WORD": ["doc", "docx"], "EXCEL": ["xls", "xlsx"], "POWERPOINT": ["ppt", "pptx"], "ZIP": ["zip"],
        ]
        let names = list.uppercased().split { !$0.isLetter }.map(String.init)
        guard !names.isEmpty, names.allSatisfy({ known[$0] != nil }) else { return nil }
        return names.reduce(into: []) { $0.formUnion(known[$1]!) }
    }
}

/// 提出するファイル。選んだ時点で写しを取り、元のファイルが変わっても影響を受けないようにする
struct PickedFile: Equatable {
    let url: URL
    let name: String
    let bytes: Int

    /// アプリから送れる大きさの上限
    static let limit = 100 * 1_048_576

    init(copying source: URL) throws {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let folder = URL.temporaryDirectory.appending(path: "submission/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // 濁点が分かれた名前は、WebClass で文字化けすることがある
        name = source.lastPathComponent.precomposedStringWithCanonicalMapping
        url = folder.appending(path: name)
        try FileManager.default.copyItem(at: source, to: url)
        LocalStore.protect(url)
        bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: URL.temporaryDirectory.appending(path: "submission"))
    }

    var sizeText: String { bytes.formatted(.byteCount(style: .memory)) }

    /// 送る前にわかる問題。なければ nil
    func problem(for page: ReportPage) -> String? {
        if bytes == 0 { return "ファイルが空です。別のファイルを選んでください。" }
        if bytes > min(page.maxBytes ?? Self.limit, Self.limit) {
            let limit = min(page.maxBytes ?? Self.limit, Self.limit).formatted(.byteCount(style: .memory))
            return "ファイルが大きすぎます。上限は \(limit) です。"
        }
        if let allowed = page.allowedExtensions, !allowed.contains(url.pathExtension.lowercased()) {
            return "受け付けていない形式です。\(allowed.sorted().joined(separator: "、")) のファイルを選んでください。"
        }
        return nil
    }
}

/// レポート1件の提出。開いてから閉じるまで、専用の WebView で WebClass のページを保つ
@Observable
final class ReportSubmission: Identifiable {
    enum Phase: Equatable {
        case loading(String)
        case intro, form
        /// WebClass が受け取る前に断った。送り直してよい
        case rejected(String)
        case arrived(String)
        /// 送ったが、新しいファイルが回答ページに見つからない
        case missing
        /// 送ったが、通信などの理由で確かめられない
        case unknown
        case failed(String)
        case unsupported
    }

    let item: CourseItem
    private(set) var phase = Phase.loading(ReportSubmission.opening)
    private(set) var note: [TextRun] = []
    private(set) var page: ReportPage?
    /// すでに提出してあるファイル
    private(set) var previous: [ReportFile] = []
    /// 「開始」を押したか
    private(set) var started = false
    /// WebClass が開始前の説明を出さずに、提出ページを直接開いた。利用の記録はもう付いている
    private(set) var skippedInfo = false
    @ObservationIgnored private var opened: ReportPage?
    /// 送信を始めたか。始めたら同じ画面から送り直さない
    private(set) var sent = false

    @ObservationIgnored let client = WebClassClient(isMain: false)

    /// 選択や文章で答えるレポート。始めた後は、自習やテストと同じ画面で答える
    private(set) var quiz: QuizSession?
    @ObservationIgnored private var history: [QuizResultLink]?

    init(item: CourseItem) { self.item = item }

    var isBusy: Bool { if case .loading = phase { true } else { false } }
    /// まだ課題の説明を読んでいる途中
    var isOpening: Bool { phase == .loading(Self.opening) }
    private static let opening = "提出ページを開いています"
    var arrivedName: String? { if case .arrived(let name) = phase { name } else { nil } }

    func open() async {
        phase = .loading(Self.opening)
        do {
            var known: ReportCheck?
            if item.execCount == 0 {
                history = []
            } else if let id = item.contentsID {
                history = try? await client.quizResults(courseID: item.courseID, contentsID: id, reopens: true)
                if history?.isEmpty == false { known = try? await client.report(courseID: item.courseID, contentsID: id) }
                // 前回の結果にファイルの欄がなければ、ファイルを1つ出す形のレポートではない
                if let known, known.state == .unclear, (known.files ?? []).isEmpty {
                    quiz = QuizSession(item: item, client: client)
                    return
                }
            }
            let (page, files) = try await client.openReport(item, known: known)
            previous = files
            skippedInfo = page.state != "info"
            opened = skippedInfo ? page : nil
            if skippedInfo {
                note = []
                phase = .intro
                // 制限時間が動いているときだけは、すぐに問題を見せる
                if page.state == "unsupported", (try? await client.currentQuiz())?.limitLeft != nil { await start() }
            } else {
                show(page)
            }
        } catch { fail(error) }
    }

    /// WebClass の「開始」を押す。利用回数が1回増える
    func start() async {
        guard phase == .intro else { return }
        phase = .loading("課題を読み込んでいます")
        started = true
        do {
            let page = if let opened { opened } else { try await client.startReport() }
            if page.state == "unsupported" {
                let quiz = QuizSession(item: item, client: client)
                self.quiz = quiz
                await quiz.adopt(history: history)
            } else {
                show(page)
            }
        } catch { fail(error) }
    }

    func send(_ file: PickedFile) async {
        guard let page, !sent, file.problem(for: page) == nil else { return }
        phase = .loading("提出しています。\n通信が遅いと数分かかることがあります。")
        do {
            try await client.attach(file)
            sent = true
            try await client.sendReport(allowsOverwrite: page.overwrites, bytes: file.bytes)
        } catch ClientError.rejected(let message) {
            sent = false
            phase = .rejected(message)
            return
        } catch {
            // 送信の途中で失敗したときは、届いた可能性があるので必ず確かめる
            if !sent { return fail(error) }
        }
        await confirm()
    }

    /// 回答ページを読み、送信前になかったファイルがあるかを確かめる。送り直しはしない
    func confirm() async {
        phase = .loading("届いたかを確認しています")
        let old = Set(previous.map(\.id))
        var wasRead = false
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
            guard let id = item.contentsID,
                  let check = try? await client.report(courseID: item.courseID, contentsID: id) else { continue }
            wasRead = true
            if let new = check.files?.first(where: { !$0.id.isEmpty && !old.contains($0.id) }) {
                phase = .arrived(new.name)
                return
            }
        }
        phase = wasRead ? .missing : .unknown
    }

    private func show(_ page: ReportPage) {
        switch page.state {
        case "info":
            note = page.note
            phase = page.canStart ? .intro : .unsupported
        case "form":
            started = true
            self.page = page
            phase = .form
        default:
            started = true
            phase = .unsupported
        }
    }

    private func fail(_ error: Error) {
        if case ClientError.unsupported = error { phase = .unsupported } else { phase = .failed(error.localizedDescription) }
    }
}
