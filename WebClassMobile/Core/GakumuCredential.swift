import Foundation
import Security

/// 学務システムの自動ログインに使う ID とパスワード。
/// iOS のキーチェーンが暗号化して持つ。ロック中は読めず、iCloud やほかの端末にも渡らない
struct GakumuCredential: Codable, Equatable {
    /// この情報を入力した接続先。違う場所には決して送らない
    let site: String
    let user: String
    let password: String

    private static let installedKey = "gakumuCredentialReady"

    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: (Bundle.main.bundleIdentifier ?? "WebClassMobile") + ".gakumu",
         kSecAttrAccount: "login",
         kSecAttrSynchronizable: false]
    }

    static func load() -> GakumuCredential? {
        // キーチェーンはアプリを削除しても残る。入れ直した直後に、前の人の情報でログインしないようにする
        guard UserDefaults.standard.bool(forKey: installedKey) else { delete(); return nil }
        var query = query
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        let saved = try? JSONDecoder().decode(GakumuCredential.self, from: data)
        guard let saved, GakumuSite.isSet, saved.site == GakumuSite.root.absoluteString else { delete(); return nil }
        return saved
    }

    /// 保存できたかを返す
    func save() -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        Self.delete()
        var item = Self.query
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { return false }
        UserDefaults.standard.set(true, forKey: Self.installedKey)
        return true
    }

    @discardableResult
    static func delete() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
