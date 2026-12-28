import AppIntents
import SwiftUI

/// シラバスの検索条件
struct SyllabusSearchView: View {
    @State private var query = SyllabusQuery()
    /// 学務のタブの履歴に画面を積む
    let open: (GakumuRoute) -> Void
    @Environment(GakumuModel.self) private var gakumu
    @FocusState private var isTyping: Bool

    var body: some View {
        Form {
            Section {
                TextField("科目名", text: $query.name)
                TextField("教員名", text: $query.teacher)
                TextField("シラバスの内容に含まれる言葉", text: $query.keyword)
            }
            .focused($isTyping)
            .submitLabel(.search)
            .onSubmit { search() }
            Section {
                Picker("学科・部門", selection: $query.department) {
                    Text("すべて").tag("")
                    ForEach(gakumu.cache.departments ?? [], id: \.code) { Text($0.name).tag($0.code) }
                }
                Picker("履修期", selection: $query.term) {
                    Text("すべて").tag("")
                    Text("通年").tag("00"); Text("前期").tag("01"); Text("後期").tag("02"); Text("通年集中").tag("03")
                }
                Picker("年度", selection: $query.year) {
                    ForEach((AcademicYear.current - 5...AcademicYear.current + 1).reversed(), id: \.self) { Text(verbatim: "\($0)年度").tag($0) }
                }
            }
        }
        .task { await gakumu.refreshDepartments() }
        .tightTop()
        .startBar("検索", isEnabled: !query.isEmpty) { search() }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("シラバス")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func search() {
        guard !query.isEmpty else { return }
        isTyping = false
        // 結果から詳細へ値で進むので、結果の画面も同じ履歴に積む。別の方法で開くと、詳細を押したときに結果が作り直される
        open(.syllabusResults(query))
    }
}

struct SyllabusResultsView: View {
    @Environment(GakumuModel.self) private var gakumu
    let query: SyllabusQuery
    @State private var more: [SyllabusRow] = []
    @State private var page = 1
    @State private var isLoadingMore = false
    @State private var moreError: String?

    var body: some View {
        GakumuLoaded { _ in
            let first = try await gakumu.syllabusList(query, page: 1)
            more = []; page = 1; moreError = nil
            return first
        } content: { results in
            List {
                ForEach(results.rows + more) { row in
                    NavigationLink(value: GakumuRoute.syllabusDetail(LessonKey(code: row.code, year: row.year), row.name)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name)
                            FactLine([row.teacher, row.department])
                            Text([row.term, row.shortSchedule].filter { !$0.isEmpty }.joined(separator: " "))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                if page < results.pages {
                    Section {
                        Button { Task { await loadMore() } } label: {
                            if isLoadingMore { ProgressView().frame(maxWidth: .infinity) } else { Text("さらに読み込む").frame(maxWidth: .infinity) }
                        }
                        .disabled(isLoadingMore)
                    } footer: { if let moreError { Text(moreError) } }
                }
            }
            .tightTop()
            .stateOverlay { if results.rows.isEmpty { ContentUnavailableView("見つかりませんでした", systemImage: "magnifyingglass", description: Text("条件を変えて、もう一度お試しください。")) } }
        }
        .navigationTitle("検索結果")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func loadMore() async {
        isLoadingMore = true
        moreError = nil
        defer { isLoadingMore = false }
        do {
            more += try await gakumu.syllabusList(query, page: page + 1).rows
            page += 1
        } catch is CancellationError {} catch { moreError = error.localizedDescription }
    }
}

extension SyllabusRow {
    /// 「月曜5時限(前期), 月曜6時限(前期)」を「月5・6限」にする
    var shortSchedule: String {
        var days: [(String, [String])] = []
        for match in schedule.matches(of: /([月火水木金土日])曜([0-9]+)時限/) {
            let day = String(match.1), period = String(match.2)
            if let index = days.firstIndex(where: { $0.0 == day }) { if !days[index].1.contains(period) { days[index].1.append(period) } }
            else { days.append((day, [period])) }
        }
        return days.isEmpty ? schedule : days.map { "\($0.0)\($0.1.joined(separator: "・"))限" }.joined(separator: " ")
    }
}

/// シラバスの本文
struct SyllabusView: View {
    @Environment(GakumuModel.self) private var gakumu
    let key: LessonKey
    let title: String

    /// 最初にまとめて見せる短い項目
    private static let basics = ["教員氏名", "履修期", "曜時", "科目単位数", "学年", "学科", "授業形態"]
    /// 題名と重なるなど、見せる必要のない項目
    private static let hidden: Set = ["授業名称", "科目名", "授業コード", "授業開講年度", "更新日時"]

    var body: some View {
        GakumuLoaded { _ in try await gakumu.syllabus(key) } content: { syllabus in
            let rest = syllabus.fields.filter { !Self.basics.contains($0.title) && !Self.hidden.contains($0.title) }
            let isLong = { (field: FieldText) in field.text.count > 40 || field.text.contains("\n") || field.title.count > 14 }
            // 計画の前に読む概要と目標、後に読む評価方法などに分ける
            let intro = rest.filter { ["テーマ", "授業概要", "到達目標"].contains($0.title) }
            let others = rest.filter { !intro.contains($0) }
            List {
                Section {
                    ForEach(Self.basics.filter { !syllabus.text($0).isEmpty }, id: \.self) { name in
                        LabeledContent(name == "教員氏名" ? "教員" : name == "科目単位数" ? "単位数" : name) { Text(syllabus.text(name)) }
                    }
                }
                SummarySection(text: (intro + others.filter { $0.title.contains("評価") }).map { "\($0.title): \($0.text)" }.joined(separator: "\n"))
                ForEach(intro, id: \.self) { section($0) }
                if !syllabus.plan.isEmpty {
                    Section("授業計画") { ForEach(Array(syllabus.plan.enumerated()), id: \.offset) { _, lesson in PlanRow(lesson: lesson) } }
                }
                ForEach(others.filter(isLong), id: \.self) { section($0) }
                let short = others.filter { !isLong($0) }
                if !short.isEmpty {
                    Section("そのほか") { ForEach(short, id: \.self) { field in LabeledContent(field.title) { Text(field.text) } } }
                }
            }
            .tightTop()
            .headerProminence(.increased)
            .textSelection(.enabled)
        }
        .navigationTitle(title)
        .navigationSubtitle("シラバス")
        .navigationBarTitleDisplayMode(.inline)
        // 「このシラバスの評価方法は?」のように、表示中の内容を Siri に聞けるようにする
        .userActivity("dev.emak3.webclassmobile.syllabus") { activity in
            activity.title = "\(title)のシラバス"
            activity.isEligibleForHandoff = false
            let row = SyllabusRow(code: key.code, year: key.year, name: title, teacher: "", department: "", term: "", schedule: "")
            activity.appEntityIdentifier = EntityIdentifier(for: SyllabusEntity.self, identifier: SyllabusEntity(row).id)
        }
    }

    private func section(_ field: FieldText) -> some View {
        Section(field.title) { Text(field.text) }
    }
}

private struct PlanRow: View {
    let lesson: Syllabus.Lesson

    var body: some View {
        if lesson.prepare.isEmpty, lesson.review.isEmpty { summary } else {
            DisclosureGroup {
                extra("予習", lesson.prepare, lesson.prepareTime)
                extra("復習", lesson.review, lesson.reviewTime)
            } label: { summary }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(lesson.title).font(.subheadline).foregroundStyle(.secondary)
            // 学務システムでは「□」を箇条書きの印に使っている
            Text(lesson.content.replacing(/\s*□\s*/, with: "\n・").trimmingCharacters(in: .newlines))
        }
    }

    @ViewBuilder private func extra(_ title: String, _ text: String, _ time: String) -> some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                FactLine([title, time.isEmpty || time.hasPrefix("0") ? "" : "目安 \(time)"])
                Text(text)
            }
        }
    }
}
