import Foundation

/// TeX の数式を読み取った木
indirect enum MathNode: Hashable {
    enum Kind: Hashable { case ordinary, big, function, binary, relation, open, close, punctuation }
    enum Column: Hashable { case left, center, right }
    case row([MathNode])
    case symbol(String, Kind)
    case text(String)
    case fraction(MathNode, MathNode, bar: Bool)
    case root(MathNode, index: MathNode?)
    /// limits = 添字を右ではなく上下に置く
    case scripts(MathNode, sub: MathNode?, sup: MathNode?, limits: Bool)
    case fenced(String, MathNode, String)
    case table([[MathNode]], [Column])
    case accent(String, MathNode)
    case space(Double)
}

enum MathTeX {
    /// 文章の中の数式。`\(…\)` は行の中、`\[…\]` と `$$…$$` は独立した行に置く
    enum Piece: Hashable { case text(String), math(String, display: Bool) }

    static func pieces(_ text: String) -> [Piece] {
        guard text.contains("\\(") || text.contains("\\[") || text.contains("$$") else { return [.text(text)] }
        var result: [Piece] = [], rest = text[...]
        while let match = rest.firstMatch(of: /(?s)\\\((.+?)\\\)|\\\[(.+?)\\\]|\$\$(.+?)\$\$/) {
            let before = rest[..<match.range.lowerBound]
            if !before.isEmpty { result.append(.text(String(before))) }
            let tex = String(match.1 ?? match.2 ?? match.3 ?? "")
            // 数式として読めないものは、書かれた文字のまま見せる
            result.append(parse(tex) == nil ? .text(String(match.0)) : .math(tex, display: match.1 == nil))
            rest = rest[match.range.upperBound...]
        }
        if !rest.isEmpty { result.append(.text(String(rest))) }
        return result
    }

    static func parse(_ tex: String) -> MathNode? {
        var parser = Parser(tex)
        guard let node = try? parser.row(), parser.isAtEnd else { return nil }
        return node
    }

    /// 1行の文字にした数式。読み上げ、メニュー、問題文の照合に使う
    static func plain(_ node: MathNode) -> String {
        func grouped(_ node: MathNode) -> String {
            let text = plain(node)
            return text.count > 1 && !text.allSatisfy(\.isNumber) ? "(\(text))" : text
        }
        switch node {
        case .row(let nodes): return nodes.map { plain($0) }.joined()
        case .symbol(let text, _): return text.precomposedStringWithCompatibilityMapping
        case .text(let text): return text
        case .fraction(let top, let bottom, let bar): return bar ? "\(grouped(top))/\(grouped(bottom))" : "(\(plain(top)) \(plain(bottom)))"
        case .root(let body, let index): return "\(index.map { plain($0) } ?? "")√\(grouped(body))"
        case .scripts(let base, let sub, let sup, _):
            return plain(base) + (sub.map { "_\(grouped($0))" } ?? "") + (sup.map { "^\(grouped($0))" } ?? "")
        case .fenced(let left, let body, let right): return left + plain(body) + right
        case .table(let rows, _): return rows.map { $0.map { plain($0) }.joined(separator: ", ") }.joined(separator: "; ")
        case .accent(_, let body): return plain(body)
        case .space: return " "
        }
    }

    // MARK: 記号

    static let relations = Set("=≠<>≤≥≦≧≪≫≈≃≅≡∼∝∈∉∋⊂⊃⊆⊇⊥∥∣→←↔⇒⇐⇔↦⟶⟵⟹⟺⟷∴∵:≒⊢⊨≺≻↑↓⇌").map(String.init)
    static let binaries = Set("+−±∓×÷·∗∘∙∧∨∩∪⊕⊖⊗⊙∖⋅⋆").map(String.init)
    static let bigs = Set("∑∏∐∫∬∭∮⋃⋂⨁⨂⋁⋀").map(String.init)
    static let functions: Set<String> = ["sin", "cos", "tan", "cot", "sec", "csc", "sinh", "cosh", "tanh", "arcsin", "arccos", "arctan", "log", "ln", "exp", "lg", "det", "dim", "ker", "deg", "arg", "gcd", "hom", "Re", "Im"]
    static let limitFunctions: Set<String> = ["lim", "max", "min", "sup", "inf", "limsup", "liminf", "Pr"]

    static func kind(_ text: String) -> MathNode.Kind {
        if relations.contains(text) { return .relation }
        if binaries.contains(text) { return .binary }
        if bigs.contains(text) { return .big }
        if "([{⟨⌈⌊".contains(text) { return .open }
        if ")]}⟩⌉⌋".contains(text) { return .close }
        if ",;".contains(text) { return .punctuation }
        return .ordinary
    }

    static let symbols: [String: String] = {
        var map: [String: String] = [:]
        let table = """
        alpha α beta β gamma γ delta δ epsilon ϵ varepsilon ε zeta ζ eta η theta θ vartheta ϑ iota ι kappa κ lambda λ mu μ nu ν xi ξ omicron ο pi π varpi ϖ rho ρ varrho ϱ sigma σ varsigma ς tau τ upsilon υ phi ϕ varphi φ chi χ psi ψ omega ω
        Gamma Γ Delta Δ Theta Θ Lambda Λ Xi Ξ Pi Π Sigma Σ Upsilon Υ Phi Φ Psi Ψ Omega Ω
        times × div ÷ pm ± mp ∓ cdot ⋅ ast ∗ star ⋆ circ ∘ bullet ∙ wedge ∧ land ∧ vee ∨ lor ∨ cap ∩ cup ∪ oplus ⊕ ominus ⊖ otimes ⊗ odot ⊙ setminus ∖
        le ≤ leq ≤ leqq ≦ leqslant ≤ ge ≥ geq ≥ geqq ≧ geqslant ≥ ne ≠ neq ≠ ll ≪ gg ≫ approx ≈ simeq ≃ cong ≅ equiv ≡ sim ∼ propto ∝ in ∈ notin ∉ ni ∋ subset ⊂ supset ⊃ subseteq ⊆ supseteq ⊇ perp ⊥ parallel ∥ mid ∣ fallingdotseq ≒ prec ≺ succ ≻ vdash ⊢ models ⊨
        to → rightarrow → leftarrow ← gets ← leftrightarrow ↔ Rightarrow ⇒ Leftarrow ⇐ Leftrightarrow ⇔ mapsto ↦ longrightarrow ⟶ longleftarrow ⟵ Longrightarrow ⟹ iff ⟺ Longleftrightarrow ⟺ implies ⟹ uparrow ↑ downarrow ↓ rightleftharpoons ⇌ therefore ∴ because ∵
        sum ∑ prod ∏ coprod ∐ int ∫ iint ∬ iiint ∭ oint ∮ bigcup ⋃ bigcap ⋂ bigoplus ⨁ bigotimes ⨂ bigvee ⋁ bigwedge ⋀
        infty ∞ partial ∂ nabla ∇ forall ∀ exists ∃ nexists ∄ neg ¬ lnot ¬ emptyset ∅ varnothing ∅ angle ∠ triangle △ square □ blacksquare ■ ell ℓ hbar ℏ Re ℜ Im ℑ aleph ℵ prime ′ degree ° dagger † top ⊤ bot ⊥ imath ı jmath ȷ wp ℘ backslash \\ S § checkmark ✓
        ldots … dots … cdots ⋯ vdots ⋮ ddots ⋱ dotsc … dotsb ⋯ colon :
        langle ⟨ rangle ⟩ lceil ⌈ rceil ⌉ lfloor ⌊ rfloor ⌋ lbrace { rbrace } lbrack [ rbrack ] vert | Vert ‖ lvert | rvert | lVert ‖ rVert ‖
        """
        let words = table.split(whereSeparator: \.isWhitespace).map(String.init)
        for index in stride(from: 0, to: words.count - 1, by: 2) { map[words[index]] = words[index + 1] }
        return map
    }()

    // MARK: 読み取り

    private enum Failure: Error { case unknown }
    private enum Font { case math, roman, bold, blackboard, script, fraktur, sans, mono }

    private struct Parser {
        private let text: [Character]
        private var at = 0
        private var font = Font.math
        private var depth = 0

        init(_ tex: String) { text = Array(tex) }

        var isAtEnd: Bool { at >= text.count }
        private var next: Character? { at < text.count ? text[at] : nil }

        private mutating func skipSpaces() { while let c = next, c.isWhitespace { at += 1 } }

        /// `\` の後の名前
        private mutating func name() -> String {
            at += 1
            var word = ""
            while let c = next, c.isASCII, c.isLetter { word.append(c); at += 1 }
            if word.isEmpty, let c = next { word = String(c); at += 1 }
            return word
        }

        private func peekName() -> String? {
            guard next == "\\" else { return nil }
            var copy = self
            return copy.name()
        }

        /// 閉じ括弧、列や行の区切り、終わりまでを読む
        mutating func row(until stop: Character? = nil) throws -> MathNode {
            depth += 1
            defer { depth -= 1 }
            guard depth < 60 else { throw Failure.unknown }
            var nodes: [MathNode] = []
            let outer = font
            defer { font = outer }
            while true {
                skipSpaces()
                guard let c = next else { break }
                if c == "}" || c == "&" || c == stop { break }
                if let word = peekName() {
                    if ["\\", "cr", "right", "end", "middle"].contains(word) { break }
                    if word == "over" || word == "atop" {
                        _ = name()
                        let bottom = try row(until: stop)
                        return .fraction(.row(nodes), bottom, bar: word == "over")
                    }
                }
                if c == "^" || c == "_" || c == "'" {
                    let base = nodes.popLast() ?? .row([])
                    nodes.append(try scripts(base))
                    continue
                }
                if let node = try atom() { nodes.append(node) }
            }
            return nodes.count == 1 ? nodes[0] : .row(nodes)
        }

        private mutating func scripts(_ base: MathNode) throws -> MathNode {
            var sub: MathNode?, sup: MathNode?, primes = 0
            var limits: Bool? = nil
            var inner = base
            if case .scripts(let body, nil, nil, let fixed) = base { inner = body; limits = fixed }
            while true {
                skipSpaces()
                if next == "'" { primes += 1; at += 1 }
                else if next == "^", sup == nil { at += 1; sup = try argument() }
                else if next == "_", sub == nil { at += 1; sub = try argument() }
                else { break }
            }
            if primes > 0 {
                let mark = MathNode.symbol(String(repeating: "′", count: primes), .ordinary)
                sup = sup.map { .row([mark, $0]) } ?? mark
            }
            guard sub != nil || sup != nil else { throw Failure.unknown }
            if limits == nil {
                switch inner {
                case .symbol(let s, .big): limits = !"∫∬∭∮".contains(s)
                case .symbol(let s, .function): limits = MathTeX.limitFunctions.contains(s.filter { $0 != " " })
                default: limits = false
                }
            }
            return .scripts(inner, sub: sub, sup: sup, limits: limits ?? false)
        }

        private mutating func argument() throws -> MathNode {
            skipSpaces()
            guard let c = next else { throw Failure.unknown }
            if c == "{" { return try group() }
            if c == "^" || c == "_" || c == "}" || c == "&" { throw Failure.unknown }
            return try atom() ?? .row([])
        }

        private mutating func group() throws -> MathNode {
            at += 1
            let node = try row()
            guard next == "}" else { throw Failure.unknown }
            at += 1
            return node
        }

        /// 波括弧の中の文字を、そのまま読む
        private mutating func raw() throws -> String {
            skipSpaces()
            guard next == "{" else {
                guard let c = next else { throw Failure.unknown }
                at += 1
                return String(c)
            }
            at += 1
            var level = 1, result = ""
            while let c = next {
                at += 1
                if c == "\\", let escaped = next, "{}$%#&_ ".contains(escaped) { result.append(escaped); at += 1; continue }
                if c == "{" { level += 1; continue }
                if c == "}" { level -= 1; if level == 0 { return result }; continue }
                result.append(c)
            }
            throw Failure.unknown
        }

        private mutating func delimiter() throws -> String {
            skipSpaces()
            guard let c = next else { throw Failure.unknown }
            if c == "\\" {
                let word = name()
                if word == "{" || word == "}" { return word }
                if word == "|" { return "‖" }
                guard let symbol = MathTeX.symbols[word] else { throw Failure.unknown }
                return symbol
            }
            at += 1
            return c == "." ? "" : c == "<" ? "⟨" : c == ">" ? "⟩" : String(c)
        }

        private mutating func styled(_ new: Font) throws -> MathNode {
            let old = font
            font = new
            defer { font = old }
            return try argument()
        }

        private func letter(_ c: Character) -> MathNode {
            .symbol(MathTeX.glyph(c, font), .ordinary)
        }

        private mutating func atom() throws -> MathNode? {
            guard let c = next else { return nil }
            if c == "{" { return try group() }
            if c == "~" { at += 1; return .space(0.33) }
            if c == "%" || c == "#" || c == "$" { throw Failure.unknown }
            guard c == "\\" else {
                at += 1
                if c == "-" { return .symbol("−", .binary) }
                if c == "*" { return .symbol("∗", .binary) }
                if c.isLetter, !c.isASCII, c.unicodeScalars.first!.value > 0x2E80 {
                    // 数式の中の日本語はひとまとまりの文字として置く
                    var word = String(c)
                    while let more = next, more.unicodeScalars.first!.value > 0x2E80 { word.append(more); at += 1 }
                    return .text(word)
                }
                if c.isLetter { return letter(c) }
                if c.isNumber, font == .bold || font == .blackboard { return letter(c) }
                return .symbol(String(c), MathTeX.kind(String(c)))
            }
            return try command(name())
        }

        private mutating func command(_ word: String) throws -> MathNode? {
            switch word {
            case ",", "thinspace": return .space(0.17)
            case ":", ">": return .space(0.22)
            case ";": return .space(0.28)
            case " ", "\n": return .space(0.3)
            case "!": return .space(-0.17)
            case "quad": return .space(1)
            case "qquad": return .space(2)
            case "{", "}": return .symbol(word, word == "{" ? .open : .close)
            case "|": return .symbol("‖", .ordinary)
            case "%", "#", "&", "$", "_": return .symbol(word, .ordinary)
            case "displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle", "nonumber", "notag", "hline",
                 "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "allowbreak": return nil
            case "limits", "nolimits": throw Failure.unknown
            case "rm": font = .roman; return nil
            case "bf": font = .bold; return nil
            case "it": font = .math; return nil
            case "mathrm", "rmfamily": return try styled(.roman)
            case "mathbf", "boldsymbol", "bm", "pmb": return try styled(.bold)
            case "mathit", "mathnormal": return try styled(.math)
            case "mathbb": return try styled(.blackboard)
            case "mathcal", "mathscr": return try styled(.script)
            case "mathfrak": return try styled(.fraktur)
            case "mathsf": return try styled(.sans)
            case "mathtt": return try styled(.mono)
            case "text", "textrm", "textbf", "textit", "textsf", "mbox", "hbox": return .text(try raw())
            case "operatorname":
                if next == "*" { at += 1 }
                return withLimits(.symbol(try raw(), .function))
            case "mathop", "mathord", "mathrel", "mathbin", "mathopen", "mathclose", "mathstrut": return withLimits(try argument())
            case "frac", "dfrac", "tfrac", "cfrac":
                let top = try argument()
                return .fraction(top, try argument(), bar: true)
            case "swcstack":
                let top = try argument()
                return .fraction(top, try argument(), bar: false)
            case "binom", "dbinom", "tbinom":
                let top = try argument()
                return .fenced("(", .fraction(top, try argument(), bar: false), ")")
            case "sqrt":
                skipSpaces()
                var index: MathNode?
                if next == "[" {
                    at += 1
                    index = try row(until: "]")
                    guard next == "]" else { throw Failure.unknown }
                    at += 1
                }
                return .root(try argument(), index: index)
            case "left":
                let open = try delimiter()
                var parts = [try row()]
                while peekName() == "middle" {
                    _ = name()
                    parts.append(.symbol(try delimiter(), .relation))
                    parts.append(try row())
                }
                guard peekName() == "right" else { throw Failure.unknown }
                _ = name()
                return .fenced(open, parts.count == 1 ? parts[0] : .row(parts), try delimiter())
            case "overline", "bar", "underline", "vec", "overrightarrow", "hat", "widehat", "tilde", "widetilde", "dot", "ddot", "overbrace", "underbrace":
                return .accent(word, try argument())
            case "overset", "stackrel":
                let top = try argument()
                return .scripts(try argument(), sub: nil, sup: top, limits: true)
            case "underset":
                let bottom = try argument()
                return .scripts(try argument(), sub: bottom, sup: nil, limits: true)
            case "not":
                guard case .symbol(let s, let kind)? = try atom() else { throw Failure.unknown }
                return .symbol(s + "\u{338}", kind)
            case "color": _ = try raw(); return nil
            case "textcolor": _ = try raw(); return try argument()
            case "boxed", "fbox": return .fenced("[", try argument(), "]")
            case "label": _ = try raw(); return nil
            case "tag": return .row([.space(1), .text("(\(try raw()))")])
            case "hspace", "hskip": _ = try raw(); return .space(0.5)
            case "phantom", "vphantom", "hphantom": _ = try argument(); return nil
            case "bmod": return .symbol("mod", .function)
            case "pmod": return .row([.space(0.5), .text("(mod "), try argument(), .text(")")])
            case "begin": return try environment()
            default:
                if MathTeX.functions.contains(word) || MathTeX.limitFunctions.contains(word), MathTeX.symbols[word] == nil {
                    return withLimits(.symbol(word == "limsup" ? "lim sup" : word == "liminf" ? "lim inf" : word, .function))
                }
                guard let symbol = MathTeX.symbols[word] else { throw Failure.unknown }
                if symbol.count == 1, let c = symbol.first, c.isLetter, MathTeX.kind(symbol) == .ordinary, !"ℜℑℵℏ℘".contains(c) {
                    // 大文字のギリシャ文字は立てて書く
                    return font == .math && c.isUppercase ? .symbol(symbol, .ordinary) : letter(c)
                }
                return withLimits(.symbol(symbol, MathTeX.kind(symbol)))
            }
        }

        /// すぐ後の `\limits` を添字の置き方として読む
        private mutating func withLimits(_ node: MathNode) -> MathNode {
            guard let word = peekName(), word == "limits" || word == "nolimits" else { return node }
            _ = name()
            return .scripts(node, sub: nil, sup: nil, limits: word == "limits")
        }

        private mutating func environment() throws -> MathNode {
            let kind = try raw().replacingOccurrences(of: "*", with: "")
            var columns: [MathNode.Column] = []
            if kind == "array" || kind == "alignedat" || kind == "alignat" {
                columns = try raw().compactMap { $0 == "l" ? .left : $0 == "r" ? .right : $0 == "c" ? .center : nil }
            }
            var rows: [[MathNode]] = [[]]
            while true {
                rows[rows.count - 1].append(try row())
                if next == "&" { at += 1; continue }
                guard let word = peekName() else { throw Failure.unknown }
                _ = name()
                if word == "end" { break }
                guard word == "\\" || word == "cr" else { throw Failure.unknown }
                skipSpaces()
                // 行間の指定は読み飛ばす
                if next == "[" { while let c = next, c != "]" { at += 1 }; at += 1 }
                rows.append([])
            }
            guard try raw().replacingOccurrences(of: "*", with: "") == kind else { throw Failure.unknown }
            if let last = rows.last, last.allSatisfy({ $0 == .row([]) }) { rows.removeLast() }
            let count = rows.map(\.count).max() ?? 0
            if ["align", "aligned", "eqnarray", "split", "alignedat", "alignat"].contains(kind) {
                columns = (0..<count).map { $0.isMultiple(of: 2) ? .right : .left }
            } else if kind == "cases" { columns = Array(repeating: .left, count: count) }
            while columns.count < count { columns.append(.center) }
            let table = MathNode.table(rows, columns)
            switch kind {
            case "matrix", "array", "smallmatrix", "align", "aligned", "eqnarray", "split", "gather", "gathered", "alignedat", "alignat", "equation": return table
            case "pmatrix": return .fenced("(", table, ")")
            case "bmatrix": return .fenced("[", table, "]")
            case "Bmatrix": return .fenced("{", table, "}")
            case "vmatrix": return .fenced("|", table, "|")
            case "Vmatrix": return .fenced("‖", table, "‖")
            case "cases": return .fenced("{", table, "")
            default: throw Failure.unknown
            }
        }
    }

    /// 書体ごとの文字。数式用の文字は、フォントではなく文字の種類で区別されている
    private static func glyph(_ c: Character, _ font: Font) -> String {
        guard let value = c.unicodeScalars.first?.value, c.unicodeScalars.count == 1 else { return String(c) }
        func make(_ base: UInt32, _ offset: UInt32) -> String { String(UnicodeScalar(base + offset)!) }
        let upper = (65...90).contains(value), lower = (97...122).contains(value)
        let offset = upper ? value - 65 : lower ? value - 97 + 26 : 0
        switch font {
        case .math:
            if value == 104 { return "ℎ" }
            if upper || lower { return make(0x1D434, offset) }
            if (0x3B1...0x3C9).contains(value) { return make(0x1D6FC, value - 0x3B1) }
        case .bold:
            if upper || lower { return make(0x1D400, offset) }
            if (48...57).contains(value) { return make(0x1D7CE, value - 48) }
            if (0x3B1...0x3C9).contains(value) { return make(0x1D6C2, value - 0x3B1) }
        case .blackboard:
            if let known = ["C": "ℂ", "H": "ℍ", "N": "ℕ", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "Z": "ℤ"][String(c)] { return known }
            if upper || lower { return make(0x1D538, offset) }
            if (48...57).contains(value) { return make(0x1D7D8, value - 48) }
        case .script:
            if let known = ["B": "ℬ", "E": "ℰ", "F": "ℱ", "H": "ℋ", "I": "ℐ", "L": "ℒ", "M": "ℳ", "R": "ℛ", "e": "ℯ", "g": "ℊ", "o": "ℴ"][String(c)] { return known }
            if upper || lower { return make(0x1D49C, offset) }
        case .fraktur:
            if let known = ["C": "ℭ", "H": "ℌ", "I": "ℑ", "R": "ℜ", "Z": "ℨ"][String(c)] { return known }
            if upper || lower { return make(0x1D504, offset) }
        case .sans: if upper || lower { return make(0x1D5A0, offset) }
        case .mono: if upper || lower { return make(0x1D670, offset) }
        case .roman: break
        }
        return String(c)
    }
}

extension String {
    /// 数式を1行の文字に直した文章
    var plainMath: String {
        MathTeX.pieces(self).map { piece in
            switch piece {
            case .text(let text): text
            case .math(let tex, _): MathTeX.parse(tex).map { MathTeX.plain($0) } ?? tex
            }
        }.joined()
    }
}
