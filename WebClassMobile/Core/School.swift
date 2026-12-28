import Foundation

/// 利用者が入力した、学校の WebClass と学務システムの場所。
/// 学校のアドレスはソースに書かず、この端末にだけ保存する
@Observable
final class School {
    static let shared = School()

    private(set) var webClass: URL?
    private(set) var gakumu: URL?
    /// 学校の共通アカウントのログインページを使うか。false なら WebClass 自身のログインページを使う
    private(set) var usesSSO: Bool

    private static let webClassKey = "webClassAddress", gakumuKey = "gakumuAddress", ssoKey = "usesSSO"

    private init() {
        usesSSO = true
        restore()
    }

    /// 再起動してから一度もロックを外していないと設定を読めない。その間に起動していたら、後で読み直す
    func restore() {
        let saved = UserDefaults.standard
        guard webClass == nil, saved.string(forKey: Self.webClassKey) != nil else { return }
        webClass = saved.string(forKey: Self.webClassKey).flatMap { Self.webClassRoot($0) }
        gakumu = saved.string(forKey: Self.gakumuKey).flatMap { Self.gakumuRoot($0) }
        usesSSO = saved.object(forKey: Self.ssoKey) == nil || saved.bool(forKey: Self.ssoKey)
    }

    func save(webClass: URL, gakumu: URL?, usesSSO: Bool) {
        (self.webClass, self.gakumu, self.usesSSO) = (webClass, gakumu, usesSSO)
        let store = UserDefaults.standard
        store.set(webClass.absoluteString, forKey: Self.webClassKey)
        store.set(gakumu?.absoluteString, forKey: Self.gakumuKey)
        store.set(usesSSO, forKey: Self.ssoKey)
        SavedLogin.clearLeftovers()
        WebClassLogin.shared.reload()
    }

    /// ログインページなど、WebClass のどのページのアドレスからでも入口を求める
    static func webClassRoot(_ text: String) -> URL? {
        guard var parts = components(text) else { return nil }
        parts.path = "/webclass/"
        return parts.url
    }

    /// 学務システムは学校ごとに置き場所が違うことがあるので、入力されたページと同じ階層を使う
    static func gakumuRoot(_ text: String) -> URL? {
        guard var parts = components(text) else { return nil }
        let last = parts.path.split(separator: "/").last.map(String.init) ?? ""
        if last.isEmpty { parts.path = "/unias/" }
        // 「CMA010.do」のようなページの名前は除き、「/unias」のように最後の / がないものは補う
        else if !parts.path.hasSuffix("/") { parts.path = last.contains(".") ? String(parts.path.dropLast(last.count)) : parts.path + "/" }
        if parts.path == "/" { parts.path = "/unias/" }
        return parts.url
    }

    /// 暗号化されない http は受け付けない。ID や Cookie を送る先なので、紛らわしい書き方のものも除く
    private static func components(_ text: String) -> URLComponents? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, var parts = URLComponents(string: text.contains("://") ? text : "https://" + text),
              let host = parts.host, parts.user == nil, parts.password == nil else { return nil }
        parts.query = nil
        parts.fragment = nil
        parts.scheme = parts.scheme?.lowercased()
        parts.host = host.lowercased()
        #if DEBUG
        if parts.scheme == "http", host == "localhost" { return parts }
        #endif
        return parts.scheme == "https" && host.contains(".") && !host.hasSuffix(".") ? parts : nil
    }
}

enum Site {
    /// 未設定のときに使う、どこにもつながらない場所(RFC 2606)
    private static let nowhere = URL(string: "https://unset.invalid/webclass/")!
    static var root: URL { School.shared.webClass ?? nowhere }
    static var host: String { root.host() ?? "" }
    static var login: URL { url(School.shared.usesSSO ? "login.php?auth_mode=SAML" : "login.php") }
    static func url(_ path: String) -> URL { URL(string: path, relativeTo: root)?.absoluteURL ?? root }
    static func course(_ id: String) -> URL { url("course.php/\(id)/login") }
    /// ログインの情報を付けて読んでよいアドレスか
    static func contains(_ url: URL) -> Bool { url.host() == host && url.scheme == root.scheme && url.port == root.port }
}

/// 学務システム(出席、成績、授業予定、シラバス)の場所
enum GakumuSite {
    private static let nowhere = URL(string: "https://unset.invalid/unias/")!
    static var isSet: Bool { School.shared.gakumu != nil }
    static var root: URL { School.shared.gakumu ?? nowhere }
    static var host: String { root.host() ?? "" }
    static func url(_ path: String) -> URL { URL(string: path, relativeTo: root)?.absoluteURL ?? root }
}

extension String {
    /// サーバーが付けたファイル名を、保存先のフォルダから出られない形にする
    var safeFileName: String {
        let name = components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        // 拡張子を残したまま、ファイルシステムの上限(255バイト)に収める
        guard !name.isEmpty, !name.allSatisfy({ $0 == "." }) else { return "file" }
        guard name.utf8.count > 200 else { return name }
        let ext = String((name as NSString).pathExtension.prefix(10))
        return String((name as NSString).deletingPathExtension.prefix(50)) + (ext.isEmpty ? "" : "." + ext)
    }
}

/// 時間割や成績など、端末に残す内容の置き場所
enum LocalStore {
    /// 開いた資料やダウンロードしたもの。起動時とログアウト時に消す
    static let files = URL.temporaryDirectory.appending(path: "materials")

    static func newFile(_ name: String) throws -> URL {
        let folder = files.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: name.safeFileName)
    }

    /// ロック中は読めない形で書き、成績などがバックアップで外に出ないようにする
    static func write(_ data: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: url, options: [.atomic, .completeFileProtection])) != nil else { return }
        var url = url, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    static func clearFiles() {
        try? FileManager.default.removeItem(at: files)
        PickedFile.removeAll()
    }
}
