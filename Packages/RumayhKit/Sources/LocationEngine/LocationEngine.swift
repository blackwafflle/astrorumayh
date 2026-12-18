import Foundation
import GeoCore
import RoutingEngine

/// One position fix, independent of CoreLocation.
public struct LocationSample: Equatable, Sendable {
    public var coordinate: Coordinate
    /// Horizontal accuracy radius in metres (negative = invalid, as in CoreLocation).
    public var horizontalAccuracy: Double
    /// Course over ground, degrees, or nil when unknown.
    public var course: Double?
    /// Metres per second, or nil when unknown.
    public var speed: Double?
    public var timestamp: Date
    /// True for fixes produced by `SimulatedLocationProvider`. Propagated so the UI can label them.
    public var isSimulated: Bool

    public init(coordinate: Coordinate, horizontalAccuracy: Double, course: Double? = nil, speed: Double? = nil,
                timestamp: Date = Date(), isSimulated: Bool = false) {
        self.coordinate = coordinate
        self.horizontalAccuracy = horizontalAccuracy
        self.course = course
        self.speed = speed
        self.timestamp = timestamp
        self.isSimulated = isSimulated
    }
}

public enum LocationAuthorization: Sendable, Equatable {
    case notDetermined, denied, restricted, whenInUse, always
    public var allowsUpdates: Bool { self == .whenInUse || self == .always }
}

public enum GPSQuality: Sendable, Equatable {
    case good, degraded, unusable
    public static func from(accuracy: Double) -> GPSQuality {
        if accuracy < 0 || accuracy > 100 { return .unusable }
        return accuracy > 35 ? .degraded : .good
    }
}

/// A single source of location fixes. Only ONE provider instance runs per app process; both
/// the iPhone UI and CarPlay read positions through `SharedNavigationState`.
@MainActor
public protocol LocationProvider: AnyObject {
    var authorization: LocationAuthorization { get }
    var isSimulated: Bool { get }
    /// Called for every accepted fix.
    var onLocation: ((LocationSample) -> Void)? { get set }
    var onAuthorizationChange: ((LocationAuthorization) -> Void)? { get set }
    func requestAuthorization()
    /// `navigating` raises accuracy and enables background updates; browsing uses less power.
    func start(navigating: Bool)
    func stop()
}

/// A location source that can drive along a given path (the simulator, or a wrapper around it).
@MainActor
public protocol RouteFollowing: AnyObject {
    func follow(_ path: Polyline?)
}

/// Rejects implausible fixes and stabilises heading at low speed.
public struct LocationFilter: Sendable {
    public var maxAcceptedAccuracy: Double = 100
    /// Faster than ~324 km/h between fixes is treated as a GPS jump.
    public var maxImpliedSpeed: Double = 90
    public private(set) var last: LocationSample?
    public private(set) var stableHeading: Double?

    public init() {}

    /// Returns the cleaned sample or nil if it should be discarded.
    public mutating func accept(_ raw: LocationSample) -> LocationSample? {
        guard raw.coordinate.isValid, raw.horizontalAccuracy >= 0, raw.horizontalAccuracy <= maxAcceptedAccuracy else { return nil }
        var s = raw
        if let prev = last {
            let dt = s.timestamp.timeIntervalSince(prev.timestamp)
            if dt <= 0 { return nil } // out-of-order / duplicate
            let d = Geo.distance(prev.coordinate, s.coordinate)
            if d / dt > maxImpliedSpeed && d > s.horizontalAccuracy + prev.horizontalAccuracy { return nil }
            if s.speed == nil || (s.speed ?? -1) < 0 { s.speed = d / dt }
        }
        if let c = s.course, c >= 0, (s.speed ?? 0) >= 1.5 {
            stableHeading = Geo.normalizeBearing(c)
        } else if let prev = last, Geo.distance(prev.coordinate, s.coordinate) > max(8, s.horizontalAccuracy) {
            stableHeading = Geo.bearing(from: prev.coordinate, to: s.coordinate)
        }
        s.course = stableHeading
        last = s
        return s
    }

    public mutating func reset() { last = nil; stableHeading = nil }
}

/// Route-aware map matching: snaps fixes onto the active route when they plausibly lie on it.
/// Full road-graph matching (off-route) needs the routing graph on-device and is out of scope —
/// see docs/KNOWN_LIMITATIONS.md.
public struct RouteSnapper: Sendable {
    public init() {}

    public struct Result: Equatable, Sendable {
        public var sample: LocationSample
        public var projection: PolylineProjection
        public var isSnapped: Bool
    }

    public func snap(_ sample: LocationSample, to route: Polyline, projection: PolylineProjection, mode: TravelMode) -> Result {
        let tolerance = min(45, (mode == .driving ? 22 : 12) + sample.horizontalAccuracy * 0.5)
        var headingAgrees = true
        if let course = sample.course, (sample.speed ?? 0) > 2 {
            headingAgrees = abs(Geo.angleDifference(course, projection.segmentBearing)) < 60
        }
        guard projection.distanceFromLine <= tolerance, headingAgrees else {
            return Result(sample: sample, projection: projection, isSnapped: false)
        }
        var snapped = sample
        snapped.coordinate = projection.point
        if (sample.speed ?? 0) > 1 { snapped.course = projection.segmentBearing }
        return Result(sample: snapped, projection: projection, isSnapped: true)
    }
}

/// DEVELOPMENT ONLY. Drives along a route at a chosen speed and emits fixes flagged `isSimulated`.
/// The UI shows a permanent "SIMULATED GPS" badge while it is active; it is compiled out of
/// production behaviour by `AppConfiguration.simulatedLocationAllowed`.
@MainActor
public final class SimulatedLocationProvider: LocationProvider, RouteFollowing {
    public private(set) var authorization: LocationAuthorization = .whenInUse
    public let isSimulated = true
    public var onLocation: ((LocationSample) -> Void)?
    public var onAuthorizationChange: ((LocationAuthorization) -> Void)?

    public var speed: Double
    public var tickInterval: TimeInterval
    /// When false, `start` does not run a timer and fixes are produced only by `emitTick` (tests).
    public var drivesItself = true
    /// Optional lateral noise (metres) to exercise filtering and off-route logic.
    public var noiseMetres: Double
    private var path: Polyline?
    private var travelled: Double = 0
    private var parked: Coordinate
    private var task: Task<Void, Never>?

    public init(start: Coordinate, speed: Double = 13.9, tickInterval: TimeInterval = 1, noiseMetres: Double = 0) {
        self.parked = start
        self.speed = speed
        self.tickInterval = tickInterval
        self.noiseMetres = noiseMetres
    }

    /// Sets the path to follow (typically the active route). nil = stand still.
    public func follow(_ path: Polyline?) {
        self.path = path
        travelled = 0
    }

    public func requestAuthorization() { onAuthorizationChange?(authorization) }

    public func start(navigating: Bool) {
        guard drivesItself, task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.emitTick()
                try? await Task.sleep(nanoseconds: UInt64(self.tickInterval * 1_000_000_000))
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    /// Advances one tick. Exposed for deterministic tests.
    public func emitTick(now: Date = Date()) {
        var coordinate = parked
        var course: Double?
        var currentSpeed = 0.0
        if let path, path.length > 0 {
            travelled = min(path.length, travelled + speed * tickInterval)
            coordinate = path.coordinate(atDistance: travelled) ?? parked
            course = path.bearing(atDistance: travelled)
            currentSpeed = travelled < path.length ? speed : 0
            parked = coordinate
        }
        if noiseMetres > 0 {
            coordinate = Geo.destination(from: coordinate, distance: Double.random(in: 0...noiseMetres), bearing: Double.random(in: 0..<360))
        }
        onLocation?(LocationSample(coordinate: coordinate, horizontalAccuracy: 5, course: course, speed: currentSpeed,
                                   timestamp: now, isSimulated: true))
    }
}
