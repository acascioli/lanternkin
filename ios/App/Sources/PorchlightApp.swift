import SwiftUI
import UIKit

@main
struct PorchlightApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(delegate.model)
                .environment(delegate.themes)
        }
    }
}

/// Everything starts here and not from a screen: iOS can launch the app in the
/// background, where no screen ever appears.
final class AppDelegate: NSObject, UIApplicationDelegate {
    let model = AppModel()
    let themes = ThemeStore()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        model.lock.makeCover = { [lock = model.lock, themes] in
            UIHostingController(rootView: LockCover(lock: lock).themed().environment(themes))
        }
        model.start(forLocation: options?[.location] != nil)
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        model.wakeTokenArrived(token)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        model.location.record("error", [(.message, "APNs \((error as NSError).code)")])
    }

    /// Somebody asks for a fresh position. iOS gives 30 seconds.
    func application(
        _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        await model.answerRequest() ? .newData : .noData
    }
}
