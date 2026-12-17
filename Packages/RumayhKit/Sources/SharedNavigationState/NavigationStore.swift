import Foundation
import GeoCore
import AppCore
import RoutingEngine
import LocationEngine
import NavigationEngine
import VoiceGuidance
import Persistence

public enum NavigationPhase: String, Equatable, Sendable {
    case idle, previewing, navigating, arrived
}

/// Immutable view of navigation that every screen renders from.
public struct NavigationSnapshot: Equatable, Sendable {
    public var phase: NavigationPhase = .idle
    public var mode: TravelMode = .driving
    public var stops: [Waypoint] = []
    public var candidateRoutes: [Route] = []
    public var selectedRouteID: UUID?
    public var activeRoute: Route?
    public var progress: RouteProgress?
    public var lastLocation: LocationSample?
    public var gpsQuality: GPSQuality = .unusable
    public var isRequestingRoutes = false
    public var isRerouting = false
    public var lastError: NavigationIssue?
    public var voiceMuted = false
    public var language: AppLanguage = .english

    public var destination: Waypoint? { stops.last }
    public var isSimulatedLocation: Bool { lastLocation?.isSimulated ?? false }
    public var selectedRoute: Route? { candidateRoutes.first { $0.id == selectedRouteID } ?? activeRoute }
    public var nextManeuver: Maneuver? {
        guard let r = activeRoute, let p = progress, p.nextManeuverIndex < r.maneuvers.count else { return nil }
        return r.maneuvers[p.nextManeuverIndex]
    }
}

public enum NavigationIssue: Equatable, Sendable {
    case locationUnavailable
    case noRoute
    case offline
    case provider(String)
}

public enum NavigationEvent: Equatable, Sendable {
    case previewReady
    case selectionChanged
    case navigationStarted(routeID: UUID)
    case routeReplaced(routeID: UUID)
    case rerouteStarted
    case rerouteFailed
    case progressUpdated
    case waypointReached(index: Int)
    case arrived
    case navigationEnded
    case locationUpdated
    case settingsChanged
}

/// Opaque handle returned by `addObserver`.
public struct ObservationToken: Hashable, Sendable { let id: UUID }

/// THE shared navigation state for the whole process.
///
/// - Exactly one instance exists (owned by the app container).
/// - It owns the only location subscription, the only route requests and the only voice queue.
/// - iPhone and CarPlay views are pure observers that call intent methods; neither keeps its own
///   copy of the route, so starting on one screen and continuing on the other is automatic.
@MainActor
public final class NavigationStore {
    public private(set) var snapshot = NavigationSnapshot()

    private let routing: RoutingProvider
    private let location: LocationProvider
    private let voice: VoiceGuidanceCoordinator?
    private let places: PlaceStore?
    private let now: () -> Date

    private var filter = LocationFilter()
    private var tracker: RouteProgressTracker?
    private var offRoute = OffRouteDetector()
    private let arrival = ArrivalDetector()
    private var planner = AnnouncementPlanner()
    private var observers: [UUID: (NavigationEvent, NavigationSnapshot) -> Void] = [:]

    private var previewTask: Task<Void, Never>?
    private var previewRequest: RouteRequest?
    private var rerouteTask: Task<Void, Never>?
    private var lastRerouteAttempt: Date = .distantPast
    public var minimumRerouteInterval: TimeInterval = 5
    private var lastLegIndex = 0
    /// Number of `RoutingProvider.routes` calls made (exposed for tests / diagnostics).
    public private(set) var routeRequestCount = 0

    public init(routing: RoutingProvider, location: LocationProvider, voice: VoiceGuidanceCoordinator?,
                places: PlaceStore?, language: AppLanguage, voiceMuted: Bool = false, now: @escaping () -> Date = Date.init) {
        self.routing = routing
        self.location = location
        self.voice = voice
        self.places = places
        self.now = now
        snapshot.language = language
        snapshot.voiceMuted = voiceMuted
        voice?.setMuted(voiceMuted)
        location.onLocation = { [weak self] sample in self?.handle(sample) }
    }

    // MARK: Observation

    @discardableResult
    public func addObserver(_ handler: @escaping (NavigationEvent, NavigationSnapshot) -> Void) -> ObservationToken {
        let id = UUID()
        observers[id] = handler
        return ObservationToken(id: id)
    }

    public func removeObserver(_ token: ObservationToken) { observers[token.id] = nil }

    private func emit(_ event: NavigationEvent) {
        let s = snapshot
        for handler in observers.values { handler(event, s) }
    }

    // MARK: Lifecycle

    /// Starts low-power location for browsing. Safe to call repeatedly.
    public func activate() {
        location.requestAuthorization()
        location.start(navigating: snapshot.phase == .navigating)
    }

    public func setLanguage(_ language: AppLanguage) {
        guard language != snapshot.language else { return }
        snapshot.language = language
        emit(.settingsChanged)
    }

    public func setVoiceMuted(_ muted: Bool) {
        snapshot.voiceMuted = muted
        voice?.setMuted(muted)
        Task { [places] in try? await places?.updatePreferences { $0.voiceMuted = muted } }
        emit(.settingsChanged)
    }

    // MARK: Intents — routing

    /// Requests route options to `stops` from the current position. Repeated calls with the same
    /// request while one is in flight are coalesced (iPhone + CarPlay can't double-request).
    public func previewRoutes(to stops: [Waypoint], mode: TravelMode) {
        guard let origin = snapshot.lastLocation else {
            snapshot.lastError = .locationUnavailable
            emit(.previewReady)
            return
        }
        let request = RouteRequest(origin: origin.coordinate, originHeading: origin.course, stops: stops, mode: mode,
                                   alternatives: 2, language: snapshot.language)
        if previewTask != nil, let pending = previewRequest, pending.stops == request.stops, pending.mode == mode { return }
        previewTask?.cancel()
        previewRequest = request
        snapshot.isRequestingRoutes = true
        snapshot.lastError = nil
        snapshot.stops = stops
        snapshot.mode = mode
        if snapshot.phase != .navigating { snapshot.phase = .previewing }
        emit(.selectionChanged)

        previewTask = Task { [weak self] in
            guard let self else { return }
            self.routeRequestCount += 1
            do {
                let routes = try await self.routing.routes(for: request)
                guard !Task.isCancelled else { return }
                self.snapshot.candidateRoutes = routes
                self.snapshot.selectedRouteID = routes.first?.id
                self.snapshot.lastError = routes.isEmpty ? .noRoute : nil
            } catch {
                guard !Task.isCancelled else { return }
                self.snapshot.candidateRoutes = []
                self.snapshot.selectedRouteID = nil
                self.snapshot.lastError = Self.issue(from: error)
            }
            self.snapshot.isRequestingRoutes = false
            self.previewTask = nil
            self.previewRequest = nil
            self.emit(.previewReady)
        }
    }

    public func selectRoute(id: UUID) {
        guard snapshot.candidateRoutes.contains(where: { $0.id == id }) else { return }
        snapshot.selectedRouteID = id
        emit(.selectionChanged)
    }

    /// Starts guidance on the selected candidate (or `routeID`). Idempotent per route.
    public func startNavigation(routeID: UUID? = nil) {
        let id = routeID ?? snapshot.selectedRouteID
        guard let route = snapshot.candidateRoutes.first(where: { $0.id == id }) else { return }
        if snapshot.phase == .navigating, snapshot.activeRoute?.id == route.id { return }
        begin(route: route)
        if let dest = route.stops.last {
            let name = dest.name ?? Strings(snapshot.language)(.droppedPin)
            Task { [places] in try? await places?.recordDestination(name: name, coordinate: dest.coordinate) }
        }
        let formatter = InstructionFormatter(language: snapshot.language)
        if let first = route.maneuvers.first,
           let a = planner.oneOff(key: "\(route.id)#depart", text: formatter.spokenText(for: first, distance: nil), language: snapshot.language, now: now()) {
            voice?.enqueue(a, now: now())
        }
        emit(.navigationStarted(routeID: route.id))
    }

    /// Ends guidance (user cancel, CarPlay cancel, or another nav app taking over).
    public func endNavigation() {
        guard snapshot.phase != .idle else { return }
        previewTask?.cancel(); previewTask = nil; previewRequest = nil
        rerouteTask?.cancel(); rerouteTask = nil
        tracker = nil
        offRoute.reset()
        planner.reset()
        voice?.cancelAll()
        snapshot.phase = .idle
        snapshot.activeRoute = nil
        snapshot.candidateRoutes = []
        snapshot.selectedRouteID = nil
        snapshot.progress = nil
        snapshot.stops = []
        snapshot.isRerouting = false
        snapshot.isRequestingRoutes = false
        snapshot.lastError = nil
        (location as? RouteFollowing)?.follow(nil)
        location.start(navigating: false)
        emit(.navigationEnded)
    }

    /// Replaces the destination mid-trip (from either screen) and reroutes immediately.
    public func changeDestination(to stops: [Waypoint]) {
        guard snapshot.phase == .navigating else { previewRoutes(to: stops, mode: snapshot.mode); return }
        snapshot.stops = stops
        reroute(force: true)
    }

    // MARK: Location pipeline

    /// Entry point for every raw fix (from the single LocationProvider).
    public func handle(_ raw: LocationSample) {
        guard let sample = filter.accept(raw) else { return }
        snapshot.lastLocation = sample
        snapshot.gpsQuality = GPSQuality.from(accuracy: sample.horizontalAccuracy)

        guard snapshot.phase == .navigating, var t = tracker, let route = snapshot.activeRoute else {
            emit(.locationUpdated)
            return
        }
        let progress = t.update(with: sample)
        tracker = t
        snapshot.progress = progress

        // Waypoints (multi-stop)
        if progress.currentLegIndex > lastLegIndex {
            let reached = lastLegIndex
            lastLegIndex = progress.currentLegIndex
            if let a = planner.oneOff(key: "\(route.id)#leg\(reached)", text: InstructionFormatter(language: snapshot.language)
                .spokenText(for: Maneuver(kind: .arriveWaypoint, length: 0, duration: 0, shapeIndex: 0, location: sample.coordinate), distance: nil),
                                      language: snapshot.language, now: now()) {
                voice?.enqueue(a, now: now())
            }
            emit(.waypointReached(index: reached))
        }

        // Arrival
        if let dest = route.stops.last?.coordinate, progress.currentLegIndex >= route.stops.count - 1,
           arrival.hasArrived(progress: progress, sample: sample, destination: dest, mode: route.mode) {
            finishArrival(route: route)
            return
        }

        // Off-route → reroute
        let verdict = offRoute.evaluate(progress: progress, sample: sample, mode: route.mode,
                                        routeBearing: route.geometry.bearing(atDistance: progress.distanceAlong))
        if verdict == .offRoute || verdict == .wrongWay {
            reroute(force: false)
        } else if snapshot.gpsQuality != .unusable,
                  let a = planner.plan(route: route, progress: progress, speed: sample.speed ?? 0,
                                       formatter: InstructionFormatter(language: snapshot.language), now: now()) {
            voice?.enqueue(a, now: now())
        }
        emit(.progressUpdated)
    }

    // MARK: Internals

    private func begin(route: Route) {
        tracker = RouteProgressTracker(route: route)
        offRoute.reset()
        lastLegIndex = 0
        snapshot.activeRoute = route
        snapshot.stops = route.stops
        snapshot.mode = route.mode
        snapshot.phase = .navigating
        snapshot.progress = nil
        snapshot.lastError = nil
        (location as? RouteFollowing)?.follow(route.geometry)
        location.start(navigating: true)
        if let s = snapshot.lastLocation { handle(LocationSample(coordinate: s.coordinate, horizontalAccuracy: s.horizontalAccuracy,
                                                                 course: s.course, speed: s.speed, timestamp: s.timestamp.addingTimeInterval(0.001),
                                                                 isSimulated: s.isSimulated)) }
    }

    private func finishArrival(route: Route) {
        if let a = planner.oneOff(key: "\(route.id)#arrive", text: InstructionFormatter(language: snapshot.language)
            .spokenText(for: Maneuver(kind: .arrive, length: 0, duration: 0, shapeIndex: 0, location: route.stops.last!.coordinate), distance: nil),
                                  language: snapshot.language, now: now()) {
            voice?.enqueue(a, now: now())
        }
        tracker = nil
        rerouteTask?.cancel(); rerouteTask = nil
        snapshot.phase = .arrived
        snapshot.isRerouting = false
        (location as? RouteFollowing)?.follow(nil)
        location.start(navigating: false)
        emit(.arrived)
    }

    /// Requests a new route from the current position to the remaining stops.
    /// Throttled and single-flight so GPS noise or two screens can never cause a request storm.
    private func reroute(force: Bool) {
        guard rerouteTask == nil, let here = snapshot.lastLocation else { return }
        let t = now()
        guard force || t.timeIntervalSince(lastRerouteAttempt) >= minimumRerouteInterval else { return }
        lastRerouteAttempt = t
        let remainingStops: [Waypoint]
        if force { remainingStops = snapshot.stops }
        else {
            let leg = snapshot.progress?.currentLegIndex ?? 0
            remainingStops = Array(snapshot.stops.dropFirst(min(leg, max(0, snapshot.stops.count - 1))))
        }
        guard !remainingStops.isEmpty else { return }
        let request = RouteRequest(origin: here.coordinate, originHeading: here.course, stops: remainingStops,
                                   mode: snapshot.mode, alternatives: 0, language: snapshot.language)
        snapshot.isRerouting = true
        emit(.rerouteStarted)
        rerouteTask = Task { [weak self] in
            guard let self else { return }
            self.routeRequestCount += 1
            do {
                let routes = try await self.routing.routes(for: request)
                guard !Task.isCancelled, self.snapshot.phase == .navigating, let best = routes.first else {
                    self.rerouteTask = nil
                    self.snapshot.isRerouting = false
                    return
                }
                self.snapshot.isRerouting = false
                self.snapshot.lastError = nil
                self.snapshot.candidateRoutes = [best]
                self.snapshot.selectedRouteID = best.id
                self.rerouteTask = nil
                self.begin(route: best)
                self.emit(.routeReplaced(routeID: best.id))
            } catch {
                guard !Task.isCancelled else { return }
                self.rerouteTask = nil
                self.snapshot.isRerouting = false
                // Keep guiding on the old route; the next off-route fix retries after the throttle.
                self.snapshot.lastError = Self.issue(from: error)
                self.emit(.rerouteFailed)
            }
        }
    }

    static func issue(from error: Error) -> NavigationIssue {
        switch error {
        case RoutingError.offline: return .offline
        case RoutingError.noRoute: return .noRoute
        case RoutingError.invalidRequest(let m), RoutingError.provider(let m): return .provider(m)
        default: return .provider(String(describing: error))
        }
    }
}
