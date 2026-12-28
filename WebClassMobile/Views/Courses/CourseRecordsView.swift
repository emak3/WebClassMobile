import SwiftUI

struct CourseAttendanceRoute: Hashable {
    let course: Course
    let record: CourseAttendanceRecord
}

/// WebClass で取った出席。1回を1行にまとめ、細かい条件は行を開いて見る
struct CourseAttendanceView: View {
    @Environment(AppModel.self) private var model
    let tool: CourseTool

    var body: some View {
        Loaded(empty: "記録はありません", isEmpty: { $0.records.isEmpty && $0.page.isEmpty }) {
            try await $0.attendance(course: tool.course.id)
        } content: { attendance in
            if attendance.records.isEmpty {
                PlainPageContent(tool: tool, path: "course.php/\(tool.course.id)/attendance", content: attendance.page)
            } else {
                content(attendance)
            }
        }
        .headerProminence(.increased)
    }

    @ViewBuilder private func content(_ attendance: CourseAttendance) -> some View {
        let open = attendance.records.filter(\.isOpen), upcoming = attendance.records.filter(\.isUpcoming)
        let past = attendance.records.filter { !$0.isOpen && !$0.isUpcoming }.sorted { ($0.start ?? .distantPast) > ($1.start ?? .distantPast) }
        ForEach(open) { record in
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.day)
                    ForEach(record.periods.filter { !$0.name.contains("欠席") }, id: \.self) { period in
                        Text("\(period.label) \(period.range)").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Button("出席の登録に進む") { model.open(.tool("出席", record.href, in: tool.course)) }
            } header: { Text("受付中") }
        }
        if !attendance.totals.isEmpty {
            Section {
                TotalsView(totals: attendance.totals)
            }
        }
        if !past.isEmpty { Section("記録") { ForEach(past) { row($0) } } }
        if !upcoming.isEmpty {
            Section("これから") { DisclosureGroup("\(upcoming.count)回") { ForEach(upcoming) { row($0) } } }
        }
    }

    private func row(_ record: CourseAttendanceRecord) -> some View {
        NavigationLink(value: CourseAttendanceRoute(course: tool.course, record: record)) {
            RowLayout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.day)
                    if !record.note.isEmpty { Text(record.note).font(.subheadline).foregroundStyle(.secondary) }
                }
            } detail: {
                if record.isUpcoming {
                    Text(record.periods.first?.range ?? "").monospacedDigit().foregroundStyle(.secondary)
                } else {
                    let mark = AttendanceMark(record.state)
                    MarkedText(record.state.isEmpty ? "記録なし" : record.state, symbol: mark.symbol, color: mark.color)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private extension CourseAttendanceRecord.Window {
    var label: String { name.replacingOccurrences(of: "扱い", with: "") }
    /// 「9:00〜9:15」。終わりがなければ「9:56以降」
    var range: String {
        guard let start else { return text }
        guard let end else { return "\(start.jpTime)以降" }
        return "\(start.jpTime)〜\(Calendar.current.isDate(start, inSameDayAs: end) ? end.jpTime : end.jpDateTime)"
    }
}

/// 「出席 9　遅刻 0　早退 0　欠席 1」
private struct TotalsView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let totals: [CourseAttendance.Total]

    var body: some View {
        if typeSize.isAccessibilitySize {
            ForEach(totals, id: \.self) { total in LabeledContent(total.name) { Text("\(total.count)回") } }
        } else {
            HStack(spacing: 0) {
                ForEach(totals, id: \.self) { total in
                    let mark = AttendanceMark(total.name)
                    VStack(spacing: 4) {
                        Text("\(total.count)").font(.title.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(total.count == 0 ? .secondary : .primary)
                        HStack(spacing: 4) {
                            OpticalSymbol(mark.symbol).foregroundStyle(total.count == 0 ? Color.secondary : mark.color)
                            Text(total.name).foregroundStyle(.secondary)
                        }
                        .font(.footnote)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(total.name) \(total.count)回")
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// 出欠の言葉に合う記号と色
struct AttendanceMark {
    let symbol: String
    let color: Color
    init(_ state: String) {
        (symbol, color) = if state.contains("欠") { ("xmark.circle.fill", .red) }
            else if state.contains("遅刻") { ("clock.fill", .orange) }
            else if state.contains("早退") { ("arrow.uturn.backward.circle.fill", .orange) }
            else if state.contains("出席") { ("checkmark.circle.fill", .green) }
            else if state.isEmpty { ("circle.dashed", .secondary) }
            else { ("questionmark.circle", .secondary) }
    }
}

struct CourseAttendanceDetailView: View {
    @Environment(AppModel.self) private var model
    let route: CourseAttendanceRoute

    var body: some View {
        let record = route.record
        List {
            Section {
                LabeledContent("状態") {
                    if record.isUpcoming { Text("受付前") } else {
                        let mark = AttendanceMark(record.state)
                        MarkedText(record.state.isEmpty ? "記録なし" : record.state, symbol: mark.symbol, color: mark.color)
                    }
                }
                LabeledContent("登録した回数", value: "\(record.count)回")
            }
            Section("受付時間") {
                ForEach(record.periods, id: \.self) { period in
                    if period.name.isEmpty { Text(period.text) } else { LabeledContent(period.label, value: period.range) }
                }
            }
            Section("条件") {
                limit("回数制限", record.limit)
                limit("パスワード", record.password)
                limit("IPアドレス制限", record.address)
            }
            if !record.history.isEmpty || !record.href.isEmpty {
                Section {
                    if !record.history.isEmpty { Button("登録の履歴を見る") { model.open(.tool("出席の履歴", record.history, in: route.course)) } }
                    if !record.href.isEmpty { Button("出席のページを開く") { model.open(.tool("出席", record.href, in: route.course)) } }
                }
            }
        }
        .tightTop()
        .headerProminence(.increased)
        .navigationTitle(record.day)
        .navigationSubtitle(record.note)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func limit(_ title: String, _ value: String) -> some View {
        LabeledContent(title, value: value.isEmpty || value == "-" ? "なし" : value)
    }
}

/// コースのタイムライン。月ごとにまとめ、投稿は題名と日時、冒頭だけを見せる
struct CourseTimelineView: View {
    @Environment(AppModel.self) private var model
    let course: Course
    @State private var page: TimelinePage?
    @State private var error: String?
    /// 「さらに過去の記録」を何回読んだか
    @State private var depth = 1
    @State private var isLoadingMore = false
    @State private var moreError: String?

    private var web: WebTarget { .tool("タイムライン", "course.php/\(course.id)/#timeline", in: course) }

    private var authors: Set<String> { Set((page?.posts ?? []).map(\.author).filter { !$0.isEmpty }) }
    private var months: [(title: String, posts: [TimelinePost])] {
        (page?.posts ?? []).reduce(into: []) { result, post in
            if let last = result.last, last.title == post.month { result[result.count - 1].posts.append(post) } else { result.append((post.month, [post])) }
        }
    }

    var body: some View {
        List {
            ForEach(Array(months.enumerated()), id: \.offset) { index, month in
                Section {
                    ForEach(Array(month.posts.enumerated()), id: \.offset) { _, post in
                        PostRow(post: post, course: course, showsAuthor: authors.count > 1)
                    }
                } header: { if !month.title.isEmpty { Text(month.title) } } footer: {
                    if index == months.count - 1, authors.count == 1, let author = authors.first { Text("投稿者は \(author) です。") }
                }
            }
            if let page, page.hasMore, !page.posts.isEmpty {
                Section {
                    Button { Task { await loadMore() } } label: {
                        if isLoadingMore { ProgressView().frame(maxWidth: .infinity) } else { Text("さらに過去を読み込む").frame(maxWidth: .infinity) }
                    }
                    .disabled(isLoadingMore)
                } footer: { if let moreError { Text(moreError) } }
            }
        }
        .tightTop()
        .headerProminence(.increased)
        .stateOverlay {
            if let page {
                if page.posts.isEmpty { ContentUnavailableView("投稿はまだありません", systemImage: "text.bubble") }
            } else if let error {
                ContentUnavailableView {
                    Label("表示できません", systemImage: "exclamationmark.triangle")
                } description: { Text(error) } actions: {
                    if !model.isDemo { Button("もう一度試す") { Task { await load() } } }
                }
            } else { ProgressView("読み込んでいます") }
        }
        .toolbar {
            if page?.canWrite == true {
                ToolbarItem(placement: .topBarTrailing) { Button("書き込む", systemImage: "square.and.pencil") { model.open(web) } }
            }
        }
        .opensWebClassLinks()
        .refreshable { await load() }
        .task { if page == nil { await load() } }
    }

    private func load() async {
        guard !model.isDemo else { error = "サンプル表示中は読み込めません。"; return }
        error = nil
        moreError = nil
        do { page = try await model.client.timeline(course, depth: depth) }
        catch is CancellationError {} catch { if page == nil { self.error = error.localizedDescription } else { moreError = error.localizedDescription } }
    }

    private func loadMore() async {
        isLoadingMore = true
        moreError = nil
        defer { isLoadingMore = false }
        do {
            page = try await model.client.timeline(course, depth: depth + 1)
            depth += 1
        } catch is CancellationError {} catch { moreError = error.localizedDescription }
    }
}

/// 1投稿を1行にし、続きがあるときだけ全文を開けるようにする
private struct PostRow: View {
    let post: TimelinePost
    let course: Course
    let showsAuthor: Bool

    var body: some View {
        if post.hasMore { NavigationLink(value: TimelinePostRoute(course: course, post: post)) { content } } else { content }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(post.title.isEmpty ? (post.images.isEmpty ? "投稿" : "画像") : post.title).lineLimit(post.hasMore ? 3 : nil)
            if !post.preview.isEmpty { Text(post.preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            RowLayout {
                Text(post.dayText).monospacedDigit()
            } detail: {
                if showsAuthor, !post.author.isEmpty { Text(post.author) }
            }
            .font(.subheadline).foregroundStyle(.secondary)
            if !post.images.isEmpty { Label("画像\(post.images.count)枚", systemImage: "photo").font(.subheadline).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

struct TimelinePostRoute: Hashable {
    let course: Course
    let post: TimelinePost
}

/// 投稿の全文。「【出欠席】」のような見出しごとに区切る
struct TimelinePostView: View {
    @Environment(AppModel.self) private var model
    let route: TimelinePostRoute
    @State private var file: Attachment?

    private var web: WebTarget { .tool("タイムライン", "course.php/\(route.course.id)/#timeline", in: route.course) }

    var body: some View {
        let post = route.post, parts = post.parts
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    if !post.title.isEmpty { Text(post.title).font(.title3.bold()).accessibilityAddTraits(.isHeader) }
                    Text([post.author, post.dateText].filter { !$0.isEmpty }.joined(separator: "\n"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let first = parts.first, first.title.isEmpty { text(first) }
            }
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                if !part.title.isEmpty { Section(part.title) { if !part.body.isEmpty { text(part) } } }
            }
            if !post.images.isEmpty || post.hasMedia {
                Section("添付") {
                    ForEach(post.images) { image in
                        Button { file = image } label: { Label { Text(image.name).foregroundStyle(Color.primary) } icon: { OpticalSymbol("photo") } }
                    }
                    if post.hasMedia { Button("動画や音声を WebClass で見る") { model.open(web) } }
                }
            }
            SummarySection(text: post.body.map(\.text).joined())
        }
        .tightTop()
        .headerProminence(.increased)
        .navigationTitle("投稿")
        .navigationSubtitle(route.course.shortName)
        .navigationBarTitleDisplayMode(.inline)
        .opensWebClassLinks()
        .sheet(item: $file) { FileSheet(file: $0, web: web) }
    }

    private func text(_ part: TimelinePost.Part) -> some View { Text(part.body.linked).textSelection(.enabled) }
}
