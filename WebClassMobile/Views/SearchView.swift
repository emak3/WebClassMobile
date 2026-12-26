import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Binding var query: String

    private var courses: [Course] {
        let all = model.home?.allCourses ?? []
        return query.isEmpty ? all : all.filter { $0.name.localizedStandardContains(query) }
    }
    private var items: [CourseItem] {
        guard !query.isEmpty else { return [] }
        return (model.snapshot?.pages.values.flatMap(\.items) ?? [])
            .filter { $0.title.localizedStandardContains(query) || $0.folder.localizedStandardContains(query) }
            .sorted { ($0.courseName, $0.title) < ($1.courseName, $1.title) }
    }
    private var notices: [Notice] {
        query.isEmpty ? [] : (model.home?.notices ?? []).filter { $0.title.localizedStandardContains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !courses.isEmpty { Section("コース") { ForEach(courses) { CourseRow(course: $0) } } }
                if !items.isEmpty { Section("教材と課題") { ForEach(items) { TaskRow(item: $0) } } }
                if !notices.isEmpty { Section("お知らせ") { ForEach(notices) { NoticeRow(notice: $0) } } }
            }
            .headerProminence(.increased)
            .stateOverlay {
                if courses.isEmpty, items.isEmpty, notices.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .navigationTitle("検索")
            .toolbarTitleDisplayMode(.inlineLarge)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "コース、教材、お知らせ")
            .courseDestination()
        }
    }
}
