import SwiftUI
import WebKit

// MARK: 形が決まっていない問題

/// 形が決まっていない問題。ページの部品をそのまま SwiftUI に置き換える
struct OtherQuiz: View {
    let session: QuizSession
    @State private var page: LivePage

    init(session: QuizSession) {
        self.session = session
        let client = session.client
        let page = LivePage { client.liveView }
        page.leastWidth = 800
        _page = State(initialValue: page)
    }

    var body: some View {
        Group {
            if session.prefersWeb {
                LiveHost(view: session.client.liveView).ignoresSafeArea(edges: .bottom)
            } else {
                LivePageList(page: page) { url in
                    (try? await session.client.file(url, name: url.lastPathComponent)).flatMap { UIImage(contentsOfFile: $0.path()) }
                }
            }
        }
        .onAppear { session.client.showsLive = true }
        .onDisappear { session.client.showsLive = false }
        .task { await page.follow() }
    }
}
