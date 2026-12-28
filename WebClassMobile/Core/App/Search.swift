import SwiftUI

/// 検索のための、メッセージの件名、タイムライン、先生の名前。検索のタブを開いたときに裏で集める
@Observable
final class SearchLibrary {
    struct Mail: Codable, Hashable { let message: Message; let box: MessageBox }
    private struct Content: Codable {
        var mails: [Mail] = []
        var posts: [String: [TimelinePost]] = [:]
        var teachers: [String: [String]] = [:]
        var updatedAt: Date?
    }

    static let shared = SearchLibrary()
    private static let cacheURL = URL.applicationSupportDirectory.appending(path: "search.json")

    @ObservationIgnored private var content = Content()
    @ObservationIgnored private var isRestored = false
    @ObservationIgnored private var generation = 0
    /// 集めている途中の進み具合(0〜1)。nil は停止中
    private(set) var progress: Double?
    /// 中身が変わるたびに増える
    private(set) var version = 0

    var mails: [Mail] { content.mails }
    var posts: [String: [TimelinePost]] { content.posts }
    var teachers: [String: [String]] { content.teachers }

    private func restore() {
        guard !isRestored else { return }
        isRestored = true
        guard let data = try? Data(contentsOf: Self.cacheURL), let saved = try? JSONDecoder().decode(Content.self, from: data) else { return }
        content = saved
        version += 1
    }

    /// 6時間より古ければ集め直す。途中で画面を離れても、読んだ分は残す
    func refresh(_ model: AppModel, force: Bool = false) async {
        guard !model.isDemo else { return }
        restore()
        guard model.auth == .signedIn, progress == nil, force || (content.updatedAt ?? .distantPast).timeIntervalSinceNow < -6 * 3600 else { return }
        let current = generation, client = model.client, courses = model.home?.allCourses ?? []
        progress = 0
        defer { if current == generation { progress = nil } }
        var mails: [Mail] = [], complete = true
        for box in [MessageBox.inbox, .outbox] {
            var page = 1, pages = 1
            while page <= min(pages, 5) {
                guard let list = try? await client.messages(box, course: nil, page: page), current == generation else { complete = false; break }
                mails += list.messages.map { Mail(message: $0, box: box) }
                (page, pages) = (page + 1, list.pages)
            }
        }
        guard current == generation else { return }
        if complete { content.mails = mails; version += 1 }
        for (index, course) in courses.enumerated() {
            guard !Task.isCancelled else { return }
            if content.teachers[course.id] == nil, let info = try? await client.info(course: course.id), current == generation { content.teachers[course.id] = info.teachers.map(\.name) }
            guard current == generation else { return }
            if let page = try? await client.timeline(course, depth: 1), current == generation { content.posts[course.id] = page.posts } else { complete = false }
            guard current == generation else { return }
            version += 1
            progress = Double(index + 1) / Double(courses.count)
            // サーバーに負荷をかけないよう間隔を空ける
            try? await Task.sleep(for: .milliseconds(300))
        }
        guard current == generation else { return }
        // 今の学期にないコースの分は残さない
        let ids = Set(courses.map(\.id))
        content.posts = content.posts.filter { ids.contains($0.key) }
        content.teachers = content.teachers.filter { ids.contains($0.key) }
        if complete { content.updatedAt = .now }
        if let data = try? JSONEncoder().encode(content) { LocalStore.write(data, to: Self.cacheURL) }
    }

    func clear() {
        generation += 1
        (content, progress, isRestored) = (Content(), nil, true)
        version += 1
        try? FileManager.default.removeItem(at: Self.cacheURL)
        SearchHistory.clear()
    }
}

enum SearchHistory {
    private static let key = "searchHistory"
    static var words: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func add(_ text: String) {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard word.count > 1 else { return }
        UserDefaults.standard.set(Array(([word] + words.filter { $0 != word }).prefix(8)), forKey: key)
    }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

extension String {
    /// 大文字と小文字、全角と半角、ひらがなとカタカナの違いをなくした形
    var searchKey: String {
        folding(options: [.caseInsensitive, .widthInsensitive], locale: nil).applyingTransform(.hiraganaToKatakana, reverse: false) ?? self
    }

    /// 検索語に当たる部分を太くする
    func highlighted(_ words: [String]) -> AttributedString {
        var result = AttributedString(self)
        guard !words.isEmpty else { return result }
        // 字の種類をそろえると長さが変わることがあるので、1字ずつ元の位置を覚えておく
        var key: [Character] = [], origin: [Int] = []
        for (index, character) in enumerated() {
            for part in String(character).searchKey { key.append(part); origin.append(index) }
        }
        for word in words.map(Array.init) where !word.isEmpty && word.count <= key.count {
            var at = 0
            while at + word.count <= key.count {
                guard key[at..<at + word.count].elementsEqual(word) else { at += 1; continue }
                let start = result.characters.index(result.startIndex, offsetBy: origin[at])
                let end = result.characters.index(result.startIndex, offsetBy: origin[at + word.count - 1] + 1)
                result[start..<end].inlinePresentationIntent = .stronglyEmphasized
                result[start..<end].backgroundColor = .yellow.opacity(0.3)
                at += word.count
            }
        }
        return result
    }

    /// 最初に当たる語の前後だけを取り出す
    func excerpt(around words: [String]) -> String {
        let text = split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let characters = Array(text), keys = characters.map { String($0).searchKey }
        guard let word = words.first(where: { text.searchKey.contains($0) }), let first = word.first,
              let hit = keys.indices.first(where: { keys[$0].first == first && keys[$0...].prefix(word.count).joined().hasPrefix(word) }), hit > 20 else { return String(characters.prefix(90)) }
        return "…" + String(characters[(hit - 12)...].prefix(90))
    }
}

/// 検索できるもの1件
struct SearchEntry: Identifiable {
    enum Kind: Int, CaseIterable, Identifiable {
        case course, task, material, notice, message, post
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .course: "コース"
            case .task: "課題"
            case .material: "資料と教材"
            case .notice: "お知らせ"
            case .message: "メッセージ"
            case .post: "タイムライン"
            }
        }
    }
    enum Target {
        case course(Course), item(CourseItem), notice(Notice), message(MessageRoute), post(TimelinePostRoute)
    }

    let id: String
    let kind: Kind
    let target: Target
    let courseID: String
    /// 題名のほかに探す文章。先生の名前、フォルダ、投稿の本文など
    let body: String
    let date: Date?
    private let titleKey, courseKey, bodyKey: String

    init(_ id: String, _ kind: Kind, _ target: Target, title: String, course: String, courseID: String, body: String = "", date: Date? = nil) {
        (self.id, self.kind, self.target, self.courseID, self.body, self.date) = ("\(kind.rawValue)|\(id)", kind, target, courseID, body, date)
        (titleKey, courseKey, bodyKey) = (title.searchKey, course.searchKey, body.searchKey)
    }

    /// すべての語が、題名かコース名か本文のどこかに入っているときだけ点を返す。題名に当たるほど高い
    func score(_ words: [String]) -> Int? {
        var total = 0
        for word in words {
            if titleKey.hasPrefix(word) { total += 8 }
            else if titleKey.contains(word) { total += 6 }
            else if courseKey.contains(word) { total += 2 }
            else if bodyKey.contains(word) { total += 1 }
            else { return nil }
        }
        return total
    }

    /// 手元にある内容をすべて並べる
    static func all(_ model: AppModel, _ library: SearchLibrary) -> [SearchEntry] {
        let courses = model.home?.allCourses ?? [], byID = Dictionary(courses.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var result = courses.map { course in
            SearchEntry(course.id, .course, .course(course), title: course.shortName, course: course.name, courseID: course.id,
                        body: ((library.teachers[course.id] ?? []) + [course.schedule]).joined(separator: " "))
        }
        for item in model.snapshot?.pages.values.flatMap(\.items) ?? [] {
            result.append(SearchEntry(item.id, item.isTask ? .task : .material, .item(item), title: item.title, course: item.courseName, courseID: item.courseID,
                                      body: "\(item.folder) \(item.category)", date: item.end ?? item.start))
        }
        for notice in model.home?.notices ?? [] {
            result.append(SearchEntry(notice.id, .notice, .notice(notice), title: notice.title, course: notice.source,
                                      courseID: courses.first { $0.shortName == notice.source.shortCourseName }?.id ?? ""))
        }
        for mail in library.mails {
            let message = mail.message
            result.append(SearchEntry("\(mail.box.rawValue)|\(message.id)", .message, .message(MessageRoute(message: message, box: mail.box)), title: message.subject, course: message.course,
                                      courseID: courses.first { $0.shortName == message.course.shortCourseName }?.id ?? "", body: message.person))
        }
        for (id, posts) in library.posts {
            guard let course = byID[id] else { continue }
            for (index, post) in posts.enumerated() {
                result.append(SearchEntry("\(id)|\(index)|\(post.date)", .post, .post(TimelinePostRoute(course: course, post: post)), title: post.title, course: course.name, courseID: id,
                                          body: post.author + " " + post.body.map(\.text).joined(), date: post.posted))
            }
        }
        return result
    }
}
