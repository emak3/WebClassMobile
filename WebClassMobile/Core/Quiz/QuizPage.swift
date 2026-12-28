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
