import Foundation
import GeoCore
import RoutingEngine
import LocationEngine

/// Snapshot of where the user is on the active route.
public struct RouteProgress: Equatable, Sendable {
    public var routeID: UUID
    public var distanceAlong: Double
    public var distanceRemaining: Double
    /// Seconds remaining, derived from the provider's per-maneuver estimates (no live traffic).
    public var timeRemaining: Double
    /// Index of the next maneuver the user must perform.
    public var nextManeuverIndex: Int
    public var distanceToNextManeuver: Double
    public var distanceFromRoute: Double
    /// Snapped (or raw, if not snapped) position and heading for display.
    public var displayCoordinate: Coordinate
    public var displayCourse: Double?
    public var isSnapped: Bool
    public var currentLegIndex: Int

    public func estimatedArrival(from now: Date) -> Date { now.addingTimeInterval(timeRemaining) }
}

/// Tracks progress along a route from successive location fixes.
/// Pure value type: deterministic and unit-tested.
public struct RouteProgressTracker: Sendable {
    public let route: Route
    private let snapper = RouteSnapper()
    private var lastSegmentIndex = 0
    private var lastDistanceAlong = 0.0
    /// Seconds-per-metre for each maneuver stretch, used to scale partial progress.
    private let paceByManeuver: [Double]
    private let timeAfterManeuver: [Double]

    public init(route: Route) {
        self.route = route
        var pace: [Double] = []
        for (i, m) in route.maneuvers.enumerated() {
            let start = route.maneuverDistances[i]
            let end = i + 1 < route.maneuverDistances.count ? route.maneuverDistances[i + 1] : route.geometry.length
            let geomLen = max(end - start, 0)
            let len = geomLen > 1 ? geomLen : max(m.length, 1)
            pace.append(m.duration > 0 ? m.duration / len : (route.mode == .driving ? 1 / 11.0 : 1 / 1.3))
        }
        self.paceByManeuver = pace
        // Suffix sums of maneuver durations: time after maneuver i finishes.
        var suffix = Array(repeating: 0.0, count: route.maneuvers.count + 1)
        for i in stride(from: route.maneuvers.count - 1, through: 0, by: -1) {
            suffix[i] = suffix[i + 1] + route.maneuvers[i].duration
        }
        self.timeAfterManeuver = suffix
    }

    /// Feeds a filtered fix. Returns the new progress.
    public mutating func update(with sample: LocationSample) -> RouteProgress {
        let geom = route.geometry
        // Search a forward-biased window to avoid jumping onto a parallel/earlier pass of the route.
        let window = route.mode == .driving ? 60 : 40
        let from = max(0, lastSegmentIndex - 3)
        var projection = geom.project(sample.coordinate, searchFrom: from, searchTo: lastSegmentIndex + window)
        if let p = projection, p.distanceFromLine > 60 {
            // Possibly lost track (tunnel, long gap): fall back to a full search.
            if let full = geom.project(sample.coordinate), full.distanceFromLine < p.distanceFromLine { projection = full }
        }
        guard let proj = projection else {
            return RouteProgress(routeID: route.id, distanceAlong: 0, distanceRemaining: route.distance, timeRemaining: route.expectedTravelTime,
                                 nextManeuverIndex: 0, distanceToNextManeuver: 0, distanceFromRoute: .infinity,
                                 displayCoordinate: sample.coordinate, displayCourse: sample.course, isSnapped: false, currentLegIndex: 0)
        }
        let snapped = snapper.snap(sample, to: geom, projection: proj, mode: route.mode)
        // Only accept forward motion (or small GPS wobble backwards) while on route.
        var along = proj.distanceAlong
        if snapped.isSnapped, along < lastDistanceAlong, lastDistanceAlong - along < 25 { along = lastDistanceAlong }
        if snapped.isSnapped {
            lastSegmentIndex = proj.segmentIndex
            lastDistanceAlong = along
        }

        let next = nextManeuverIndex(after: along)
        let nextDistance = next < route.maneuverDistances.count ? route.maneuverDistances[next] : geom.length
        let remaining = max(0, geom.length - along)
        let time = timeRemaining(at: along, nextIndex: next)
        let legIndex = next < route.maneuvers.count ? route.maneuvers[next].legIndex : (route.maneuvers.last?.legIndex ?? 0)

        return RouteProgress(
            routeID: route.id,
            distanceAlong: along,
            // Scale geometric remaining distance to the provider's reported total so displays agree.
            distanceRemaining: geom.length > 0 && route.distance > 0 ? remaining * (route.distance / geom.length) : remaining,
            timeRemaining: time,
            nextManeuverIndex: next,
            distanceToNextManeuver: max(0, nextDistance - along),
            distanceFromRoute: proj.distanceFromLine,
            displayCoordinate: snapped.sample.coordinate,
            displayCourse: snapped.sample.course,
            isSnapped: snapped.isSnapped,
            currentLegIndex: legIndex
        )
    }

    /// First maneuver strictly ahead of `along` (with 5 m hysteresis so a maneuver
    /// isn't "passed" before the user reaches it).
    func nextManeuverIndex(after along: Double) -> Int {
        let ds = route.maneuverDistances
        var i = 0
        while i < ds.count && ds[i] <= along + 5 { i += 1 }
        // The depart maneuver (index 0) is never "next" once moving.
        return min(max(i, ds.count > 1 ? 1 : 0), max(ds.count - 1, 0))
    }

    func timeRemaining(at along: Double, nextIndex: Int) -> Double {
        guard !route.maneuvers.isEmpty else { return 0 }
        let current = max(0, nextIndex - 1)
        let nextDistance = nextIndex < route.maneuverDistances.count ? route.maneuverDistances[nextIndex] : route.geometry.length
        let partial = max(0, nextDistance - along) * paceByManeuver[current]
        let afterwards = nextIndex < timeAfterManeuver.count ? timeAfterManeuver[nextIndex] : 0
        return partial + afterwards
    }
}

/// Decides when the user has left the route, with hysteresis so GPS noise doesn't cause reroute storms.
public struct OffRouteDetector: Sendable {
    public var requiredConsecutiveFixes = 3
    public var minimumOffDuration: TimeInterval = 3
    private var offSince: Date?
    private var offCount = 0

    public init() {}

    public enum Verdict: Equatable, Sendable { case onRoute, uncertain, offRoute, wrongWay }

    /// - Parameter routeBearing: bearing of the route at the user's projected position.
    public mutating func evaluate(progress: RouteProgress, sample: LocationSample, mode: TravelMode, routeBearing: Double?) -> Verdict {
        // Don't decide anything on bad GPS.
        guard GPSQuality.from(accuracy: sample.horizontalAccuracy) != .unusable else { return .uncertain }
        let base: Double = mode == .driving ? 35 : 25
        let threshold = base + min(sample.horizontalAccuracy, 50) * 0.75

        var wrongWay = false
        if mode == .driving, let course = sample.course, (sample.speed ?? 0) > 4, progress.distanceFromRoute < threshold {
            // On the line but driving against it (e.g. missed turn then U-turned onto the route).
            if let routeBearing {
                wrongWay = abs(Geo.angleDifference(course, routeBearing)) > 135
            }
        }

        if progress.distanceFromRoute > threshold || wrongWay {
            offCount += 1
            if offSince == nil { offSince = sample.timestamp }
            let elapsed = sample.timestamp.timeIntervalSince(offSince!)
            if offCount >= requiredConsecutiveFixes && elapsed >= minimumOffDuration {
                return wrongWay ? .wrongWay : .offRoute
            }
            return .uncertain
        }
        offCount = 0
        offSince = nil
        return .onRoute
    }

    public mutating func reset() { offCount = 0; offSince = nil }
}

/// Arrival rules: close to the destination along the route, or physically within a radius of it.
public struct ArrivalDetector: Sendable {
    public init() {}
    public func hasArrived(progress: RouteProgress, sample: LocationSample, destination: Coordinate, mode: TravelMode) -> Bool {
        let radius: Double = mode == .driving ? 30 : 15
        if progress.isSnapped && progress.distanceRemaining <= radius { return true }
        return Geo.distance(sample.coordinate, destination) <= radius + min(sample.horizontalAccuracy, 20) * 0.5
    }
}
