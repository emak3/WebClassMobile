import Foundation

/// 見た目の確認用の架空データ
enum SampleData {
    static var snapshot: Snapshot {
        func c(_ id: String, _ name: String, _ detail: String) -> Course { Course(id: id, name: name, detail: detail) }
        let math = c("s1", "応用数学", "2026-後期-月1・2"), circuit = c("s2", "電気回路", "2026-後期-月3・4")
        let english = c("s3", "英語コミュニケーション", "2026-通年-火1・2"), lab = c("s4", "工学実験", "2026-通年-水5・6")
        let physics = c("s5", "物理学", "2026-後期-木1・2"), code = c("s6", "プログラミング", "2026-後期-金3・4")
        let sport = c("s7", "体育", "2026-通年-金7・8"), exam = c("s8", "検定試験のご案内", "")
        let room = c("s9", "ホームルーム", "2026-通年")
        let slots = [(0, "1・2限", math), (0, "3・4限", circuit), (1, "1・2限", english), (1, "5・6限", code),
                     (2, "5・6限", lab), (2, "7・8限", lab), (3, "1・2限", physics), (3, "3・4限", math),
                     (4, "1・2限", circuit), (4, "3・4限", code), (4, "7・8限", sport), (5, "1・2限", exam)]
            .map { Slot(day: $0.0, period: $0.1, course: $0.2) }

        func item(_ course: Course, _ folder: String, _ title: String, _ category: String, _ hours: Double?,
                  _ status: SubmissionStatus = .pending, new: Bool = false, again: Bool = false) -> CourseItem {
            CourseItem(courseID: course.id, courseName: course.name, folder: folder, title: title, category: category,
                       href: title, isNew: new, start: hours.map { .now.addingTimeInterval(($0 - 240) * 3600) },
                       end: hours.map { .now.addingTimeInterval($0 * 3600) }, needsResubmission: again, status: status)
        }
        let pages: [String: [CourseItem]] = [
            "s1": [item(math, "第10回 ラプラス変換", "講義資料", "資料", nil, .unknown),
                   item(math, "第10回 ラプラス変換", "演習問題 10", "レポート", 7, new: true),
                   item(math, "第9回 フーリエ級数", "確認テスト 9", "テスト", -50, .submitted)],
            "s2": [item(circuit, "三相交流", "三相回路レポート", "レポート", 52, again: true),
                   item(circuit, "三相交流", "小テスト", "テスト", -30)],
            "s4": [item(lab, "実験 4", "オペアンプの特性 報告書", "レポート", 122)],
            "s6": [item(code, "後半課題", "ソートの実装", "レポート", 200, new: true),
                   item(code, "後半課題", "授業アンケート", "アンケート", 300, .submitted)],
        ]
        let home = HomePage(
            slots: slots, others: [room],
            notices: [Notice(id: "1", title: "冬季休業期間中の図書館の開館時間について", source: "システム管理者", date: "12/18", important: false),
                      Notice(id: "2", title: "次回の実験は保護めがねを持参してください", source: "工学実験", date: "12/15", important: true),
                      Notice(id: "3", title: "後期 授業アンケートのお願い", source: "システム管理者", date: "12/10", important: false)],
            years: [TermOption(value: "2026", label: "2026", selected: true)],
            semesters: [TermOption(value: "2", label: "後期", selected: true)])
        return Snapshot(home: home, pages: pages.mapValues { CoursePage(items: $0, updatedAt: .now) }, lastFullSync: .now)
    }

    // MARK: 学務システム

    static var gakumu: GakumuCache {
        func a(_ code: String, _ term: String, _ name: String, _ teacher: String, _ slots: [(String, String, Int, Int)]) -> AttendanceCourse {
            AttendanceCourse(key: "\(code) \(AcademicYear.current)", code: code, term: term, name: name, teacher: teacher,
                             slots: slots.map { AttendanceSlot(term: $0.0, slot: $0.1, held: $0.2, attended: $0.3) })
        }
        func g(_ group: String, _ name: String, _ credits: String, _ score: String, _ mark: String, _ taken: String) -> Grade {
            Grade(group: group, code: name, name: name, year: "4年次", credits: credits, score: score, mark: mark, teacher: "見本 太郎", taken: taken, term: "通年")
        }
        return GakumuCache(
            notice: GakumuNotice(runs: [.init(text: "【授業回の出欠席に関するお知らせ】\n\n集中講義の出欠は、", strong: false, url: ""),
                                        .init(text: "最終日にまとめて", strong: true, url: ""), .init(text: "登録します。", strong: false, url: "")]),
            attendance: AttendanceList(period: "\(AcademicYear.current)年度 後期", courses: [
                a("D1", "後期", "応用数学", "見本 太郎", [("後期", "月1", 10, 10), ("後期", "月2", 10, 10)]),
                a("D2", "後期", "電気回路", "見本 花子", [("後期", "月3", 10, 8), ("後期", "月4", 10, 8)]),
                a("D3", "通年", "英語コミュニケーション", "見本 次郎", [("前期", "火1", 15, 15), ("前期", "火2", 15, 14), ("後期", "火1", 9, 9), ("後期", "火2", 9, 9)]),
                a("D4", "前期", "情報倫理", "見本 三郎", [("前期", "水5", 15, 15)])]),
            grades: GradeReport(taken: "12", earned: "11", gpa: "2.40",
                                terms: [.init(year: "2025", term: "後期", gpa: "2.31"), .init(year: "2026", term: "前期", gpa: "2.52")], remark: "",
                                grades: [g("一般科目 3年", "英語(3年)", "4", "82", "優", "2025"), g("一般科目 3年", "物理", "2", "74", "良", "2025"),
                                         g("専門科目 4年", "電気回路", "2", "65", "可", "2026"), g("専門科目 4年", "プログラミング", "2", "48", "不可", "2026"),
                                         g("専門科目 4年", "工学実験", "4", "", "－", "2026")]),
            attendanceAt: .now, gradesAt: .now,
            departments: [Department(code: "E", name: "電気工学科"), Department(code: "M", name: "機械工学科")])
    }

    static func attendanceRecords(_ course: AttendanceCourse) -> [AttendanceRecord] {
        let marks = ["○(出席)", "○(出席)", "×(欠席)", "○(出席)", "－(休講)", "○(出席:遅刻)", "×(欠席:病気)", "未登録", "未登録"]
        let dates = ["10/05", "10/12", "10/19", "11/02", "11/09", "11/16", "11/30", "01/18", "01/25"]
        let slots = Set(course.slots.map(\.slot)).sorted()
        return zip(dates, marks).flatMap { date, mark in slots.map { AttendanceRecord(date: date, slot: $0, mark: mark) } }
    }

    static func week(of date: Date) -> WeekPlan {
        func l(_ day: Int, _ period: Int, _ name: String, _ room: String, _ flags: [String] = []) -> WeekLesson {
            WeekLesson(day: day, period: period, name: name, teacher: "見本 太郎", room: room, term: "後期", code: name, year: "\(AcademicYear.current)", path: "", flags: flags)
        }
        return WeekPlan(range: "", days: ["月", "火", "水", "木", "金", "土"], lessons: [
            l(0, 1, "応用数学", "401"), l(0, 2, "応用数学", "401"), l(0, 3, "電気回路", "402", ["休講"]), l(0, 4, "電気回路", "402", ["休講"]),
            l(1, 1, "英語コミュニケーション", "301"), l(1, 2, "英語コミュニケーション", "301"), l(2, 5, "工学実験", "実験室", ["授業変更"]), l(2, 6, "工学実験", "実験室", ["授業変更"]),
            l(4, 7, "電気回路", "402", ["補講"])],
            extras: [.init(name: "ホームルーム", teacher: "見本 花子", term: "通年集中", span: "", note: "集中", path: "", code: "", year: "")])
    }

    static let lesson = [FieldText(title: "履修状態", text: "履修中"), FieldText(title: "履修期", text: "後期"),
                         FieldText(title: "代表教員氏名", text: "見本 太郎"), FieldText(title: "科目単位数", text: "2.0単位")]

    static var syllabusResults: SyllabusResults {
        SyllabusResults(page: 1, pages: 1, rows: [
            SyllabusRow(code: "D1", year: "\(AcademicYear.current)", name: "応用数学", teacher: "見本 太郎", department: "電気工学科", term: "後期", schedule: "月曜1時限(後期), 月曜2時限(後期)"),
            SyllabusRow(code: "D2", year: "\(AcademicYear.current)", name: "電気回路", teacher: "見本 花子", department: "電気工学科", term: "後期", schedule: "月曜3時限(後期), 月曜4時限(後期)")])
    }

    static let syllabus = Syllabus(
        fields: [FieldText(title: "教員氏名", text: "見本 太郎"), FieldText(title: "履修期", text: "後期"), FieldText(title: "科目単位数", text: "2"),
                 FieldText(title: "授業概要", text: "微分方程式を解くための道具として、ラプラス変換とフーリエ級数を学びます。"),
                 FieldText(title: "評価方法", text: "定期試験 70%\n課題と小テスト 30%"), FieldText(title: "授業言語", text: "日本語")],
        plan: [.init(title: "第1回", content: "ガイダンスと微分積分の復習", prepare: "教科書 p.10〜16", prepareTime: "1 時間", review: "演習問題", reviewTime: "2 時間"),
               .init(title: "第2回", content: "ラプラス変換の定義", prepare: "", prepareTime: "", review: "", reviewTime: "")])
}
