import SwiftUI

@main
struct WebClassMobileApp: App {
    @State private var model = AppModel.shared
    @State private var gakumu = GakumuModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(gakumu)
                .onChange(of: model.isDemo, initial: true) { _, isDemo in if isDemo { gakumu.enterDemo() } }
                .environment(\.locale, Locale(identifier: "ja_JP"))
                .task { await model.start() }
        }
    }
}
