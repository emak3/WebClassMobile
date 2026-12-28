import UniformTypeIdentifiers
import WebKit

extension WebClassClient {
    /// 自分のレポートの回答ページを読み、提出したファイルがあるかを調べる。読むだけで、提出はしない
    func report(courseID: String, contentsID: String) async throws -> ReportCheck {
        try await check(Scripts.report, courseID, ["courseID": courseID, "contentsID": contentsID])
    }

    /// 自習やテストの結果を1問ずつ読み、答え残しや点を調べる。読むだけで、教材は開かない
    func quizCheck(courseID: String, contentsID: String, strict: Bool) async throws -> ReportCheck {
        try await check(Scripts.quizCheck, courseID, ["courseID": courseID, "contentsID": contentsID, "strict": strict])
    }

    func check(_ script: String, _ courseID: String, _ arguments: [String: Any]) async throws -> ReportCheck {
        try await serial {
            if self.openedCourse != courseID {
                try await self.open(Site.course(courseID)) {
                    $0.complete && $0.path.contains("/course.php/\(courseID)") && !$0.path.hasSuffix("/login")
                }
                self.openedCourse = courseID
            }
            do {
                return try await self.decode(ReportCheck.self, script, arguments)
            } catch {
                self.openedCourse = nil
                throw error
            }
        }
    }

    // MARK: レポートの提出

    /// 提出ページの手前まで開く。「開始」は押さない。送信後と比べるため、先に今のファイルを読む
    func openReport(_ item: CourseItem, known: ReportCheck?) async throws -> (ReportPage, [ReportFile]) {
        guard item.isReport, let id = item.contentsID else { throw ClientError.unsupported }
        var files: [ReportFile] = []
        do {
            if let known { files = known.files ?? [] }
            else { files = try await report(courseID: item.courseID, contentsID: id).files ?? [] }
        } catch let error as ClientError {
            throw error
        } catch {
            // 一度も開いていない課題には、結果のページがないことがある
            guard item.execCount == 0 else { throw ClientError.unexpectedPage }
        }
        let page = try await serial {
            try await self.open(Site.course(item.courseID)) {
                $0.complete && $0.path.contains("/course.php/\(item.courseID)") && !$0.path.hasSuffix("/login")
            }
            guard try await self.run(Scripts.openItem, ["target": item.href]) as? Bool == true else { throw ClientError.unsupported }
            return try await self.waitForReport { _ in true }
        }
        return (page, files)
    }

    func startReport() async throws -> ReportPage {
        try await serial {
            _ = try await self.run(Scripts.startMaterial)
            return try await self.waitForReport { $0.state != "info" }
        }
    }

    /// ファイルをページの欄に入れる。まだ送らない
    func attach(_ file: PickedFile) async throws {
        try await serial {
            self.alerts = []
            try await self.pass(file)
            let type = UTType(filenameExtension: file.url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            guard try await self.run(Scripts.attachFile, ["name": file.name, "type": type]) as? Bool == true else {
                throw ClientError.unexpectedPage
            }
            // ページ側の検査が終わるのを待つ
            try await Task.sleep(for: .milliseconds(800))
            if let message = self.alerts.first { throw ClientError.rejected(message) }
            guard try await self.run(Scripts.attached, ["name": file.name, "bytes": file.bytes]) as? Bool == true else {
                throw ClientError.rejected("WebClass がこのファイルを受け付けませんでした。")
            }
        }
    }

    /// 「レポート提出」を一度だけ押し、登録されたら「終了」を押す。結果は `report` で確かめる
    func sendReport(allowsOverwrite: Bool, bytes: Int) async throws {
        try await serial {
            self.alerts = []
            self.allowsOverwrite = allowsOverwrite
            defer { self.allowsOverwrite = false; self.openedCourse = nil }
            guard try await self.run(Scripts.sendReport) as? Bool == true else {
                throw ClientError.rejected("WebClass の提出ボタンが見つかりませんでした。")
            }
            let started = Date.now
            // 途中で別のページに移ると送信が止まるので、遅い回線でも送りきれるよう大きさに応じて待つ
            let limit = 90 + Double(bytes) / 100_000
            while Date.now.timeIntervalSince(started) < limit {
                try await Task.sleep(for: .milliseconds(300))
                guard let registered = try? await self.run(Scripts.reportSent) as? Bool else {
                    // 送る前に警告を出して止まった
                    if let message = self.alerts.first, Date.now.timeIntervalSince(started) > 2 { throw ClientError.rejected(message) }
                    continue
                }
                if registered {
                    _ = try? await self.run(Scripts.finishReport)
                    try await Task.sleep(for: .seconds(2))
                }
                return
            }
            throw ClientError.timeout
        }
    }

    /// ファイルの中身をページに渡しておく
    func stage(_ file: PickedFile) async throws {
        try await serial { try await self.pass(file) }
    }

    func pass(_ file: PickedFile) async throws {
        let handle = try FileHandle(forReadingFrom: file.url)
        defer { try? handle.close() }
        var first = true
        while let chunk = try handle.read(upToCount: 3 * 1_048_576), !chunk.isEmpty {
            _ = try await run(Scripts.attachPart, ["chunk": chunk.base64EncodedString(), "first": first])
            first = false
        }
    }

    func waitForReport(_ accept: (ReportPage) -> Bool) async throws -> ReportPage {
        let started = Date.now
        while Date.now.timeIntervalSince(started) < 20 {
            if let failure { throw ClientError.network(failure) }
            try await Task.sleep(for: .milliseconds(200))
            guard let page = try? await decode(ReportPage.self, Scripts.reportPage), accept(page) else { continue }
            if page.ready || Date.now.timeIntervalSince(started) > 10 { return page }
        }
        throw ClientError.unsupported
    }
}
