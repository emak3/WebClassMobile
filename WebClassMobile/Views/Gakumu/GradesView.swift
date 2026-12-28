import SwiftUI

/// 成績と GPA
struct GradesView: View {
    @Environment(GakumuModel.self) private var gakumu
    @AppStorage("gradeOrder") private var order = Order.year
    @State private var error: Error?

    enum Order: String, CaseIterable { case year = "履修年度", group = "科目区分" }

    private var report: GradeReport? { gakumu.cache.grades }

    private var sections: [(name: String, grades: [Grade])] {
        let grades = report?.grades ?? []
        let name: (Grade) -> String = { order == .group ? ($0.group.isEmpty ? "そのほか" : $0.group) : "\($0.taken)年度" }
        let names = grades.map(name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        // 区分のないホームルームなどは最後に置く
        return (order == .year ? names.sorted(by: >) : names.filter { $0 != "そのほか" } + names.filter { $0 == "そのほか" }).map { key in (key, grades.filter { name($0) == key }) }
    }

    var body: some View {
        List {
            GakumuStatusSection(updated: report == nil ? nil : gakumu.cache.gradesAt, error: report == nil ? nil : failure)
            if let report {
                Section {
                    LabeledContent("通算 GPA", value: report.gpa)
                    LabeledContent("取得した科目", value: "\(report.earned)/\(report.taken)科目")
                    if !report.terms.isEmpty {
                        DisclosureGroup("学期ごとの GPA") {
                            ForEach(report.terms.reversed(), id: \.self) { LabeledContent("\($0.year)年度 \($0.term)", value: $0.gpa) }
                        }
                    }
                    if !report.remark.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("所見")
                            Text(report.remark).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                } footer: { Text("成績は学年末に確定します。") }
                ForEach(sections, id: \.name) { section in
                    Section(section.name) {
                        ForEach(Array(section.grades.enumerated()), id: \.offset) { _, grade in GradeRow(grade: grade, showsYear: order == .group) }
                    }
                }
            }
        }
        .tightTop()
        .headerProminence(.increased)
        .stateOverlay {
            if report == nil {
                if let error { GakumuFailure(error: error) { Task { await load() } } } else { ProgressView("成績を読み込んでいます") }
            }
        }
        .navigationTitle("成績")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("並べ方", systemImage: "line.3.horizontal.decrease") {
                    Picker("並べ方", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue) } }
                }
                .disabled(report == nil)
            }
        }
        .refreshable { await load() }
        .task(id: gakumu.session) { await load() }
    }

    private var failure: String? {
        guard let error else { return nil }
        if case GakumuError.needsLogin = error { return nil }
        return error.localizedDescription
    }

    private func load() async {
        error = nil
        do { try await gakumu.refreshGrades() } catch is CancellationError {} catch { self.error = error }
    }
}

private struct GradeRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let grade: Grade
    let showsYear: Bool

    var body: some View {
        RowLayout {
            VStack(alignment: .leading, spacing: 2) {
                Text(grade.name)
                FactLine(details)
            }
        } detail: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if !grade.score.isEmpty { Text(grade.score).monospacedDigit().foregroundStyle(.secondary).accessibilityLabel("評点 \(grade.score)") }
                if grade.isFailed {
                    MarkedText("不可", symbol: "exclamationmark.triangle.fill", color: .red).fontWeight(.semibold)
                } else if !grade.mark.isEmpty {
                    Text(grade.mark).fontWeight(.semibold).accessibilityLabel("評価 \(grade.mark)")
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var details: [String] {
        let credits = grade.credits.isEmpty || grade.credits == "0" ? "" : "\(grade.credits)単位"
        return [showsYear ? "\(grade.taken)年度 \(grade.term)" : grade.term, credits, grade.teacher]
    }
}
