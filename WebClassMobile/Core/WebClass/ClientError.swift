import Foundation

enum ClientError: LocalizedError {
    case needsLogin, timeout, interrupted, unexpectedPage, unsupported
    case network(String)
    /// 自動ログインで、ID かパスワードが受け付けられなかった
    case loginRejected(String)
    /// 自動ログインで、スマホでの確認など、利用者がその場で行う手順を求められた
    case extraStep
    /// 自動ログインで、進め方のわからない画面に着いた
    case loginStuck(String)
    /// ファイルを WebClass のページが受け付けなかった。まだ送っていない
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .needsLogin: "ログインが必要です。"
        case .timeout: "WebClass の応答がありません。通信環境を確認して、もう一度お試しください。"
        case .interrupted: "読み込みを中断しました。"
        case .unexpectedPage: "WebClass のページを読み取れませんでした。"
        case .unsupported: "この教材はアプリ内の表示に対応していません。"
        case .loginRejected(let message): message
        case .extraStep: "ログインに、確認コードの入力やスマートフォンでの承認などが必要です。「ログイン」から自分でログインしてください。"
        case .loginStuck(let page): "自動ログインが、途中の\(page.isEmpty ? "" : "「\(page)」という")画面で止まりました。"
        case .network(let message), .rejected(let message): message
        }
    }
}
