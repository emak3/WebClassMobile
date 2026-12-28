import Foundation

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

extension String {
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
