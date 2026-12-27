import SwiftUI

/// ショートカットのオートメーションで、裏での確認の回数を増やす方法の案内
struct AutomationGuideView: View {
    @Environment(\.openURL) private var openURL

    /// iOS 27 からは、オートメーションをショートカットの中に作る
    private static let steps: [String] = if #available(iOS 27, *) {
        ["「ショートカット」で新しいショートカットを作り、「編集」をタップします。",
         "「オートメーション」から「アプリ」を選び、よく使うアプリを指定します。",
         "「新着」と検索し、「新着を確認」を追加します。"]
    } else {
        ["「ショートカット」の「オートメーション」で、新しいオートメーションを作ります。",
         "「アプリ」を選び、よく使うアプリと「すぐに実行」を指定します。",
         "「新着」と検索し、「新着を確認」を追加します。"]
    }

    var body: some View {
        Form {
            Section {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                    Label(step, systemImage: "\(index + 1).circle.fill")
                }
            } footer: { Text("指定したアプリを開くと、新着を確認します。前回の確認から10分以内なら省きます。") }
            Section {
                Button("ショートカットを開く") { openURL(URL(string: "shortcuts://")!) }
            }
        }
        .tightTop()
        .navigationTitle("確認の回数を増やす")
        .navigationBarTitleDisplayMode(.inline)
    }
}
