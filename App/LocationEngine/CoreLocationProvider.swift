import CoreLocation
import GeoCore
import LocationEngine

/// The one real GPS source. Requests When-In-Use authorization only; background updates are
/// enabled solely while guidance is active (UIBackgroundModes: location).
@MainActor
final class CoreLocationProvider: NSObject, LocationProvider, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var backgroundSession: AnyObject?
    private(set) var authorization: LocationAuthorization = .notDetermined
    let isSimulated = false
    var onLocation: ((LocationSample) -> Void)?
    var onAuthorizationChange: ((LocationAuthorization) -> Void)?
    private var wantsUpdates = false
    private var navigating = false

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        authorization = Self.map(manager.authorizationStatus)
    }

    func requestAuthorization() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
    }

    func start(navigating: Bool) {
        wantsUpdates = true
        self.navigating = navigating
        guard authorization.allowsUpdates else { return }
        manager.desiredAccuracy = navigating ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = navigating ? kCLDistanceFilterNone : 10
        manager.allowsBackgroundLocationUpdates = navigating
        manager.showsBackgroundLocationIndicator = navigating
        if navigating {
            if backgroundSession == nil { backgroundSession = CLBackgroundActivitySession() }
        } else {
            (backgroundSession as? CLBackgroundActivitySession)?.invalidate()
            backgroundSession = nil
        }
        manager.startUpdatingLocation()
    }

    func stop() {
        wantsUpdates = false
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        (backgroundSession as? CLBackgroundActivitySession)?.invalidate()
        backgroundSession = nil
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let samples = locations.map(LocationSample.init(clLocation:))
        MainActor.assumeIsolated {
            for s in samples { onLocation?(s) }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            authorization = Self.map(status)
            onAuthorizationChange?(authorization)
            if wantsUpdates && authorization.allowsUpdates { start(navigating: navigating) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // kCLErrorLocationUnknown is transient; the store's GPS-quality state covers the UI.
    }

    static func map(_ s: CLAuthorizationStatus) -> LocationAuthorization {
        switch s {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .restricted: return .restricted
        case .authorizedWhenInUse: return .whenInUse
        case .authorizedAlways: return .always
        @unknown default: return .denied
        }
    }
}

extension LocationSample {
    init(clLocation l: CLLocation) {
        self.init(coordinate: Coordinate(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude),
                  horizontalAccuracy: l.horizontalAccuracy,
                  course: l.course >= 0 ? l.course : nil,
                  speed: l.speed >= 0 ? l.speed : nil,
                  timestamp: l.timestamp,
                  isSimulated: false)
    }

    var clLocation: CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude),
                   altitude: 0, horizontalAccuracy: horizontalAccuracy, verticalAccuracy: -1,
                   course: course ?? -1, speed: speed ?? -1, timestamp: timestamp)
    }
}

/// Wraps the real provider and the development simulator behind one `LocationProvider`, so the
/// store never knows (or cares) which is active. The simulator can only be selected when the
/// build configuration allows it, and every simulated fix is flagged `isSimulated`, which the UI
/// turns into a permanent "SIMULATED GPS" badge on both iPhone and CarPlay.
@MainActor
final class SwitchableLocationProvider: LocationProvider, RouteFollowing {
    let real: CoreLocationProvider
    let simulationAllowed: Bool
    private(set) var simulator: SimulatedLocationProvider?
    private var running: Bool?
    var onLocation: ((LocationSample) -> Void)?
    var onAuthorizationChange: ((LocationAuthorization) -> Void)?

    init(real: CoreLocationProvider, simulationAllowed: Bool) {
        self.real = real
        self.simulationAllowed = simulationAllowed
        real.onLocation = { [weak self] s in if self?.simulator == nil { self?.onLocation?(s) } }
        real.onAuthorizationChange = { [weak self] a in self?.onAuthorizationChange?(a) }
    }

    var authorization: LocationAuthorization { simulator?.authorization ?? real.authorization }
    var isSimulated: Bool { simulator != nil }

    func requestAuthorization() { real.requestAuthorization() }

    func start(navigating: Bool) {
        running = navigating
        if let simulator { simulator.start(navigating: navigating) } else { real.start(navigating: navigating) }
    }

    func stop() {
        running = nil
        real.stop()
        simulator?.stop()
    }

    func follow(_ path: Polyline?) { simulator?.follow(path) }

    /// Development only. `start` is where the simulated car begins (usually the last real fix).
    func setSimulation(enabled: Bool, start: Coordinate) {
        guard simulationAllowed else { return }
        if enabled, simulator == nil {
            let sim = SimulatedLocationProvider(start: start, speed: 13.9)
            sim.onLocation = { [weak self] s in self?.onLocation?(s) }
            real.stop()
            simulator = sim
            if let running { sim.start(navigating: running) }
        } else if !enabled, let sim = simulator {
            sim.stop()
            simulator = nil
            if let running { real.start(navigating: running) }
        }
    }
}
