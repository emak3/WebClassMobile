import SwiftUI

/// 上の切り替えと、左右のスワイプの両方で隣の区分へ移れる一覧
struct SwipePages<Page: Hashable & Identifiable & CaseIterable & RawRepresentable, Content: View>: View
where Page.RawValue == String, Page.AllCases: RandomAccessCollection {
    let title: String
    @Binding var selection: Page
    @ViewBuilder let content: (Page) -> Content

    /// ほかの画面の一覧と同じ左右の余白。システムは幅の広い iPhone で 20pt を使う
    @State private var margin: CGFloat = 16
    /// 横のスクロールで見えている区分
    @State private var shown: Page?
    /// 先頭より下までスクロールしてある区分
    @State private var scrolled: Set<Page> = []

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Page.allCases) { page in
                    content(page)
                        // 横に並べた一覧では標準の余白が半分になるので、ほかの画面とそろえる
                        .contentMargins(.horizontal, margin, for: .scrollContent)
                        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { _, isScrolled in
                            if isScrolled { scrolled.insert(page) } else { scrolled.remove(page) }
                        }
                        .containerRelativeFrame(.horizontal)
                        .id(page)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        // 横のスクロールがあると上の帯が常に出るので、ほかの画面と同じく、行が下に入ったときだけ出す
        .scrollEdgeEffectHidden(!scrolled.contains(selection), for: .top)
        .scrollPosition(id: $shown)
        // 前回選んだ区分を復元したときも、その一覧から見せる
        .onAppear { shown = selection }
        .onChange(of: selection) { _, page in if shown != page { withAnimation { shown = page } } }
        .onChange(of: shown) { _, page in if let page { selection = page } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { margin = $0 >= 414 ? 20 : 16 }
        .background(Color(.systemGroupedBackground))
        .safeAreaBar(edge: .top) {
            Picker(title, selection: $selection) {
                ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 480)
            .padding(.horizontal, margin)
            .padding(.bottom, 8)
        }
    }
}
