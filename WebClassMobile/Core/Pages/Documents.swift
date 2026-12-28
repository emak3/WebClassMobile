import Foundation

/// WebClass の文章。リンクだけを残して、アプリの文字で表示する
struct TextRun: Codable, Hashable {
    let text: String
    let href: String?
}

extension [TextRun] {
    var attributed: AttributedString {
        var result = AttributedString()
        for run in self {
            var part = AttributedString(run.text)
            if let url = run.href.flatMap(URL.init(string:)), url.isSafeLink { part.link = url }
            result += part
        }
        return result
    }
}

struct Attachment: Codable, Hashable, Identifiable {
    let name: String
    let url: String
    var id: String { url }
}

/// 資料の1ページ(節)。多くは PDF などのファイルが1つ入っている
struct MaterialPage: Decodable, Hashable, Identifiable {
    let number: Int
    let title: String
    /// WebClass が本文を表示する URL
    let url: String
    /// 本文のファイルそのものの URL。文章だけのページでは空
    let file: String
    let attachments: [Attachment]
    var id: Int { number }

    var fileURL: URL? {
        guard let url = URL(string: file), !["", "html", "htm", "php"].contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }
}

struct MaterialDocument: Decodable, Hashable {
    /// pages = 本文がある / info = 開始前の説明 / player = SCORM などの動く教材
    let state: String
    let note: [TextRun]
    let canStart: Bool
    let pages: [MaterialPage]
}

struct NoticeDocument: Decodable {
    let title: String
    let issuer: String
    let date: String
    let body: [TextRun]
    /// 画像や表など、文字だけでは伝わらない内容を含む
    let hasMedia: Bool
}

struct NoticeList: Decodable {
    let notices: [Notice]
    let hasMore: Bool
}
