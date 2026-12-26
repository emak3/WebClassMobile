import SwiftUI

struct CourseView: View {
    @Environment(AppModel.self) private var model
    let course: Course
    @State private var isLoading = false

    private var page: CoursePage? { model.snapshot?.pages[course.id] }

    var body: some View {
        List {
            StatusSection()
            Section {
                NavigationLink(value: CourseTools(course: course)) { Label("成績、出席、連絡", optical: "folder") }
            }
            ForEach(page?.folders ?? [], id: \.name) { folder in
                Section(folder.name.isEmpty ? "教材" : folder.name) {
                    ForEach(folder.items) { MaterialRow(item: $0) }
                }
            }
        }
        .tightTop()
        .stateOverlay {
            if page == nil, isLoading {
                ProgressView("教材を読み込んでいます")
            } else if page?.items.isEmpty ?? true {
                ContentUnavailableView {
                    Label(page == nil ? "教材を表示できません" : "教材はありません", systemImage: "tray")
                } actions: {
                    Button("WebClass のページを表示") { model.open(.course(course)) }
                }
            }
        }
        .navigationTitle(course.shortName)
        .toolbarTitleDisplayMode(.inlineLarge)
        .navigationSubtitle(course.schedule)
        .headerProminence(.increased)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("コースのページ", systemImage: "doc.text") { model.open(.course(course)) }
            }
        }
        .refreshable { await load() }
        .task {
            if (page?.updatedAt ?? .distantPast).timeIntervalSinceNow < -5 * 60 { await load() }
        }
    }

    private func load() async {
        isLoading = true
        await model.refreshCourse(course)
        isLoading = false
    }
}

private struct MaterialRow: View {
    let item: CourseItem

    var body: some View {
        ItemLink(item: item) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                    FactLine(details)
                    if item.needsResubmission {
                        status("再提出が必要", "exclamationmark.triangle.fill", .red)
                    } else if item.isDone {
                        status(item.isReport ? item.reportFile ?? "提出済み" : "回答済み", "checkmark.circle.fill", .green)
                    } else if item.status == .empty {
                        status("開いただけで未提出", "circle.dashed", .secondary)
                    } else if item.needsCheck {
                        status("提出できたか要確認", "questionmark.circle", .secondary)
                    } else if item.canOpen, let end = item.end, end.isUrgent, item.isTask {
                        status(end.deadlineLabel, "clock.badge.exclamationmark.fill", .red)
                    }
                }
                .twoLineHeight()
                .frame(maxWidth: .infinity, alignment: .leading)
            } icon: {
                OpticalSymbol(item.symbol).foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .foregroundStyle(item.canOpen ? .primary : .secondary)
    }

    private var details: [String] {
        // 資料であることはアイコンでわかるので、課題の種類だけを書く
        var parts = item.isMaterial ? [] : [item.category]
        if item.isNew { parts.append("新着") }
        if !item.canOpen { parts.append("公開期間外") }
        if let end = item.end { parts.append("\(end.jpDateTime)まで") }
        return parts
    }

    private func status(_ text: String, _ symbol: String, _ color: Color) -> some View {
        MarkedText(text, symbol: symbol, color: color).font(.subheadline)
    }
}
