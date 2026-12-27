import Foundation
import Security
import UIKit

/// 自動ログインに使う ID とパスワード。
/// iOS のキーチェーンが暗号化して持つ。iCloud やほかの端末には渡らない
struct SavedLogin: Codable, Equatable {
    enum Place { case webClass, gakumu }

    /// この情報を入力した接続先。違う場所には決して送らない
    let site: String
    let user: String
    let password: String

    init(_ place: Place, user: String, password: String) {
        (site, self.user, self.password) = (place.site ?? "", user, password)
    }

    static func load(_ place: Place) -> SavedLogin? {
        // キーチェーンはアプリを削除しても残る。入れ直した直後に、前の人の情報でログインしないようにする
        guard UserDefaults.standard.bool(forKey: place.installedKey) else {
            // 再起動してから一度もロックを外していないと設定を読めないので、消さずに次を待つ
            if UIApplication.shared.isProtectedDataAvailable { delete(place) }
            return nil
        }
        var query = place.query
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        guard let saved = try? JSONDecoder().decode(SavedLogin.self, from: data), let site = place.site, saved.site == site else { delete(place); return nil }
        return saved
    }

    /// 保存できたかを返す
    func save(_ place: Place) -> Bool {
        guard !site.isEmpty, let data = try? JSONEncoder().encode(self) else { return false }
        Self.delete(place)
        var item = place.query
        item[kSecValueData] = data
        item[kSecAttrAccessible] = place.access
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { return false }
        UserDefaults.standard.set(true, forKey: place.installedKey)
        return true
    }

    @discardableResult
    static func delete(_ place: Place) -> Bool {
        let status = SecItemDelete(place.query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

private extension SavedLogin.Place {
    var name: String { self == .webClass ? "webclass" : "gakumu" }
    var installedKey: String { self == .webClass ? "webClassLoginReady" : "gakumuCredentialReady" }
    /// 接続先と、共通アカウントを使うかどうか。どちらかが変わったら使わない
    var site: String? {
        switch self {
        case .webClass: School.shared.webClass.map { $0.absoluteString + (School.shared.usesSSO ? "#sso" : "") }
        case .gakumu: GakumuSite.isSet ? GakumuSite.root.absoluteString : nil
        }
    }
    /// 通知の確認はロック中にも動くので、WebClass の分は、再起動後に一度ロックを外せば読める。学務システムの分はロック中は読めない
    var access: CFString { self == .webClass ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly : kSecAttrAccessibleWhenUnlockedThisDeviceOnly }
    var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: (Bundle.main.bundleIdentifier ?? "WebClassMobile") + "." + name,
         kSecAttrAccount: "login",
         kSecAttrSynchronizable: false]
    }
}
