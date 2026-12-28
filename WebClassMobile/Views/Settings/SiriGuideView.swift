import SwiftUI

/// Siri への話しかけ方の一覧。言葉は `WebClassShortcuts` に登録したものと同じにする
struct SiriGuideView: View {
    @Environment(\.openURL) private var openURL

    private static let phrases: [(phrase: String, icon: String)] = [
        ("WebClassで課題を確認", "checklist"),
        ("WebClassで明日の授業を教えて", "calendar"),
        ("WebClassで出席状況を確認", "person.crop.circle.badge.checkmark"),
        ("WebClassでシラバスを検索", "book"),
        ("WebClassで(科目名)のシラバスを開いて", "text.book.closed"),
    ]

    var body: some View {
        Form {
            Section {
                ForEach(Self.phrases, id: \.phrase) { item in
                    Label(item.phrase, systemImage: item.icon)
                }
            } footer: { Text("Siri を呼び出して、このように話しかけます。") }
            Section {
                Button("ショートカットを開く") { openURL(URL(string: "shortcuts://")!) }
            }
        }
        .tightTop()
        .navigationTitle("Siri とショートカット")
        .navigationBarTitleDisplayMode(.inline)
    }
}
