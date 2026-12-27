import Foundation

struct QuizMedia: Decodable, Hashable {
    enum Kind: String, Decodable { case audio, image, video, embed }
    let kind: Kind
    let url: String
}

/// 回答欄ひとつ
struct QuizField: Decodable, Hashable, Identifiable {
    enum Kind: String, Decodable { case text, radio, checkbox, select }
    struct Option: Decodable, Hashable {
        let value: String
        let label: String
        /// 選択肢が図や音声のとき
        let media: [QuizMedia]
    }
    let name: String
    let kind: Kind
    let options: [Option]
    /// ページを開いたときの回答。文章は1つ、選択は選んだ数だけ入る
    let values: [String]
    let minLength: Int?
    let maxLength: Int?
    let multiline: Bool
    /// 文章の欄の種類。number なら数字を入れる
    let input: String?
    var id: String { name }

    /// WebClass と同じ数え方の文字数
    static func length(_ text: String) -> Int { text.replacingOccurrences(of: "\r\n", with: "\n").utf16.count }

    func isWithinLimit(_ values: [String]) -> Bool {
        guard kind == .text, let text = values.first, !text.isEmpty else { return true }
        let count = Self.length(text)
        return count <= maxLength ?? .max && count >= minLength ?? 0
    }
}

/// 自習・テスト・アンケートの1ページ
struct QuizPage: Decodable {
    struct Number: Decodable, Hashable { let number: Int; let answered: Bool }
    /// info = 開始前の説明 / question = 問題 / login = ログイン切れ / closed = 問題のページがもうない
    let state: String
    let note: [TextRun]
    let canStart: Bool
    let ready: Bool
    /// アプリの画面で正しく表示して回答できる
    let supported: Bool
    /// 表示できないときの理由
    let reason: String
    /// 制限時間と締切までの残り秒数。ないときは nil
    let limitLeft: Double?
    let deadlineLeft: Double?
    let page: Int
    let pages: [Number]
    let hasNext: Bool
    let hasPrevious: Bool
    let canSave: Bool
    /// 1問ごとに答え合わせをする一問一答。「次へ」は答え合わせの後に出る
    let canCheck: Bool
    /// 番号を選んで別の問題に移れる
    let canJump: Bool
    /// 一問一答の答え合わせ。回答欄はもうない
    let review: Review?
    /// 1問ごとに答え合わせをする形式か
    var isDrill: Bool { canCheck || review != nil }
    /// 最後のボタンの名前。テストは「採点」、アンケートは「終了」など
    let gradeLabel: String
    let points: String
    let media: [QuizMedia]
    let fields: [QuizField]
    /// 説明文、図や音声、回答欄の並び。どれか一つだけが入る
    let layout: [Part]

    struct Part: Decodable, Hashable { let text: String?; let field: String?; let media: QuizMedia? }

    struct Review: Decodable, Hashable {
        struct Option: Decodable, Hashable { let text: String; let isMine, isCorrect: Bool; let note: String; let media: [QuizMedia] }
        /// ○ × など、WebClass の表示のまま
        let mark: String
        let options: [Option]
        /// 選択肢のない問題での自分の回答
        let mine: [TextRun]
        /// 選択肢と結び付けられない正解
        let correct: String
        let note: [TextRun]
        let media: [QuizMedia]
    }

    /// 回答欄の前後に置かれた説明
    enum Lead: Hashable { case text(String), media(QuizMedia) }

    /// 回答欄と、その直前に書かれた説明
    var rows: [(lead: [Lead], field: QuizField)] {
        var rows: [([Lead], QuizField)] = [], start = 0
        for (index, part) in layout.enumerated() {
            guard let field = fields.first(where: { $0.name == part.field }) else { continue }
            rows.append((Self.leads(layout[start..<index]), field))
            start = index + 1
        }
        return rows
    }
    /// 最後の回答欄より後に書かれた説明
    var closing: [Lead] {
        Self.leads(layout[(layout.lastIndex { $0.field != nil }.map { $0 + 1 } ?? 0)...])
    }
    /// 続いた文章は1つにまとめる
    private static func leads(_ parts: ArraySlice<Part>) -> [Lead] {
        parts.reduce(into: []) { result, part in
            if let media = part.media { result.append(.media(media)) }
            guard let text = part.text else { return }
            if case .text(let last) = result.last { result[result.count - 1] = .text(last + "\n" + text) } else { result.append(.text(text)) }
        }
    }
}

struct QuizResultLink: Decodable, Hashable {
    let id: String
    let href: String
    /// 一覧の行の文字。日時や点が変わったことを見分ける
    let row: String
}

struct QuizResult: Decodable, Hashable {
    struct Fact: Decodable, Hashable { let label: String; let value: String }
    struct Question: Decodable, Hashable, Identifiable {
        let number: Int
        /// ○ × 未 △ など、WebClass の表示のまま
        let mark: String
        let points: String
        let href: String
        var id: Int { number }
    }
    let facts: [Fact]
    let message: String
    let questions: [Question]

    var score: String? {
        guard let value = facts.first(where: { $0.label == "得点" })?.value else { return nil }
        guard let m = value.wholeMatch(of: /([\d.]+)\s*\/\s*([\d.]+)\s*点?/) else { return value }
        return "\(m.1) / \(m.2)点"
    }
    /// 先生がまだ1問も採点していない
    var isWaiting: Bool { !questions.isEmpty && questions.allSatisfy { $0.mark == "未" } }
    var others: [Fact] {
        facts.filter { $0.label != "得点" && !(isWaiting && $0.label == "得点率") }.map { fact in
            // 00:14:03 のような長さは、時刻と見分けられる書き方にする
            guard fact.label.contains("時間"), let time = fact.value.wholeMatch(of: /(\d+):(\d\d):(\d\d)/),
                  let h = Int(time.1), let m = Int(time.2), let s = Int(time.3) else { return fact }
            return Fact(label: fact.label, value: h > 0 ? "\(h)時間\(m)分" : m > 0 ? "\(m)分\(s)秒" : "\(s)秒")
        }
    }
}

struct QuizAnswer: Decodable, Hashable {
    struct Part: Decodable, Hashable { let title: String; let text: [TextRun] }
    let status: String
    let points: String
    let parts: [Part]
    let media: [QuizMedia]

    /// 問題文と選択肢
    var question: String { parts.first { $0.title == "問題" }?.plain ?? "" }
    /// WebClass が公開している正解と解説
    var solutions: [Part] {
        parts.filter { part in
            // 先生が採点する問題では、正解の欄に採点の状況やコメントが書かれる
            part.title.contains(/正解|正答|解答例|模範|解説/) && !["採点済みです", "この問題は先生が採点します"].contains { part.plain.squeezed.hasPrefix($0) }
        }
    }
    /// 先生が採点する問題で、正解の欄に書かれるコメント
    var comment: String {
        guard let part = parts.first(where: { $0.title.contains(/正解|正答/) }) else { return "" }
        return part.plain.components(separatedBy: "【先生からのコメント】").dropFirst().joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// 問題文から、回答の形式と字数制限の行を分けたもの
    var asked: (text: [TextRun], limit: String) {
        let part = parts.first { $0.title == "問題" }
        guard let part, part.text.allSatisfy({ $0.href == nil }) else { return (part?.text ?? [], "") }
        var lines = part.plain.components(separatedBy: "\n"), limit = ""
        while let last = lines.last?.trimmingCharacters(in: .whitespaces) {
            if last.hasPrefix("字数制限") {
                limit = last.matches(of: /(最小|最大)\s*([\d,]+)\s*文字/).map { "\($0.output.1)\($0.output.2)文字" }.joined(separator: "、")
            } else if !last.isEmpty, last != "[記述式]" { break }
            lines.removeLast()
        }
        return (lines.isEmpty ? [] : [TextRun(text: lines.joined(separator: "\n"), href: nil)], limit)
    }

    struct Choice: Hashable { let text: String; let isMine, isCorrect: Bool }

    /// 番号のついた選択肢と、選んだもの、正解。どれか1行でも選択肢と合わなければ、元の文章のまま見せる
    var choices: (question: String, list: [Choice])? {
        guard let mine, parts.allSatisfy({ $0.text.allSatisfy { $0.href == nil } }) else { return nil }
        func rows(_ text: String) -> [String] {
            text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "・• ").union(.whitespaces)) }.filter { !$0.isEmpty }
        }
        var lines = question.components(separatedBy: "\n")
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        let number = { (line: String) in line.trimmingCharacters(in: .whitespaces).firstMatch(of: /^(\d{1,2})[.．]\s*\S/).flatMap { Int($0.output.1) } }
        let options = Array(lines.reversed().prefix { number($0) != nil }.reversed())
        guard options.count > 1, options.compactMap(number) == Array(1...options.count) else { return nil }
        let names = options.map { $0.trimmingCharacters(in: .whitespaces) }
        let key = parts.first { $0.title.contains(/正解|正答/) }
        let chosen = rows(mine.plain) == ["未解答"] ? [] : rows(mine.plain), correct = key.map { rows($0.plain) } ?? []
        guard Set(names).count == names.count, (chosen + correct).allSatisfy(names.contains) else { return nil }
        let text = lines.dropLast(options.count).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, names.map { Choice(text: $0, isMine: chosen.contains($0), isCorrect: correct.contains($0)) })
    }

    /// 選択肢の並びが受けるたびに変わっても、同じ問題とわかる文字
    var identity: String {
        guard let (text, list) = choices else { return question.squeezed }
        return ([text] + list.map(\.text.unnumbered).sorted()).joined(separator: "|").squeezed
    }

    /// 自分の前回の回答
    var mine: Part? { parts.first { $0.title.contains("回答") && !$0.title.contains(/正解|正答/) } }
    var isCorrect: Bool { status.hasPrefix("正解") }
    var isWaiting: Bool { status.contains("採点されていません") }
    /// 答えとして見せられる内容があるか。正解が非公開でも、正解した自分の回答は答えになる
    var isDisclosed: Bool { !solutions.isEmpty || (isCorrect && mine != nil) }
}

extension QuizResultLink {
    /// 行に書かれた日時。並べて比べるために使う
    var title: String? {
        guard let m = day.wholeMatch(of: /\d{4}-(\d\d)-(\d\d) (\d\d):(\d\d):\d\d/), let month = Int(m.1), let date = Int(m.2), let hour = Int(m.3) else { return nil }
        return "\(month)月\(date)日 \(hour):\(m.4)"
    }
    var day: String { row.firstMatch(of: /\d{4}-\d\d-\d\d \d\d:\d\d:\d\d/).map { String($0.output) } ?? "" }
}

extension String {
    /// 選択肢の先頭の番号を除いた文字
    var unnumbered: String { trimmingCharacters(in: .whitespaces).replacing(/^\d{1,2}[.．]\s*/, with: "") }
}

private extension String {
    /// 空白と改行を除いた文字。同じ回答かを比べる
    var squeezed: String { filter { !$0.isWhitespace } }
}

extension QuizAnswer.Part {
    var plain: String { text.map(\.text).joined() }
}

extension [QuizResultLink] {
    /// WebClass の一覧の順番によらず、新しい順にする。日時が読めないものは元の順のまま
    var newestFirst: [QuizResultLink] {
        enumerated().sorted { ($1.element.day, $0.offset) < ($0.element.day, $1.offset) }.map(\.element)
    }
}

/// 前回までの結果で公開された、1問分の答え
struct DisclosedAnswer: Identifiable {
    let number: Int
    let answer: QuizAnswer
    var id: String { "\(number)|\(answer.question)" }
}

/// 自習・テスト・アンケート1件。閉じるまで専用の WebView で WebClass のページを保つ
@Observable
final class QuizSession: Identifiable {
    enum Phase: Equatable {
        case loading(String)
        case intro, question
        /// アプリで扱えない問題。同じページをそのまま見せる
        case web
        /// SCORM などの動く教材
        case player
        /// 新しい結果が WebClass にあることを確かめた
        case finished
        /// 途中保存を送り、問題のページが閉じた
        case saved
        /// 問題のページは閉じたが、新しい結果を確かめられない
        case unknown
        case failed(String)
        case unsupported
    }
    enum Move { case next, previous, page(Int), save, check }

    let item: CourseItem
    let client: WebClassClient
    /// 「開始」を押した後の教材を、ほかの画面から引き継いだ
    @ObservationIgnored private var isAdopted = false
    /// レポートの提出画面の中で開いている。開閉はその画面が扱う
    @ObservationIgnored let isEmbedded: Bool
    private(set) var phase = Phase.loading("問題を開いています")
    private(set) var note: [TextRun] = []
    private(set) var page: QuizPage?
    private(set) var result: QuizResult?
    /// 開始前に見られる、前回までの結果
    private(set) var history: [QuizResultLink] = []
    /// 前回までの結果を読めたか。読めていないと、新しい結果を見分けられない
    private var knowsHistory = false
    /// 始める前の結果に載っていた自分の回答。結果の番号ごと
    @ObservationIgnored private var oldAnswers: [String: Set<String>] = [:]
    /// 「採点」と一緒に送った文章の回答
    @ObservationIgnored private var sentTexts: [String] = []
    /// 確かめられなかったときに、利用者が自分で見るための一番新しい結果
    private(set) var latest: QuizResultLink?
    /// 問題ごとに入力した文章
    @ObservationIgnored private var written: [Int: String] = [:]
    /// WebClass が結果の画面で公開している答え。回答中のページには触れないよう、始める前に読んでおく
    private(set) var disclosed: [DisclosedAnswer] = []
    private(set) var isReadingAnswers = false
    /// 答えのタブを出すか。正解が1問も公開されていなければ出さない
    var hasAnswers: Bool { disclosed.contains { $0.answer.isDisclosed } }
    @ObservationIgnored private var answersTask: Task<Void, Never>?
    /// 回答欄の名前ごとの回答
    var answers: [String: [String]] = [:] {
        didSet { if endsAt != nil, answers != oldValue { copyToPage() } }
    }
    /// WebClass が回答を自動で送る時刻。制限時間と締切のうち早いほう
    private(set) var endsAt: Date?
    /// 時間切れが制限時間によるもの。false なら締切
    private(set) var hasLimit = false
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var copying: Task<Void, Never>?
    @ObservationIgnored private var expiredPage: Int?
    var alert: String?
    private(set) var started = false
    /// WebClass が開始前の説明を出さずに、問題を直接開いた。利用の記録はもう付いている
    private(set) var skippedInfo = false
    private(set) var graded = false
    /// この画面で開いたページの、回答したかと字数の状態
    @ObservationIgnored private var visited: [Int: (answered: Bool, valid: Bool)] = [:]
    /// 利用者が自分で WebClass の画面に切り替えた
    private(set) var prefersWeb = false

    init(item: CourseItem, client: WebClassClient? = nil) {
        self.item = item
        self.client = client ?? WebClassClient(isMain: false)
        isEmbedded = client != nil
    }

    /// 始めた後の教材を引き継ぐ。`history` は始める前の結果で、読めていなければ nil
    func adopt(history: [QuizResultLink]?) async {
        isAdopted = true
        started = true
        self.history = (history ?? []).newestFirst
        knowsHistory = history != nil
        phase = .loading("問題を読み込んでいます")
        do { show(try await client.startedQuiz()) } catch { fail(error) }
    }

    /// この回に入力した文章。送信できなかったときに失わないようにする
    var typedText: String? {
        let texts = written.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }
        if texts.isEmpty { return nil }
        return texts.count == 1 ? texts[0].value : texts.map { "問 \($0.key)\n\($0.value)" }.joined(separator: "\n\n")
    }
    /// 今の問題に、まだ何も答えていない
    var isBlank: Bool { page?.fields.contains { (answers[$0.name] ?? []).allSatisfy(\.isEmpty) } ?? false }
    private var pageTexts: [String] {
        (page?.fields ?? []).filter { $0.kind == .text }.compactMap { answers[$0.name]?.first }.filter { !$0.isEmpty }
    }

    var isBusy: Bool { if case .loading = phase { true } else { false } }
    var isAnswering: Bool { phase == .question || phase == .web }

    func open() async {
        guard !isAdopted else { return }
        phase = .loading("問題を開いています")
        do {
            // 教材を開く前に読む。採点の後に、新しい結果が増えたかを比べる
            // 一覧の利用回数は古いことがあるので、0回でも結果を確かめる
            if let id = item.contentsID,
               let links = try? await client.quizResults(courseID: item.courseID, contentsID: id, reopens: true) {
                history = links.newestFirst
                knowsHistory = true
            } else if item.execCount == 0 {
                // 一度も開いていない教材には、結果のページがないことがある
                knowsHistory = true
            }
            let page = try await client.openQuiz(item)
            // 説明がない教材でも、いきなり回答に入らずに一度止まる。制限時間が動いているときだけは、すぐに見せる
            skippedInfo = page.state == "question" && page.limitLeft == nil
            if skippedInfo { note = []; phase = .intro } else { show(page) }
            if phase == .intro, !history.isEmpty { readAnswers() }
        } catch { fail(error) }
    }

    /// 前回までの結果から、公開されている答えを集める
    private func readAnswers() {
        isReadingAnswers = true
        answersTask = Task {
            defer { isReadingAnswers = false }
            // 途中でやめた回には出た問題しか載らないので、新しい8回のうち問題の多い3回を読む
            var runs: [(link: QuizResultLink, result: QuizResult)] = []
            for link in history.prefix(8) {
                guard !Task.isCancelled else { return }
                if let result = try? await client.quizResult(link), !result.questions.isEmpty { runs.append((link, result)) }
            }
            let picked = runs.enumerated().sorted { ($1.element.result.questions.count, $0.offset) < ($0.element.result.questions.count, $1.offset) }.prefix(3)
            for (link, result) in picked.map(\.element) {
                guard !Task.isCancelled,
                      let answers = try? await client.quizAnswers(result.questions) else { continue }
                if !answers.contains(where: { $0 == nil }) { oldAnswers[link.id] = Set(answers.compactMap { $0?.mine?.plain.squeezed }) }
                for (question, answer) in zip(result.questions, answers) {
                    guard let answer, answer.isDisclosed || answer.mine != nil,
                          !disclosed.contains(where: { $0.number == question.number && $0.answer.identity == answer.identity }) else { continue }
                    disclosed.append(DisclosedAnswer(number: question.number, answer: answer))
                }
            }
        }
    }

    /// 今の問題の答え。出題の順番が変わることがあるので、番号ではなく問題文で探す。
    /// `isCertain` が false のときは、問題文では確かめられず番号だけで選んでいる
    var currentAnswer: (item: DisclosedAnswer, isCertain: Bool)? {
        guard let page else { return nil }
        let squeeze = { (text: String) in text.plainMath.filter { !$0.isWhitespace } }
        let note = squeeze(page.note.map(\.text).joined())
        let labels = page.fields.flatMap(\.options).map { squeeze($0.label) }.filter { !$0.isEmpty }
        if note.isEmpty { return disclosed.first { $0.number == page.page }.map { ($0, false) } }
        let same = disclosed.filter { squeeze($0.answer.question).contains(note) }
        let exact = same.filter { item in
            let text = squeeze(item.answer.question)
            return labels.allSatisfy { text.contains($0.unnumbered) }
        }
        let best = exact.isEmpty ? same : exact
        if Set(best.map(\.answer.identity)).count == 1 { return (best[0], true) }
        return best.first { $0.number == page.page }.map { ($0, false) }
    }

    /// 前回の答えを、今の選択肢の番号で言い直したもの。並びが変わる教材では、前回の番号のままだと別の選択肢を指してしまう
    func renumbered(_ answer: QuizAnswer) -> (correct: [String], mine: [String], notes: [String])? {
        guard let page, let list = answer.choices?.list else { return nil }
        let now = Dictionary(page.fields.flatMap(\.options).map { ($0.label.unnumbered.squeezed, $0.label) }) { first, _ in first }
        let labels = list.map { now[$0.text.unnumbered.squeezed] }
        guard !labels.contains(nil), Set(labels).count == labels.count else { return nil }
        func pick(_ isIn: (QuizAnswer.Choice) -> Bool) -> [String] {
            zip(list, labels).compactMap { isIn($0) ? $1 : nil }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        // 「4. …」のように選択肢ごとに書かれた解説も、番号を付け替える
        let lines = answer.solutions.filter { $0.title.contains("解説") }.flatMap { $0.plain.components(separatedBy: "\n") }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        var notes: [String] = []
        for line in lines {
            guard let m = line.trimmingCharacters(in: .whitespaces).wholeMatch(of: /(\d{1,2})[.．]\s*(.+)/), let n = Int(m.1), labels.indices.contains(n - 1),
                  let label = labels[n - 1], let mark = label.firstMatch(of: /^\d{1,2}[.．]/) else { notes = lines; break }
            notes.append("\(mark.output) \(m.2)")
        }
        return (pick(\.isCorrect), pick(\.isMine), notes)
    }

    /// WebClass の「開始」を押す。利用回数が1回増える
    func start() async {
        guard phase == .intro else { return }
        if let answersTask, isReadingAnswers {
            phase = .loading("公開されている答えを読み込んでいます")
            await answersTask.value
        }
        phase = .loading("問題を読み込んでいます")
        started = true
        do { show(try await skippedInfo ? client.currentQuiz() : client.startQuiz()) } catch { fail(error) }
    }

    /// 今のページの回答を WebClass に保存して移動する
    func move(_ move: Move) async {
        guard phase == .question else { return }
        remember()
        copying?.cancel()
        phase = .loading({ if case .check = move { "答え合わせをしています" } else { "回答を保存しています" } }())
        do {
            let next = try await client.moveQuiz(move, answers: answers)
            if case .save = move, next.state == "closed" { phase = .saved } else { show(next) }
        } catch ClientError.rejected(let message) {
            resume(message)
        } catch {
            // 回答は画面に残っているので、もう一度試せる
            resume("\(error.localizedDescription)\nこのページの回答は、まだ保存されていない可能性があります。")
        }
    }

    func grade() async {
        guard phase == .question else { return }
        remember()
        copying?.cancel()
        phase = .loading("回答を送信しています")
        sentTexts = pageTexts
        sentWithoutReply = false
        do {
            try await client.gradeQuiz(answers: answers)
            await confirm()
        } catch ClientError.rejected(let message) {
            resume(message)
        } catch {
            // 応答がなくても届いていることがある
            sentWithoutReply = true
            await confirm()
        }
    }

    /// 採点の前に伝えること
    var gradeWarning: String {
        remember()
        let numbers = page?.pages ?? []
        let blank = numbers.filter { !(visited[$0.number]?.answered ?? $0.answered) }.map { String($0.number) }
        let invalid = visited.filter { !$0.value.valid }.keys.sorted().map(String.init)
        var lines: [String] = []
        if !blank.isEmpty { lines.append("回答していない問題: \(blank.joined(separator: "、"))") }
        if !invalid.isEmpty { lines.append("字数制限を満たさず、提出されない問題: \(invalid.joined(separator: "、"))") }
        lines.append("送信すると、この回の回答は変更できません。")
        return lines.joined(separator: "\n")
    }

    // MARK: 時間切れ

    /// 入力を止めずに少し待ってから、回答を WebClass の欄に写す。時間切れで自動送信されるのは欄の内容
    private func copyToPage() {
        copying?.cancel()
        copying = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled, phase == .question else { return }
            try? await client.fillQuiz(answers)
        }
    }

    private func startTimer(for page: QuizPage) {
        let left = [page.limitLeft, page.deadlineLeft].compactMap { $0 }.min()
        hasLimit = page.limitLeft != nil && page.limitLeft == left
        endsAt = left.map { Date.now.addingTimeInterval($0) }
        arm()
    }

    private func arm() {
        timer?.cancel()
        guard let endsAt else { return }
        timer = Task { [weak self] in
            // アプリを離れている間も時間は進むので、時刻で確かめる
            while endsAt.timeIntervalSinceNow > 0 {
                try? await Task.sleep(for: .seconds(min(1, max(0.05, endsAt.timeIntervalSinceNow))))
                if Task.isCancelled { return }
            }
            await self?.expire()
        }
    }

    private func expire() async {
        // 移動や採点の途中なら、その結果を待つ。次のページでもう一度数え直す
        guard phase == .question, let current = page?.page else { return }
        // 送っても同じページに戻るなら、繰り返さずに利用者に任せる
        guard expiredPage != current else { phase = .unknown; return }
        expiredPage = current
        copying?.cancel()
        phase = .loading("時間になりました。回答を送信しています")
        remember()
        sentTexts = pageTexts
        do { show(try await client.expireQuiz(answers: answers)) } catch {
            sentWithoutReply = true
            await confirm()
        }
    }

    private func resume(_ message: String) {
        alert = message
        phase = .question
        arm()
    }

    /// 画面を閉じたとき
    func stop() {
        timer?.cancel()
        copying?.cancel()
        answersTask?.cancel()
    }

    // MARK: WebClass の画面

    func showWeb() {
        guard phase == .question else { return }
        prefersWeb = true
        phase = .loading("WebClass の画面に切り替えています")
        Task {
            // 入力した内容を持ったまま切り替える
            try? await client.fillQuiz(answers)
            phase = .web
        }
    }

    func showNative() async {
        prefersWeb = false
        guard let page = try? await client.currentQuiz() else { return }
        if page.state == "question", !page.supported {
            alert = "この問題は、アプリの画面では表示できません。"
        } else {
            show(page)
        }
    }

    /// WebClass の画面を見せている間、次の問題や終了に合わせて画面を切り替える
    func watchWeb() async {
        while phase == .web, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard phase == .web, let page = try? await client.currentQuiz() else { continue }
            if page.state == "closed" {
                await confirm()
            } else if !prefersWeb, page.supported, page.page != self.page?.page {
                show(page)
            }
        }
    }

    // MARK: 結果

    /// 送った後に、問題のページが閉じたことを確かめられなかった
    @ObservationIgnored private var sentWithoutReply = false

    /// 送った文章が、その結果に載っているか。採点は最後の回答と一緒に送るので、載っていれば届いている
    private func holdsSent(_ result: QuizResult, _ link: QuizResultLink) async -> Bool {
        let sent = sentTexts.map(\.squeezed).filter { !$0.isEmpty }
        guard !sent.isEmpty, let answers = try? await client.quizAnswers(result.questions) else { return false }
        let mine = answers.compactMap { $0?.mine?.plain.squeezed }, old = oldAnswers[link.id]
        // 前からある結果は、始める前の内容を知っているときだけ比べられる
        if history.contains(where: { $0.id == link.id }), old == nil { return false }
        return sent.allSatisfy { text in
            mine.contains { $0.contains(text) } && !(old ?? []).contains { $0.contains(text) }
        }
    }

    /// 新しい結果か、内容が変わった結果があるときだけ、終わったと伝える。
    /// WebClass は始めただけで結果の行を作ることがあるので、応答がなかったときは送った回答が載っているかも見る
    func confirm() async {
        phase = .loading("結果を確認しています")
        guard let id = item.contentsID, knowsHistory else { phase = .unknown; return }
        // 送信できずに問題のページが残っているなら、入力を失わないようにそのまま調べる
        let remains = (try? await client.currentQuiz())?.state == "question"
        guard let links = try? await client.quizResults(courseID: item.courseID, contentsID: id, reopens: !remains) else {
            phase = .unknown
            return
        }
        let old = Dictionary(history.map { ($0.id, $0.row) }) { first, _ in first }
        latest = links.max { $0.day < $1.day }
        for link in links.filter({ old[$0.id] != $0.row }) + links.filter({ old[$0.id] == $0.row }).newestFirst.prefix(3) {
            let isNew = old[link.id] != link.row
            let found = try? await client.quizResult(link)
            var arrived = isNew && !remains && !sentWithoutReply
            if !arrived, let found { arrived = await holdsSent(found, link) }
            guard arrived else { continue }
            graded = true
            result = found
            phase = .finished
            return
        }
        if remains, page?.supported == true, !prefersWeb {
            resume("WebClass に新しい結果がありません。まだ送信できていないようです。")
        } else {
            phase = .unknown
        }
    }

    // MARK: 内部処理

    private func remember() {
        guard let page, page.state == "question", page.supported, page.review == nil else { return }
        let filled = page.fields.allSatisfy { !(answers[$0.name] ?? []).allSatisfy(\.isEmpty) }
        written[page.page] = pageTexts.joined(separator: "\n")
        visited[page.page] = (filled, page.fields.allSatisfy { $0.isWithinLimit(answers[$0.name] ?? []) })
    }

    private func show(_ page: QuizPage) {
        switch page.state {
        case "info":
            note = page.note
            phase = page.canStart ? .intro : .unsupported
        case "player":
            started = true
            timer?.cancel()
            phase = .player
        case "question":
            started = true
            self.page = page
            endsAt = nil
            answers = Dictionary(page.fields.map { ($0.name, $0.values) }) { first, _ in first }
            phase = page.supported && !prefersWeb ? .question : .web
            if phase == .question { startTimer(for: page) } else { timer?.cancel() }
        default:
            Task { await confirm() }
        }
    }

    private func fail(_ error: Error) {
        if case ClientError.unsupported = error { phase = .unsupported } else { phase = .failed(error.localizedDescription) }
    }
}
