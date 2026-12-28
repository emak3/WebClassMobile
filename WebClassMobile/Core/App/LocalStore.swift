import Foundation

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

    /// ほかのアプリや WebView が作ったファイルを、ロック中は読めない形にする
    static func protect(_ url: URL) {
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path(percentEncoded: false))
    }

    /// ログインの Cookie などが入る WebView の保存場所を、端末のバックアップに含めない
    static func keepOutOfBackup() {
        for name in ["WebKit", "Cookies", "HTTPStorages"] {
            var url = URL.libraryDirectory.appending(path: name), values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
    }

    static func clearFiles() {
        try? FileManager.default.removeItem(at: files)
        PickedFile.removeAll()
    }
}
