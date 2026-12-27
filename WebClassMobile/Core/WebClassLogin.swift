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

    private static let problemKey = "webClassLoginProblem", retryKey = "webClassLoginRetry"

    private init() {
        isSaved = SavedLogin.load(.webClass) != nil
        problem = UserDefaults.standard.string(forKey: Self.problemKey)
    }

    /// 今すぐ自動ログインに使える情報
    var usable: SavedLogin? {
        let retry = UserDefaults.standard.object(forKey: Self.retryKey) as? Date ?? .distantPast
        guard problem == nil, retry < .now else { return nil }
        return SavedLogin.load(.webClass)
    }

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

    /// 利用者が自分でログインできたので、止めていた自動ログインを使えるようにする
    func resume() {
        problem = nil
        UserDefaults.standard.removeObject(forKey: Self.retryKey)
    }

    func reload() { isSaved = SavedLogin.load(.webClass) != nil }

    func failed(_ error: Error) {
        switch error {
        case ClientError.loginRejected(let message):
            // 間違った情報を送り続けるとアカウントが止められることがあるので、消してやめる
            SavedLogin.delete(.webClass)
            isSaved = false
            problem = message
        case ClientError.extraStep, ClientError.loginStuck: problem = error.localizedDescription
        case ClientError.interrupted, ClientError.network: break
        // 結果がわからないまま何度も送らない
        default: UserDefaults.standard.set(Date.now + 3600, forKey: Self.retryKey)
        }
    }
}
