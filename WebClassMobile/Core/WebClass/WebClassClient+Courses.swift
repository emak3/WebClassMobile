import WebKit

extension WebClassClient {
    func home() async throws -> HomePage {
        try await serial { try await self.readHome() }
    }

    func selectTerm(year: String, semester: String) async throws -> HomePage {
        try await serial {
            _ = try await self.readHome()
            let ok = try await self.run(Scripts.selectTerm, ["year": year, "semester": semester]) as? Bool
            guard ok == true else { throw ClientError.unexpectedPage }
            try await self.wait { $0.loggedIn && $0.complete }
            return try await self.decode(HomePage.self, Scripts.home)
        }
    }

    func course(_ course: Course) async throws -> CoursePage {
        try await serial {
            try await self.open(Site.course(course.id)) {
                $0.complete && $0.path.contains("/course.php/\(course.id)") && !$0.path.hasSuffix("/login")
            }
            return try await self.decode(RawCourse.self, Scripts.course, ["courseID": course.id]).page(in: course)
        }
    }

    /// 今年度の、すべての学期のコース。コースのページは開かずに、名前だけを読む
    func yearCourses() async throws -> [Course] {
        // 年度の変わり目には、次の年度のコースが先に出ることがある
        let year = Calendar(identifier: .gregorian).component(.year, from: .now.addingTimeInterval(-90 * 86_400))
        return try await read([Course].self, Scripts.yearCourses, ["year": year])
    }

    /// コースのページにあるタイムラインを読む。`depth` は、過去の記録をさかのぼる回数に1を足したもの
    func timeline(_ course: Course, depth: Int) async throws -> TimelinePage {
        try await serial {
            try await self.open(Site.course(course.id)) {
                $0.complete && $0.path.contains("/course.php/\(course.id)") && !$0.path.hasSuffix("/login")
            }
            var page = try await self.settledTimeline(after: 0)
            for _ in 1..<max(depth, 1) where page.hasMore {
                guard try await self.run(Scripts.olderTimeline) as? Bool == true else { break }
                page = try await self.settledTimeline(after: page.posts.count)
            }
            return page
        }
    }

    /// 投稿は後から届くので、増えるか、読み込みの印が消えるまで待つ
    func settledTimeline(after count: Int) async throws -> TimelinePage {
        let started = Date.now
        while true {
            try await Task.sleep(for: .milliseconds(250))
            let page = try? await self.decode(TimelinePage.self, Scripts.timeline)
            let elapsed = Date.now.timeIntervalSince(started)
            if let page {
                if !page.busy, page.posts.count > count || elapsed > 3 { return page }
                if !page.exists, elapsed > 5 { throw ClientError.unexpectedPage }
            }
            if elapsed > 20 { throw ClientError.timeout }
        }
    }

    func readHome() async throws -> HomePage {
        try await open(Site.root) { $0.loggedIn && $0.complete }
        return try await decode(HomePage.self, Scripts.home)
    }

    /// 処理を一つずつ順番に行い、アプリ内ブラウザの使用中は待つ

    func notice(id: String) async throws -> NoticeDocument {
        try await serial {
            try await self.open(Site.url("information.php/post/\(id)/")) { $0.complete && $0.path.contains("/information.php/post/") }
            return try await self.decode(NoticeDocument.self, Scripts.notice)
        }
    }

    func noticeList(page: Int = 1) async throws -> NoticeList {
        try await serial {
            try await self.open(Site.url("information.php/" + (page > 1 ? "?page=\(page)" : ""))) { $0.complete && $0.path.contains("/information.php") }
            return try await self.decode(NoticeList.self, Scripts.noticeList)
        }
    }

    /// ログイン中の Cookie を使い、WebClass のファイルを一時フォルダに保存する
    func file(_ url: URL, name: String) async throws -> URL {
        guard Site.contains(url) else { throw ClientError.unsupported }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        for cookie in await WKWebsiteDataStore.default().httpCookieStore.allCookies() { config.httpCookieStorage?.setCookie(cookie) }
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var (temporary, response) = try await session.download(from: url)
        // 添付資料は、本体へのリンクが書かれた小さなページを一度挟んで渡される
        if response.mimeType == "text/html", let page = try? String(contentsOf: temporary, encoding: .utf8),
           let link = page.firstMatch(of: /href=['"](\/webclass\/download\.php\/[^'"]+)['"]/),
           let target = URL(string: link.1.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: Site.root)?.absoluteURL,
           Site.contains(target) {
            (temporary, response) = try await session.download(from: target)
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType != "text/html" else { throw ClientError.unexpectedPage }
        let destination = try LocalStore.newFile(name)
        try FileManager.default.moveItem(at: temporary, to: destination)
        LocalStore.protect(destination)
        return destination
    }
}
