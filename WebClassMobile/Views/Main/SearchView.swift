import SwiftUI

struct SearchView: View {
    fileprivate enum Scope: String, CaseIterable, Identifiable {
        case all = "すべて", tasks = "課題", materials = "資料", news = "連絡"
        var id: Self { self }
        func includes(_ kind: SearchEntry.Kind) -> Bool {
            switch self {
            case .all: true
            case .tasks: kind == .task
            case .materials: kind == .material
            case .news: [.notice, .message, .post].contains(kind)
            }
        }
    }
    fileprivate enum TaskState: String, CaseIterable, Identifiable {
        case open = "未提出", done = "提出済み", past = "期限切れ"
        var id: Self { self }
        func includes(_ item: CourseItem) -> Bool {
            switch self {
            case .open: !item.isDone && !item.isOverdue()
            case .done: item.isDone
            case .past: !item.isDone && item.isOverdue()
            }
        }
    }
    private struct Group: Identifiable {
        let kind: SearchEntry.Kind
        let entries: [SearchEntry]
        let score: Int
        var id: Int { kind.rawValue }
    }

    @Environment(AppModel.self) private var model
    @Binding var query: String
    @State private var library = SearchLibrary.shared
    @State private var entries: [SearchEntry] = []
    @State private var scope = Scope.all
    @State private var course: Course?
    @State private var state: TaskState?
    @State private var expanded: Set<Int> = []
    @State private var history = SearchHistory.words
    @State private var path = NavigationPath()

    private var words: [String] { query.searchKey.split(whereSeparator: \.isWhitespace).map(String.init) }
    private var isFiltering: Bool { course != nil || state != nil }
    /// 語がなくても、範囲や絞り込みを選べばその一覧を出す
    private var showsResults: Bool { !words.isEmpty || scope != .all || isFiltering }

    private func groups(_ words: [String]) -> [Group] {
        var found: [SearchEntry.Kind: [(entry: SearchEntry, score: Int)]] = [:]
        for entry in entries where scope.includes(entry.kind) {
            if let course, entry.courseID != course.id { continue }
            if let state { guard case .item(let item) = entry.target, item.isTask, state.includes(item) else { continue } }
            guard let score = entry.score(words) else { continue }
            found[entry.kind, default: []].append((entry, score))
        }
        return found.map { kind, hits in
            let sorted = hits.sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                // これから締切のものを近い順に、過ぎたものと投稿は新しい順に並べる
                let (a, b) = ($0.entry.date ?? .distantPast, $1.entry.date ?? .distantPast)
                if kind == .task { return a >= .now && b >= .now ? a < b : a > b }
                return kind == .post && a > b
            }
            return Group(kind: kind, entries: sorted.map(\.entry), score: sorted.first?.score ?? 0)
        }
        .sorted { ($1.score, $0.id) < ($0.score, $1.id) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if showsResults { results } else { start }
            }
            .safeAreaBar(edge: .top) {
                Picker("探す範囲", selection: $scope) { ForEach(Scope.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                    .listMargin().padding(.bottom, 8)
            }
            .headerProminence(.increased)
            .navigationTitle("検索")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { filter } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "課題、資料、連絡、先生")
            .onSubmit(of: .search) { remember() }
            .courseDestination()
        }
        // 語が前のままでも、別の範囲を選んだら絞った表示から始める
        .onChange(of: query) { expanded = [] }
        .onChange(of: scope) { _, new in
            expanded = []
            if new != .all, new != .tasks { state = nil }
        }
        .onChange(of: path.count) { old, new in if new > old { remember() } }
        .onChange(of: model.snapshot?.lastFullSync, initial: true) { rebuild() }
        .onChange(of: model.tasks) { rebuild() }
        .onChange(of: model.home) { rebuild() }
        .onChange(of: library.version) { rebuild() }
        .onChange(of: model.auth) { _, auth in if auth == .signedIn { Task { await library.refresh(model) } } }
        .task { await library.refresh(model) }
    }

    private func rebuild() { entries = SearchEntry.all(model, library) }

    private func remember() {
        SearchHistory.add(query)
        history = SearchHistory.words
    }

    // MARK: 検索前

    @ViewBuilder private var start: some View {
        if !history.isEmpty {
            Section {
                ForEach(history, id: \.self) { word in
                    Button { query = word } label: { Label(word, systemImage: "clock").foregroundStyle(.primary) }
                }
            } header: {
                ListHeader("最近の検索") {
                    Button("消去") { SearchHistory.clear(); history = [] }.accessibilityLabel("最近の検索を消去")
                }
            }
        }
        if let courses = model.home?.allCourses, !courses.isEmpty {
            Section("コース") { ForEach(courses) { CourseRow(course: $0) } }
        }
    }

    // MARK: 結果

    @ViewBuilder private var results: some View {
        let words = words, groups = groups(words)
        ForEach(groups) { group in
            let limit = groups.count > 1 && !expanded.contains(group.id) ? 5 : .max
            Section {
                ForEach(group.entries.prefix(limit)) { EntryRow(entry: $0, words: words) }
            } header: {
                ListHeader(group.kind.title) {
                    if group.entries.count > limit {
                        Button("\(group.entries.count)件をすべて表示") { _ = withAnimation { expanded.insert(group.id) } }
                    } else { Text("\(group.entries.count)件").monospacedDigit() }
                }
            }
        }
        if groups.isEmpty {
            Section {
                if words.isEmpty {
                    ContentUnavailableView("当てはまるものはありません", systemImage: "line.3.horizontal.decrease")
                } else {
                    ContentUnavailableView.search(text: query)
                }
                if isFiltering { Button("絞り込みを解除") { (course, state) = (nil, nil) } }
            }
        }
        if !words.isEmpty, scope == .all, !isFiltering {
            Section {
                Button("シラバスで「\(query)」を探す", systemImage: "book") {
                    remember()
                    AppRouter.shared.showGakumu(.syllabusResults(SyllabusQuery(name: query.trimmingCharacters(in: .whitespaces))))
                }
            }
        }
        if let progress = library.progress, scope == .all || scope == .news {
            Section { ProgressView("メッセージとタイムラインを読み込んでいます", value: progress) }
        }
    }

    private var filter: some View {
        Menu {
            Picker("コース", selection: $course) {
                Text("すべてのコース").tag(Course?.none)
                ForEach(model.home?.allCourses ?? []) { Text($0.shortName).tag(Course?.some($0)) }
            }
            .pickerStyle(.menu)
            if scope == .all || scope == .tasks {
                Picker("課題の状態", selection: $state) {
                    Text("すべての状態").tag(TaskState?.none)
                    ForEach(TaskState.allCases) { Text($0.rawValue).tag(TaskState?.some($0)) }
                }
                .pickerStyle(.menu)
            }
            if isFiltering { Button("絞り込みを解除", systemImage: "xmark") { (course, state) = (nil, nil) } }
        } label: {
            Label("絞り込み", systemImage: isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
        .accessibilityValue([course?.shortName, state?.rawValue].compactMap { $0 }.joined(separator: "、"))
    }
}

/// 結果の1行。語に当たった部分を目立たせる
private struct EntryRow: View {
    let entry: SearchEntry
    let words: [String]

    var body: some View {
        switch entry.target {
        case .course(let course):
            NavigationLink(value: course) {
                row(course.shortName, [course.schedule, hits(entry.body) && !hits(course.schedule) ? entry.body.replacing(course.schedule, with: "") : ""])
            }
        case .item(let item):
            TaskRow(item: item, words: words)
        case .notice(let notice):
            NavigationLink(value: notice) { row(notice.title, [notice.source.shortCourseName, notice.date]) }
        case .message(let route):
            NavigationLink(value: route) {
                row(route.message.shortSubject, [route.message.person, route.message.course.shortCourseName, String(route.message.dateText.prefix { $0 != " " })])
            }
        case .post(let route):
            NavigationLink(value: route) {
                row(route.post.title.isEmpty ? "投稿" : route.post.title, [route.course.shortName, route.post.posted?.jpDay ?? route.post.day],
                    text: words.isEmpty || hits(route.post.title) ? "" : route.post.body.map(\.text).joined().excerpt(around: words))
            }
        }
    }

    private func hits(_ text: String) -> Bool {
        let key = text.searchKey
        return words.contains { key.contains($0) }
    }

    private func row(_ title: String, _ facts: [String], text: String = "") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.highlighted(words)).lineLimit(3)
            if !text.isEmpty { Text(text.highlighted(words)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            FactLine(facts.map { $0.trimmingCharacters(in: .whitespaces) }, words: words)
        }
        .foregroundStyle(.primary)
        .accessibilityElement(children: .combine)
    }
}
