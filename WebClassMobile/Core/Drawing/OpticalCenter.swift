import SwiftUI

/// 図形の見た目の中心を求める。
///
/// 1. 透明度を白黒の画像にする
/// 2. ガウスぼかしで、細い線やすき間を目がまとめて見るときの塊に近づける
/// 3. 濃さを飽和させる。ぼかしだけでは重心の位置は変わらないため、ここで線と面の重さの差をならす
/// 4. 重心と枠の中心の差の一部だけを動かす。全部動かすと、輪郭が枠からずれて見える
nonisolated enum OpticalCenter {
    /// ぼかしの強さ。図形の長い辺に対する割合
    static let blur = 0.08
    /// 飽和の強さ。大きいほど、線だけの図形も面と同じ重さに数える
    static let saturation = 3.0
    /// 重心のずれのうち、実際に動かす割合
    static let strength = 0.6
    /// 動かす量の上限。図形の長い辺に対する割合
    static let limit = 0.06

    /// `alpha` は 0〜1 の濃さ(上の行から)。戻り値は、枠の幅と高さに対する動かす割合
    static func offset(alpha: [Double], width: Int, height: Int) -> CGSize {
        guard width > 0, height > 0, alpha.count == width * height else { return .zero }
        let side = Double(max(width, height)), sigma = side * blur
        // 端で切れると重心が内側に寄るので、周りに余白を足してからぼかす
        let margin = Int((sigma * 3).rounded(.up)), w = width + margin * 2, h = height + margin * 2
        var field = [Double](repeating: 0, count: w * h)
        for y in 0..<height { for x in 0..<width { field[(y + margin) * w + x + margin] = alpha[y * width + x] } }
        let kernel = (-margin...margin).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        let total = kernel.reduce(0, +)
        field = convolve(field, kernel.map { $0 / total }, w, h, horizontal: true)
        field = convolve(field, kernel.map { $0 / total }, w, h, horizontal: false)

        var mass = 0.0, mx = 0.0, my = 0.0
        for y in 0..<h {
            for x in 0..<w {
                let m = 1 - exp(-saturation * field[y * w + x])
                mass += m; mx += m * (Double(x) + 0.5); my += m * (Double(y) + 0.5)
            }
        }
        guard mass > 0 else { return .zero }
        let cap = limit * side
        let move = { (center: Double, size: Int) in min(cap, max(-cap, (Double(size) / 2 - center) * strength)) / Double(size) }
        return CGSize(width: move(mx / mass - Double(margin), width), height: move(my / mass - Double(margin), height))
    }

    private static func convolve(_ source: [Double], _ kernel: [Double], _ w: Int, _ h: Int, horizontal: Bool) -> [Double] {
        let r = kernel.count / 2, step = horizontal ? 1 : w
        var result = [Double](repeating: 0, count: source.count)
        for y in 0..<h {
            for x in 0..<w {
                let position = horizontal ? x : y, end = horizontal ? w : h, index = y * w + x
                var sum = 0.0
                for k in max(-r, -position)...min(r, end - 1 - position) { sum += source[index + k * step] * kernel[k + r] }
                result[index] = sum
            }
        }
        return result
    }

    static func offset(of image: CGImage) -> CGSize {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? offset(alpha: bytes.map { Double($0) / 255 }, width: width, height: height) : .zero
    }
}

/// 記号ごとの補正量。形は大きさによらずほぼ同じなので、一度だけ求めて使い回す
enum OpticalSymbols {
    private static var saved: [String: CGSize] = [:]

    static func offset(_ name: String) -> CGSize {
        if let value = saved[name] { return value }
        let config = UIImage.SymbolConfiguration(pointSize: 48, weight: .regular, scale: .medium)
        guard let symbol = UIImage(systemName: name, withConfiguration: config) else { return .zero }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: symbol.size, format: format).image { _ in
            symbol.withTintColor(.black, renderingMode: .alwaysOriginal).draw(at: .zero)
        }
        let value = image.cgImage.map(OpticalCenter.offset(of:)) ?? .zero
        saved[name] = value
        return value
    }
}

/// 見た目の中心が枠の中心に来る記号
struct OpticalSymbol: View {
    let name: String
    init(_ name: String) { self.name = name }

    var body: some View {
        let offset = OpticalSymbols.offset(name)
        Image(systemName: name).visualEffect { content, proxy in
            content.offset(x: proxy.size.width * offset.width, y: proxy.size.height * offset.height)
        }
    }
}

extension Label where Title == Text, Icon == OpticalSymbol {
    /// 記号を見た目の中心でそろえる一覧用のラベル
    init(_ title: String, optical symbol: String) {
        self.init { Text(title) } icon: { OpticalSymbol(symbol) }
    }
}
