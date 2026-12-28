import WebKit

/// ログインページを一歩進めた結果
struct LoginStep: Decodable {
    let state: String
    let message, page, heading: String?
    let atSchool: Bool?

    /// ページの作りに触られないよう、ページのスクリプトとは別の場所で動かす
    static func run(in webView: WKWebView, _ login: SavedLogin, sent: Bool) async -> LoginStep? {
        guard let json = try? await webView.callAsyncJavaScript(Scripts.signIn, arguments: [
            "user": login.user, "password": login.password, "origins": WebClassLogin.origins, "sent": sent], in: nil, contentWorld: .defaultClient) as? String else { return nil }
        return try? JSONDecoder().decode(LoginStep.self, from: Data(json.utf8))
    }
}
