import SwiftUI

@main
struct WebClassMobileApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel.shared
    @State private var gakumu = GakumuModel.shared
    /// 通知を押して起動したときに間に合うよう、起動と同時に用意する
    private let notifier = Notifier.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(gakumu)
                .onChange(of: model.isDemo, initial: true) { _, isDemo in if isDemo { gakumu.enterDemo() } }
                .environment(\.locale, Locale(identifier: "ja_JP"))
                .task { await model.start() }
        }
        .backgroundTask(.appRefresh(Notifier.refreshID)) { await Notifier.shared.check(AppModel.shared) }
    }
}
