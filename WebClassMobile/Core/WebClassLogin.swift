import WebKit

/// WebClass の自動ログイン。ログインが切れたときに、保存した ID とパスワードでログインし直す
@Observable
final class WebClassLogin {
    static let shared = WebClassLogin()

    private(set) var isSaved: Bool
    /// 自動ログインを止めている理由。利用者が自分でログインするか、入れ直すまで試さない
    private(set) var problem: String? { didSet { UserDefaults.standard.set(problem, forKey: Self.problemKey) } }

    /// ID とパスワードを入れてよいページ。学校の WebClass と、共通アカウントで使う Microsoft のログインページだけ
    static var origins: [String] {
        [origin(Site.root)] + (School.shared.usesSSO ? ["https://login.microsoftonline.com"] : [])
    }
    static func origin(_ url: URL) -> String { "\(url.scheme ?? "https")://\(url.host() ?? "")" + (url.port.map { ":\($0)" } ?? "") }

    /// 理由のはっきりしない失敗の後、間を空けている
    var isWaiting: Bool { problem == nil && (UserDefaults.standard.object(forKey: Self.retryKey) as? Date ?? .distantPast) > .now }
    /// 自動ログインを続けられる
    var isOn: Bool { isSaved && problem == nil }

    private static let problemKey = "webClassLoginProblem", retryKey = "webClassLoginRetryAt", missesKey = "webClassLoginMisses"
    private static let wrongKey = "webClassLoginWrong", logKey = "webClassLoginLog"

    private init() {
        isSaved = SavedLogin.load(.webClass) != nil
        problem = UserDefaults.standard.string(forKey: Self.problemKey)
    }

    /// 今すぐ自動ログインに使える情報
    var usable: SavedLogin? {
        guard problem == nil, !isWaiting else { return nil }
        return SavedLogin.load(.webClass)
    }

    /// 利用者が見ているログインページに入れてよい情報。間違いだとわかっているものは入れない
    var fillable: SavedLogin? { UserDefaults.standard.bool(forKey: Self.wrongKey) ? nil : SavedLogin.load(.webClass) }

    /// 今のログインとは別に、まっさらな状態でログインを試し、できたときだけ保存する
    func save(user: String, password: String) async throws {
        let login = SavedLogin(.webClass, user: user, password: password)
        let store = WKWebsiteDataStore.nonPersistent()
        try await WebClassClient(isMain: false, store: store).signIn(login)
        guard login.save(.webClass) else { throw ClientError.network("ログインはできましたが、ID とパスワードをキーチェーンに保存できませんでした。") }
        // 前のログインが無効になることがあるので、新しいログインに切り替える
        for cookie in await store.httpCookieStore.allCookies() { await WKWebsiteDataStore.default().httpCookieStore.setCookie(cookie) }
        isSaved = true
        resume()
    }

    func forget() {
        SavedLogin.delete(.webClass)
        isSaved = false
        resume()
    }

    /// ログインできたので、止めていた自動ログインを使えるようにする
    func resume() {
        problem = nil
        for key in [Self.retryKey, Self.missesKey, Self.wrongKey] { UserDefaults.standard.removeObject(forKey: key) }
    }

    /// 利用者がもう一度試すことを選んだ
    func retryNow() { UserDefaults.standard.removeObject(forKey: Self.retryKey) }

    func reload() {
        let now = SavedLogin.load(.webClass) != nil
        if now != isSaved { isSaved = now }
    }

    func succeeded() {
        note("ok")
        resume()
    }

    /// 保存した情報は消さない。もう送らないほうがよいときは止め、はっきりしないときは間を空けて試す
    func failed(_ error: Error) {
        switch error {
        case ClientError.loginRejected(let message):
            // 間違った情報を送り続けるとアカウントが止められることがある
            note("rejected")
            UserDefaults.standard.set(true, forKey: Self.wrongKey)
            problem = message
        case ClientError.extraStep:
            note("extra")
            problem = error.localizedDescription
        case ClientError.loginStuck:
            let misses = UserDefaults.standard.integer(forKey: Self.missesKey) + 1
            note("stuck \(misses)")
            UserDefaults.standard.set(misses, forKey: Self.missesKey)
            if misses >= 3 { problem = error.localizedDescription + "「ログイン」から自分でログインしてください。" } else { UserDefaults.standard.set(Date.now + (misses == 1 ? 5 : 30) * 60, forKey: Self.retryKey) }
        // 通信の失敗や中断は、次の機会にそのまま試す
        default: note("other")
        }
    }

    /// 後から原因を調べるための、時刻と結果だけの記録。ページの内容や ID は残さない
    private func note(_ result: String) {
        let store = UserDefaults.standard
        store.set(Array(((store.stringArray(forKey: Self.logKey) ?? []) + ["\(Date.now.ISO8601Format()) \(result)"]).suffix(30)), forKey: Self.logKey)
    }
}
