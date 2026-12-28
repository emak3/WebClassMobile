import CoreText
import UIKit

/// 数式を組んで絵にする。文字の色は、表示する側の色に合わせる
struct MathImage {
    let image: UIImage
    /// 文章の行に置くとき、基準線より下に出る長さ
    let depth: CGFloat

    private static let cache = NSCache<NSString, Entry>()
    private final class Entry { let value: MathImage; init(_ value: MathImage) { self.value = value } }

    static func make(_ tex: String, size: CGFloat, display: Bool) -> MathImage? {
        let key = "\(size)|\(display)|\(tex)" as NSString
        if let entry = cache.object(forKey: key) { return entry.value }
        guard let node = MathTeX.parse(tex) else { return nil }
        let box = MathLayout(base: size).box(node, display ? .display : .text)
        let margin: CGFloat = 2
        let bounds = CGSize(width: ceil(box.width + margin * 2), height: ceil(box.ascent + box.descent + margin * 2))
        guard bounds.width < 6000, bounds.height < 4000 else { return nil }
        let image = UIGraphicsImageRenderer(size: bounds).image { context in
            box.draw(context.cgContext, CGPoint(x: margin, y: margin + box.ascent))
        }
        let value = MathImage(image: image.withRenderingMode(.alwaysTemplate), depth: bounds.height - margin - box.ascent)
        cache.setObject(Entry(value), forKey: key)
        return value
    }
}

private struct MathBox {
    var width: CGFloat = 0
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    /// 基準線の左端を受け取って描く
    var draw: (CGContext, CGPoint) -> Void = { _, _ in }

    static func stack(_ parts: [(MathBox, CGPoint)], width: CGFloat) -> MathBox {
        MathBox(width: width,
                ascent: parts.map { $0.0.ascent - $0.1.y }.max() ?? 0,
                descent: parts.map { $0.0.descent + $0.1.y }.max() ?? 0) { context, origin in
            for (box, offset) in parts { box.draw(context, CGPoint(x: origin.x + offset.x, y: origin.y + offset.y)) }
        }
    }
}

private struct MathLayout {
    enum Style { case display, text, script, small
        var script: Style { self == .display || self == .text ? .script : .small }
        var fraction: Style { self == .display ? .text : script }
    }
    let base: CGFloat

    private func size(_ style: Style) -> CGFloat {
        switch style { case .display, .text: base; case .script: max(base * 0.74, 9); case .small: max(base * 0.6, 8) }
    }
    private func axis(_ style: Style) -> CGFloat { size(style) * 0.258 }
    private func rule(_ style: Style) -> CGFloat { max(size(style) * 0.06, 0.8) }

    func box(_ node: MathNode, _ style: Style) -> MathBox {
        switch node {
        case .row(let nodes): return row(nodes, style)
        case .symbol(let text, let kind):
            if kind == .big {
                let glyph = self.glyph(text, size(style) * (style == .display ? 1.55 : 1.15))
                // 大きな記号は、行の中央の高さに合わせる
                let shift = (glyph.ascent - glyph.descent) / 2 - axis(style)
                return .stack([(glyph, CGPoint(x: 0, y: shift))], width: glyph.width)
            }
            return glyph(text, size(style))
        case .text(let text): return glyph(text, size(style), isText: true)
        case .fraction(let top, let bottom, let bar): return fraction(box(top, style.fraction), box(bottom, style.fraction), bar, style)
        case .root(let body, let index): return root(box(body, style), index.map { box($0, .small) }, style)
        case .scripts(let base, let sub, let sup, let limits):
            // 行の中では、添字を右に置いて行の高さを抑える
            let over = limits && (style == .display || !isOperator(base))
            return scripts(box(base, style), sub.map { box($0, style.script) }, sup.map { box($0, style.script) }, over, style)
        case .fenced(let left, let body, let right): return fenced(left, box(body, style), right, style)
        case .table(let rows, let columns): return table(rows, columns, style)
        case .accent(let kind, let body): return accent(kind, box(body, style), style)
        case .space(let width): return MathBox(width: CGFloat(width) * size(style))
        }
    }

    private func isOperator(_ node: MathNode) -> Bool {
        if case .symbol(_, let kind) = node { return kind == .big || kind == .function }
        return false
    }

    private func glyph(_ text: String, _ size: CGFloat, isText: Bool = false) -> MathBox {
        let font = isText ? UIFont.systemFont(ofSize: size * 0.95) : UIFont(name: "STIXTwoMath-Regular", size: size * 1.06) ?? UIFont(name: "STIXTwoMath", size: size * 1.06) ?? .systemFont(ofSize: size)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.black]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let isEmpty = ink.isNull || ink.isEmpty
        return MathBox(width: max(width, isEmpty ? 0 : ink.maxX), ascent: isEmpty ? 0 : max(0, ink.maxY), descent: isEmpty ? 0 : -ink.minY) { context, origin in
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    private func kind(_ node: MathNode) -> MathNode.Kind {
        switch node {
        case .symbol(_, let kind): kind
        case .scripts(let base, _, _, _): kind(base)
        default: .ordinary
        }
    }

    private func row(_ nodes: [MathNode], _ style: Style) -> MathBox {
        let em = size(style), tight = style == .script || style == .small
        var x: CGFloat = 0, parts: [(MathBox, CGPoint)] = []
        var previous: MathNode.Kind?
        for (index, node) in nodes.enumerated() {
            if case .space(let width) = node { x += CGFloat(width) * em; continue }
            var now = kind(node)
            // 符号としての + や − には間を空けない
            if now == .binary, previous.map({ [.binary, .relation, .open, .punctuation, .big, .function].contains($0) }) ?? true || index == nodes.count - 1 { now = .ordinary }
            var gap: CGFloat = 0
            if let previous, !tight {
                if now == .relation && previous != .relation || previous == .relation && now != .relation { gap = 0.28 }
                else if now == .binary || previous == .binary { gap = 0.22 }
                else if previous == .punctuation || previous == .big { gap = 0.17 }
                else if previous == .function && now != .open && now != .close { gap = 0.17 }
                else if now == .function || now == .big, previous != .open { gap = 0.17 }
            }
            // 関数名と変数の間は、小さな添字の中でも空ける
            if tight, previous == .function, now == .ordinary { gap = 0.17 }
            x += gap * em
            let box = self.box(node, style)
            parts.append((box, CGPoint(x: x, y: 0)))
            x += box.width
            previous = now
        }
        return .stack(parts, width: max(0, x))
    }

    private func fraction(_ top: MathBox, _ bottom: MathBox, _ bar: Bool, _ style: Style) -> MathBox {
        let em = size(style), gap = em * (style == .display ? 0.2 : 0.13), line = bar ? rule(style) : 0, pad = em * 0.1
        let width = max(top.width, bottom.width) + pad * 2, middle = -axis(style)
        let upper = middle - line / 2 - gap - top.descent, lower = middle + line / 2 + gap + bottom.ascent
        var box = MathBox.stack([(top, CGPoint(x: (width - top.width) / 2, y: upper)), (bottom, CGPoint(x: (width - bottom.width) / 2, y: lower))], width: width)
        let inner = box.draw
        box.draw = { context, origin in
            inner(context, origin)
            if bar { context.fill(CGRect(x: origin.x + pad / 2, y: origin.y + middle - line / 2, width: width - pad, height: line)) }
        }
        return box
    }

    private func root(_ body: MathBox, _ index: MathBox?, _ style: Style) -> MathBox {
        let em = size(style), line = rule(style), gap = em * 0.14
        let top = max(body.ascent, em * 0.5) + gap, bottom = body.descent + em * 0.06
        let hook = em * 0.56, lead = max(0, (index?.width ?? 0) - hook * 0.45)
        let width = lead + hook + body.width + em * 0.08
        let raise = -(top - bottom) * 0.5 - em * 0.12
        return MathBox(width: width, ascent: max(top + line, (index?.ascent ?? 0) - raise), descent: bottom) { context, origin in
            if let index { index.draw(context, CGPoint(x: origin.x, y: origin.y + raise)) }
            let x = origin.x + lead, high = origin.y - top - line / 2, low = origin.y + bottom, height = low - high
            context.setLineWidth(line)
            context.setLineJoin(.miter)
            context.move(to: CGPoint(x: x + em * 0.04, y: low - height * 0.42))
            context.addLine(to: CGPoint(x: x + hook * 0.28, y: low - height * 0.5))
            context.addLine(to: CGPoint(x: x + hook * 0.55, y: low - line))
            context.addLine(to: CGPoint(x: x + hook * 0.95, y: high))
            context.addLine(to: CGPoint(x: origin.x + width, y: high))
            context.strokePath()
            body.draw(context, CGPoint(x: x + hook, y: origin.y))
        }
    }

    private func scripts(_ base: MathBox, _ sub: MathBox?, _ sup: MathBox?, _ limits: Bool, _ style: Style) -> MathBox {
        let em = size(style)
        if limits {
            let width = max(base.width, sub?.width ?? 0, sup?.width ?? 0)
            var parts = [(base, CGPoint(x: (width - base.width) / 2, y: 0))]
            if let sup { parts.append((sup, CGPoint(x: (width - sup.width) / 2, y: -base.ascent - em * 0.16 - sup.descent))) }
            if let sub { parts.append((sub, CGPoint(x: (width - sub.width) / 2, y: base.descent + em * 0.16 + sub.ascent))) }
            return .stack(parts, width: width)
        }
        var up = max(em * 0.36, base.ascent - em * 0.3), down = max(em * 0.18, base.descent + em * 0.04)
        if let sup { up = max(up, sup.descent + em * 0.25) }
        if let sub { down = max(down, sub.ascent - em * 0.42) }
        if let sup, let sub {
            let space = (up - sup.descent) - (sub.ascent - down)
            if space < em * 0.12 { down += em * 0.12 - space }
        }
        var parts = [(base, CGPoint.zero)], width = base.width
        if let sup { parts.append((sup, CGPoint(x: base.width + em * 0.06, y: -up))); width = max(width, base.width + em * 0.1 + sup.width) }
        if let sub { parts.append((sub, CGPoint(x: base.width + em * 0.02, y: down))); width = max(width, base.width + em * 0.06 + sub.width) }
        return .stack(parts, width: width)
    }

    private func fence(_ text: String, around body: MathBox, _ style: Style) -> MathBox {
        guard !text.isEmpty else { return MathBox() }
        let glyph = self.glyph(text, size(style)), middle = axis(style)
        let reach = max(body.ascent - middle, body.descent + middle) + size(style) * 0.05
        let natural = glyph.ascent + glyph.descent
        guard reach * 2 > natural * 1.08, natural > 0 else { return glyph }
        // 中身の高さに合わせて縦に伸ばす。線が細く見えないよう、幅も少し広げる
        let tall = reach * 2 / natural, wide = min(1.5, 1 + (tall - 1) * 0.18)
        let center = (glyph.ascent - glyph.descent) / 2
        return MathBox(width: glyph.width * wide, ascent: reach + middle, descent: reach - middle) { context, origin in
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y - middle)
            context.scaleBy(x: wide, y: tall)
            glyph.draw(context, CGPoint(x: 0, y: center))
            context.restoreGState()
        }
    }

    private func fenced(_ left: String, _ body: MathBox, _ right: String, _ style: Style) -> MathBox {
        let open = fence(left, around: body, style), close = fence(right, around: body, style)
        return .stack([(open, .zero), (body, CGPoint(x: open.width, y: 0)), (close, CGPoint(x: open.width + body.width, y: 0))],
                      width: open.width + body.width + close.width)
    }

    private func table(_ rows: [[MathNode]], _ columns: [MathNode.Column], _ style: Style) -> MathBox {
        let em = size(style), inner: Style = style == .display ? .text : style
        let cells = rows.map { $0.map { box($0, inner) } }
        let widths = columns.indices.map { column in cells.map { column < $0.count ? $0[column].width : 0 }.max() ?? 0 }
        // 等号でそろえる並びでは、右寄せの列と次の列の間を空けない
        let gaps = columns.indices.map { index in index == 0 ? 0 : columns[index - 1] == .right && columns[index] == .left ? em * 0.28 : em * 0.9 }
        var parts: [(MathBox, CGPoint)] = [], y: CGFloat = 0
        for (number, row) in cells.enumerated() {
            let ascent = max(row.map(\.ascent).max() ?? 0, em * 0.7), descent = max(row.map(\.descent).max() ?? 0, em * 0.22)
            y += (number == 0 ? 0 : em * 0.28) + ascent
            var x = em * 0.12
            for (index, box) in row.enumerated() {
                x += gaps[index]
                let free = widths[index] - box.width
                parts.append((box, CGPoint(x: x + (columns[index] == .left ? 0 : columns[index] == .right ? free : free / 2), y: y)))
                x += widths[index]
            }
            y += descent
        }
        let shift = -y / 2 - axis(style)
        return .stack(parts.map { ($0.0, CGPoint(x: $0.1.x, y: $0.1.y + shift)) }, width: widths.reduce(0, +) + gaps.reduce(0, +) + em * 0.24)
    }

    private func accent(_ kind: String, _ body: MathBox, _ style: Style) -> MathBox {
        let em = size(style), line = rule(style), gap = em * 0.12
        var box = body
        let inner = body.draw
        switch kind {
        case "underline", "underbrace":
            box.descent += gap + line
            box.draw = { context, origin in
                inner(context, origin)
                context.fill(CGRect(x: origin.x, y: origin.y + body.descent + gap, width: body.width, height: line))
            }
        case "overline", "bar", "overbrace":
            box.ascent += gap + line
            box.draw = { context, origin in
                inner(context, origin)
                context.fill(CGRect(x: origin.x, y: origin.y - body.ascent - gap - line, width: body.width, height: line))
            }
        case "dot", "ddot":
            let dot = em * 0.13
            box.ascent += gap + dot
            box.draw = { context, origin in
                inner(context, origin)
                for shift in kind == "dot" ? [0] : [-dot, dot] {
                    context.fillEllipse(in: CGRect(x: origin.x + body.width / 2 + shift - dot / 2 + em * 0.06, y: origin.y - body.ascent - gap - dot, width: dot, height: dot))
                }
            }
        default:
            let isArrow = kind == "vec" || kind == "overrightarrow", height = em * 0.16
            let width = isArrow || kind.hasPrefix("wide") ? max(body.width, em * 0.5) : em * 0.42
            box.ascent += gap + height
            box.width = max(body.width, isArrow ? width : 0)
            box.draw = { context, origin in
                inner(context, origin)
                let left = origin.x + (body.width - width) / 2, bottom = origin.y - body.ascent - gap * 0.7
                context.setLineWidth(line)
                if isArrow {
                    let y = bottom - height / 2, tip = left + width
                    context.move(to: CGPoint(x: left, y: y)); context.addLine(to: CGPoint(x: tip, y: y))
                    context.move(to: CGPoint(x: tip - height, y: y - height * 0.6)); context.addLine(to: CGPoint(x: tip, y: y))
                    context.addLine(to: CGPoint(x: tip - height, y: y + height * 0.6))
                } else if kind.hasSuffix("hat") {
                    context.move(to: CGPoint(x: left, y: bottom)); context.addLine(to: CGPoint(x: left + width / 2, y: bottom - height))
                    context.addLine(to: CGPoint(x: left + width, y: bottom))
                } else {
                    context.move(to: CGPoint(x: left, y: bottom - height * 0.2))
                    context.addCurve(to: CGPoint(x: left + width, y: bottom - height * 0.8), control1: CGPoint(x: left + width * 0.35, y: bottom - height * 1.7),
                                     control2: CGPoint(x: left + width * 0.65, y: bottom + height * 0.7))
                }
                context.strokePath()
            }
        }
        return box
    }
}
