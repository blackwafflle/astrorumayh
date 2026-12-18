import UIKit
import SwiftUI
import CarPlay

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    /// Same string as `UISceneSessionRoleCarTemplateApplicationDashboard`'s value in Info.plist; the SDK
    /// does not expose it as a `UISceneSession.Role` member in Swift.
    static let carPlayDashboardRole = UISceneSession.Role(rawValue: "CPTemplateApplicationDashboardSceneSessionRoleApplication")

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Runs before any scene (iPhone or CarPlay) connects, including CarPlay-only launches.
        AppContainer.bootstrap()
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        switch connectingSceneSession.role {
        case UISceneSession.Role.carTemplateApplication:
            let config = UISceneConfiguration(name: "CarPlay", sessionRole: connectingSceneSession.role)
            config.delegateClass = CarPlaySceneDelegate.self
            return config
        case Self.carPlayDashboardRole:
            let config = UISceneConfiguration(name: "CarPlay-Dashboard", sessionRole: connectingSceneSession.role)
            config.delegateClass = CarPlayDashboardSceneDelegate.self
            return config
        default:
            let config = UISceneConfiguration(name: "Phone", sessionRole: connectingSceneSession.role)
            config.delegateClass = PhoneSceneDelegate.self
            return config
        }
    }
}

/// Hosts the SwiftUI iPhone interface.
final class PhoneSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let container = AppContainer.shared!
        let model = PhoneViewModel(container: container)
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UIHostingController(rootView: RootView(model: model))
        window.makeKeyAndVisible()
        self.window = window
        container.store.activate()
    }
}
