import Foundation

extension AppModel {
    var syncTargets: [Course] { snapshot?.coursesToSync ?? [] }

    /// 提出したかどうかを結果のページで確かめる課題。受付中のものを先にする
    var checkTargets: [CourseItem] {
        guard let snapshot else { return [] }
        return tasks.filter { snapshot.needsCheck($0) }.sorted { ($0.isOverdue() ? 1 : 0, $0.courseID) < ($1.isOverdue() ? 1 : 0, $1.courseID) }
    }

    /// 全コースを一つずつ読み、課題をまとめる
    func startSync(coursesToo: Bool = true) {
        guard !isDemo, syncProgress == nil else { return }
        guard !coursesToo || !syncTargets.isEmpty else { return }
        let current = generation
        syncProgress = 0
        if coursesToo { failedCourses = 0 }
        syncMessage = "全コースの課題を確認しています"
        Task {
            if coursesToo { await findYearCourses(generation: current) }
            guard current == generation else { return }
            // 読めなかったコースは、最後にもう一度だけ試す
            var courses = coursesToo ? syncTargets : [], failed: [Course] = []
            let total = courses.count
            var index = 0
            while index < courses.count {
                let course = courses[index]
                do {
                    let page = try await client.course(course)
                    guard current == generation else { return }
                    snapshot?.store(page, for: course.id)
                } catch ClientError.needsLogin {
                    guard current == generation else { return }
                    syncProgress = nil
                    return handle(ClientError.needsLogin)
                } catch {
                    guard current == generation else { return }
                    if index < total { courses.append(course) } else { failed.append(course) }
                }
                index += 1
                syncProgress = Double(index) / Double(courses.count)
                // サーバーに負荷をかけないよう間隔を空ける
                try? await Task.sleep(for: .milliseconds(500))
                guard current == generation else { return }
            }
            if coursesToo {
                failedCourses = failed.count
                if failed.count < total { snapshot?.lastFullSync = .now }
                save()
            }
            await checkReports(checkTargets, generation: current)
            guard current == generation else { return }
            syncProgress = nil
            save()
            if syncsAgain {
                syncsAgain = false
                startSync()
            }
        }
    }

    /// ほかの学期のコースも調べられるよう、今年度のコースを読む。読めなければ前に読んだものを使う
    func findYearCourses(generation current: Int) async {
        let found = try? await client.yearCourses()
        guard current == generation, var next = snapshot, found != nil || next.yearCourses == nil else { return }
        var seen = Set<String>()
        // 前の年度の時間割を表示している間は、そのコースを今年度のものとして数えない
        next.yearCourses = ((found ?? []) + (changedTerm ? [] : next.home.allCourses)).filter { seen.insert($0.id).inserted }
        snapshot = next
    }

    /// 回答ページを一つずつ間隔を空けて読む。読めなかったものは「要確認」のまま残す
    func checkReports(_ items: [CourseItem], generation current: Int) async {
        guard !items.isEmpty else { return }
        syncMessage = "提出の状態を確認しています"
        syncProgress = 0
        var failures = 0
        for (index, item) in items.enumerated() {
            if await checkReport(item, generation: current) { failures = 0 }
            // 公開が終わって結果を読めないものは「要確認」のままにし、次からは読みに行かない
            else if item.isOverdue(), !item.canOpen, auth == .signedIn { _ = record(ReportCheck(state: .unclear, fileName: nil), for: item) }
            else { failures += 1 }
            guard current == generation, failures < 3 else { return }
            syncProgress = Double(index + 1) / Double(items.count)
            try? await Task.sleep(for: .seconds(1))
            guard current == generation else { return }
        }
    }

    @discardableResult
    func checkReport(_ item: CourseItem, generation current: Int) async -> Bool {
        guard let id = item.contentsID,
              var check = try? await item.hasResults ? client.quizCheck(courseID: item.courseID, contentsID: id, strict: false)
                : client.report(courseID: item.courseID, contentsID: id), current == generation else { return false }
        // 問題が複数あるレポートや文章で答えるレポートは、ファイルだけではわからない
        if item.isReport, check.state == .unclear,
           let detail = try? await client.quizCheck(courseID: item.courseID, contentsID: id, strict: true) {
            guard current == generation else { return false }
            check = detail
        }
        return record(check, for: item)
    }

    func record(_ result: ReportCheck, for item: CourseItem) -> Bool {
        guard let id = item.contentsID else { return false }
        var check = result
        check.files = nil
        check.execCount = item.execCount
        check.score = item.score
        check.checkedAt = .now
        // 読み出しと書き込みが重ならないよう、写しを直してから戻す
        guard var next = snapshot else { return false }
        var reports = next.reports ?? [:]
        reports[id] = check
        next.reports = reports
        next.applyReports()
        snapshot = next
        save()
        return true
    }
}
