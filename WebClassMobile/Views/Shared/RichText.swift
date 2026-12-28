import SwiftUI

/// リンクと数式を含む文章。数式は文字の大きさと色に合わせて描く
struct RichText: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let runs: [TextRun]
    private let selectable: Bool

    init(_ runs: [TextRun]) { (self.runs, selectable) = (runs, true) }
    /// 選択肢など、押す部品の中の短い文字
    init(_ text: String) { (runs, selectable) = ([TextRun(text: text, href: nil)], false) }

    private enum Block { case text(Text), math(MathImage) }

    var body: some View {
        if let blocks {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .text(let text): text
                    case .math(let math):
                        ViewThatFits(in: .horizontal) {
                            Image(uiImage: math.image)
                            ScrollView(.horizontal) { Image(uiImage: math.image) }
                        }
                    }
                }
            }
            .accessibilityElement(children: runs.contains { $0.href != nil } ? .contain : .ignore)
            .accessibilityLabel(runs.map(\.text).joined().plainMath)
        } else if selectable {
            Text(runs.attributed).textSelection(.enabled)
        } else {
            Text(runs.attributed)
        }
    }

    /// 数式がなければ nil
    private var blocks: [Block]? {
        let pieces = runs.map { ($0, MathTeX.pieces($0.text)) }
        guard pieces.contains(where: { $0.1.contains { if case .math = $0 { true } else { false } } }) else { return nil }
        let size = UIFont.preferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))).pointSize
        var result: [Block] = [], line = Text(verbatim: ""), isEmpty = true
        func flush() {
            if !isEmpty { result.append(.text(line)) }
            (line, isEmpty) = (Text(verbatim: ""), true)
        }
        for (run, list) in pieces {
            for piece in list {
                switch piece {
                case .text(var text):
                    if isEmpty { text = String(text.trimmingPrefix(while: \.isNewline)) }
                    guard !text.isEmpty, !(isEmpty && text.allSatisfy(\.isWhitespace)) else { continue }
                    line = Text("\(line)\(Text([TextRun(text: text, href: run.href)].attributed))")
                    isEmpty = false
                case .math(let tex, let display):
                    guard let math = MathImage.make(tex, size: size, display: display) else { continue }
                    // 1行に収まらない式は、横に動かして読めるように独立させる
                    if display || math.image.size.width > 260 {
                        flush()
                        result.append(.math(math))
                    } else {
                        let image = Text(Image(uiImage: math.image)).baselineOffset(-math.depth)
                        line = Text("\(line)\(image)")
                        isEmpty = false
                    }
                }
            }
        }
        flush()
        return result
    }
}
