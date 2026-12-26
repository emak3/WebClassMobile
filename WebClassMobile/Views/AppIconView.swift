import SwiftUI

/// 選べるアプリアイコン。絵は `scripts/make_app_icons.py` で作る。
/// rawValue はシステムに渡す名前なので、変えない。
enum AppIcon: String, CaseIterable, Identifiable {
    case standard = "AppIcon"
    case yellow = "AppIconYellow", red = "AppIconRed", pink = "AppIconPink", purple = "AppIconPurple"
    case blue = "AppIconBlue", green = "AppIconGreen", white = "AppIconWhite", black = "AppIconBlack"
    case heart = "AppIconHeart", cat = "AppIconCat", note = "AppIconNote", hologram = "AppIconHologram"

    static let colors: [AppIcon] = [.standard, .yellow, .red, .pink, .purple, .blue, .green, .white, .black]
    static let designs: [AppIcon] = [.heart, .cat, .note, .hologram]

    var id: Self { self }
    var preview: String { rawValue + "Preview" }

    var name: String {
        switch self {
        case .standard: "標準"
        case .yellow: "イエロー"
        case .red: "レッド"
        case .pink: "ピンク"
        case .purple: "パープル"
        case .blue: "ブルー"
        case .green: "グリーン"
        case .white: "ホワイト"
        case .black: "ブラック"
        case .heart: "ハート"
        case .cat: "ネコ"
        case .note: "ノート"
        case .hologram: "ホログラム"
        }
    }

    /// いまホーム画面に出ているもの。アプリには保存せず、いつもシステムに聞く
    static var current: AppIcon { UIApplication.shared.alternateIconName.flatMap(AppIcon.init) ?? .standard }
}

struct AppIconView: View {
    @Binding var icon: AppIcon
    @State private var failed = false

    var body: some View {
        Form {
            section("色", AppIcon.colors)
            section("デザイン", AppIcon.designs)
        }
        .navigationTitle("アプリアイコン")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: icon)
        .alert("アイコンを変更できませんでした", isPresented: $failed) {}
    }

    private func section(_ title: String, _ icons: [AppIcon]) -> some View {
        Section(title) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8, alignment: .top)], spacing: 16) {
                ForEach(icons, content: tile)
            }
            .padding(.vertical, 8)
        }
    }

    private func tile(_ item: AppIcon) -> some View {
        Button { Task { await select(item) } } label: {
            VStack(spacing: 6) {
                Image(item.preview).resizable().frame(width: 60, height: 60)
                    .padding(5)
                    .overlay {
                        RoundedRectangle(cornerRadius: 19, style: .continuous)
                            .strokeBorder(.tint, lineWidth: 3).opacity(item == icon ? 1 : 0)
                    }
                Text(item.name).font(.caption).foregroundStyle(.primary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(item == icon ? .isSelected : [])
    }

    private func select(_ item: AppIcon) async {
        guard item != icon else { return }
        let previous = icon
        icon = item // 印は押した瞬間に移す
        do { try await UIApplication.shared.setAlternateIconName(item == .standard ? nil : item.rawValue) } catch {
            icon = previous
            failed = true
        }
    }
}
