import UIKit

/// 新着を確認するきっかけになる、画面に出ない合図。サーバーが知るのは、この端末への宛先だけ。
/// サーバーの場所はビルドするときに Local.xcconfig で決める。空なら何もしない
enum Signal {
    private static func value(_ key: String) -> String? { (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : $0 } }
    private static let server: URL? = value("PushServer").flatMap { host in
        #if DEBUG
        if host.hasPrefix("localhost:") { return URL(string: "http://\(host)/device") }
        #endif
        return URL(string: "https://\(host)/device")
    }
    private static let key = value("PushKey")
    static var isAvailable: Bool { server != nil && key != nil }

    private static let sentKey = "pushDevice", sentAtKey = "pushDeviceAt"

    /// 通知の設定に合わせて、合図を受け取る準備をするか、やめる
    static func update(isOn: Bool) {
        guard isAvailable else { return }
        if isOn { UIApplication.shared.registerForRemoteNotifications(); return }
        guard let device = UserDefaults.standard.string(forKey: sentKey) else { return }
        Task { if await send("DELETE", device) { UserDefaults.standard.removeObject(forKey: sentKey) } }
    }

    /// 宛先が変わったときと、1日に一度だけサーバーに伝える
    static func register(_ token: Data) async {
        let device = token.map { String(format: "%02x", $0) }.joined(), store = UserDefaults.standard
        let last = store.object(forKey: sentAtKey) as? Date ?? .distantPast
        guard Notifier.shared.settings.watches, device != store.string(forKey: sentKey) || last.timeIntervalSinceNow < -86_400 else { return }
        guard await send("PUT", device) else { return }
        store.set(device, forKey: sentKey)
        store.set(Date.now, forKey: sentAtKey)
    }

    private static func send(_ method: String, _ device: String) async -> Bool {
        guard let server, let key else { return false }
        var request = URLRequest(url: server, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = Data(device.utf8)
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 204
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if Notifier.shared.settings.watches { Signal.update(isOn: true) }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Task { await Signal.register(token) }
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification info: [AnyHashable: Any],
                     fetchCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void) {
        // 使っている間は画面の更新で足りるので、読み込みを重ねない
        guard application.applicationState != .active else { return done(.noData) }
        Task {
            await Notifier.shared.check(AppModel.shared)
            done(.newData)
        }
    }
}
