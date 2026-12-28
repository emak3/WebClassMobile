import Testing
import WebKit
@testable import WebClassMobile

/// 架空のコースのページを WebView に読ませ、教材を漏れなく正しく読み取れるかを確かめる
struct CoursePageTests {
    private let course = Course(id: "C1", name: "架空の科目", detail: "2026-前期-月1・2")

    private struct Row {
        var id = "", title = "", kind = "レポート", period = "", end = 0, runs = 0, isOpen = true, folder = "第1回"
        var html: String {
            let name = isOpen ? "<a href='/webclass/do_contents.php?reset_status=1&set_contents_id=\(id)'>\(title)</a>" : "<div>\(title)</div>"
            let label = period.isEmpty ? "" : """
            <div class="cm-contentsList_contentDetailListItem"><div class="cm-contentsList_contentDetailListItemLabel">利用可能期間</div><div>\(period)</div></div>
            """
            return """
            <div class="cl-contentsList_folder"><h4 class="panel-title">\(folder)</h4>
            <section data-contents-id="\(id)" data-end-date="\(end)" data-exec-count="\(runs)" class="cl-contentsList_listGroupItem">
            <h4 class="cm-contentsList_contentName">\(name)</h4><div class="cl-contentsList_categoryLabel">\(kind)</div>\(label)
            <a href="/webclass/course.php/C1/contents/\(id)/?acs_=1">詳細</a><a href="/webclass/course.php/C1/contents/\(id)/history">利用回数 \(runs)</a>
            </section></div>
            """
        }
    }

    /// `scores` が nil なら、得点表を読めなかったことにする
    private func read(_ body: String, scores: [String: String]?, late: Bool = false) async throws -> CoursePage {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 800))
        let table = scores.map { "<table id=PersonalScoreSheet>" + $0.map { "<tr><th class=contents-title><a href=/webclass/course.php/C1/contents/\($0)/>x</a></th><td>\($1)</td></tr>" }.joined() + "</table>" }
        view.loadHTMLString("<body><a href='/webclass/logout.php'>x</a><main></main></body>", baseURL: URL(string: "https://example.invalid/webclass/"))
        while view.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        _ = try await view.callAsyncJavaScript("""
        window.fetch = async () => ({ ok: table !== '', text: async () => table });
        const show = () => { document.querySelector('main').innerHTML = body; };
        late ? setTimeout(show, 700) : show();
        """, arguments: ["body": body, "table": table ?? "", "late": late], in: nil, contentWorld: .page)
        let json = try #require(try await view.callAsyncJavaScript(Scripts.course, arguments: ["courseID": "C1"], in: nil, contentWorld: .page) as? String)
        return try JSONDecoder().decode(RawCourse.self, from: Data(json.utf8)).page(in: course)
    }

    @Test func readsEveryRow() async throws {
        let rows = [Row(id: "a", title: "課題①", period: "2026/10/01 09:00 - 2026/10/08 12:00", end: 1_791_428_459),
                    Row(id: "b", title: "締切なし", kind: "自習", runs: 1), Row(id: "c", title: "資料", kind: "資料"),
                    Row(id: "d", title: "終わった課題", period: "2026/04/01 09:00 - 2026/04/08 12:00", runs: 2, isOpen: false),
                    Row(id: "e", title: "採点済み", runs: 1)]
        let page = try await read(rows.map(\.html).joined(), scores: ["a": "未", "b": "*[0]", "d": "*[0]", "e": "8"])
        #expect(page.items.map(\.title) == ["課題①", "締切なし", "資料", "終わった課題", "採点済み"])
        #expect(page.items.map(\.status) == [.pending, .opened, .unknown, .opened, .submitted])
        #expect(page.items.map(\.contentsID) == ["a", "b", "c", "d", "e"])
        #expect(page.items.map(\.isTask) == [true, true, false, true, true])
        #expect(page.items[0].end == Date(timeIntervalSince1970: 1_791_428_459))
        #expect(page.items[1].end == nil)
        #expect(!page.items[3].canOpen && page.items[3].end != nil)
        #expect(page.lacksScores == nil && page.lacksItems == nil)
    }

    /// 番号は、期間の表示がなくても締切として使う
    @Test func usesExactDeadline() async throws {
        let page = try await read(Row(id: "a", title: "課題", end: 1_791_428_459).html, scores: [:])
        #expect(page.items[0].end == Date(timeIntervalSince1970: 1_791_428_459))
    }

    @Test func waitsForLateRows() async throws {
        let page = try await read(Row(id: "a", title: "遅れて出る課題").html, scores: ["a": "未"], late: true)
        #expect(page.items.count == 1)
    }

    @Test func keepsOldContentsWhenUnreadable() async throws {
        let html = Row(id: "a", title: "課題", runs: 1).html
        let old = try await read(html, scores: ["a": "8"])
        let half = try await read(html, scores: nil)
        #expect(half.lacksScores == true && half.items[0].status == .unknown)
        #expect(half.filled(from: old).items[0].status == .submitted)

        let broken = try await read("<p>一時的な障害</p>", scores: nil)
        #expect(broken.lacksItems == true && broken.filled(from: old).items.count == 1)
        let empty = try await read("<p>教材がありません</p>", scores: ["x": "1"])
        #expect(empty.lacksItems == nil && empty.filled(from: old).items.isEmpty)
    }
}
