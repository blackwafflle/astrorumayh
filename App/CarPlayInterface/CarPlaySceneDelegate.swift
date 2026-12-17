import CarPlay
import UIKit

/// Main CarPlay navigation scene (requires the com.apple.developer.carplay-maps entitlement).
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var controller: CarPlayNavigationController?

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController,
                                  to window: CPWindow) {
        MainActor.assumeIsolated {
            let container = AppContainer.shared!
            container.carPlayDidConnect()
            let controller = CarPlayNavigationController(interfaceController: interfaceController, window: window, container: container)
            controller.start()
            self.controller = controller
        }
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnect interfaceController: CPInterfaceController,
                                  from window: CPWindow) {
        MainActor.assumeIsolated {
            controller?.stop()
            controller = nil
            // Guidance keeps running on the iPhone (shared store); nothing is cancelled here.
            AppContainer.shared.carPlayDidDisconnect()
        }
    }
}

/// CarPlay Dashboard: a compact live map plus shortcut buttons, where the vehicle supports it.
final class CarPlayDashboardSceneDelegate: UIResponder, CPTemplateApplicationDashboardSceneDelegate {
    private var mapController: MapViewController?

    func templateApplicationDashboardScene(_ templateApplicationDashboardScene: CPTemplateApplicationDashboardScene,
                                           didConnect dashboardController: CPDashboardController,
                                           to window: UIWindow) {
        MainActor.assumeIsolated {
            let container = AppContainer.shared!
            let map = MapViewController(presentation: .dashboard, container: container)
            map.language = container.settings.language
            map.threeDimensional = false
            map.onSystemAppearanceChange = { [weak map] dark in
                map?.theme = container.settings.themePreference.resolve(systemIsDark: dark, isNight: nil)
            }
            window.rootViewController = map
            mapController = map
            dashboardController.shortcutButtons = Self.shortcuts(container: container)
        }
    }

    func templateApplicationDashboardScene(_ templateApplicationDashboardScene: CPTemplateApplicationDashboardScene,
                                           didDisconnect dashboardController: CPDashboardController,
                                           from window: UIWindow) {
        MainActor.assumeIsolated {
            mapController?.stop()
            mapController = nil
        }
    }

    @MainActor
    private static func shortcuts(container: AppContainer) -> [CPDashboardButton] {
        let strings = container.settings.strings
        var buttons: [CPDashboardButton] = []
        if let home = container.settings.savedPlaces.first(where: { $0.kind == .home }) {
            buttons.append(CPDashboardButton(titleVariants: [strings(.home)], subtitleVariants: [home.name],
                                             image: CarPlayImages.symbol("house.fill")) { _ in
                MainActor.assumeIsolated {
                    container.navigate(to: [.init(coordinate: home.coordinate, name: home.name)], mode: .driving, autoStart: true)
                }
            })
        }
        if let car = container.settings.savedPlaces.first(where: { $0.kind == .vehicle }) {
            buttons.append(CPDashboardButton(titleVariants: [strings(.parkedVehicle)], subtitleVariants: [],
                                             image: CarPlayImages.symbol("car.fill")) { _ in
                MainActor.assumeIsolated {
                    container.navigate(to: [.init(coordinate: car.coordinate, name: car.name)], mode: .driving, autoStart: true)
                }
            })
        }
        return buttons
    }
}

enum CarPlayImages {
    static func symbol(_ name: String, pointSize: CGFloat = 22) -> UIImage {
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        return UIImage(systemName: name, withConfiguration: config) ?? UIImage(systemName: "circle")!
    }
}
