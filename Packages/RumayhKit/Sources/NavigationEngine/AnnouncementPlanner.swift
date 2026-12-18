import Foundation
import AppCore
import RoutingEngine

/// The stages at which a maneuver is announced.
public enum AnnouncementStage: Int, Codable, Sendable, Comparable {
    case early = 0, prepare = 1, now = 2
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct Announcement: Equatable, Sendable {
    /// Unique key: route + maneuver + stage. Used to guarantee each prompt is spoken once,
    /// no matter how many screens (iPhone, CarPlay, dashboard) are observing navigation.
    public var key: String
    public var text: String
    public var language: AppLanguage
    public var createdAt: Date
}

/// Decides when to speak, based on distance-to-maneuver and current speed.
public struct AnnouncementPlanner: Sendable {
    private var spoken = Set<String>()

    public init() {}

    /// Trigger distances (metres) for a maneuver at the given speed.
    public static func thresholds(speed: Double, mode: TravelMode, isHighway: Bool) -> (early: Double, prepare: Double, now: Double) {
        let v = max(speed, mode == .driving ? 8 : 1.2)
        switch mode {
        case .walking:
            return (early: 200, prepare: 60, now: 15)
        case .driving:
            let early = isHighway ? max(1600, v * 60) : max(700, v * 35)
            let prepare = max(isHighway ? 500 : 180, v * 15)
            let now = min(max(35, v * 4.5), prepare * 0.5)
            return (early, prepare, now)
        }
    }

    /// Returns at most one announcement to make for this progress update.
    public mutating func plan(route: Route, progress: RouteProgress, speed: Double, formatter: InstructionFormatter, now: Date = Date()) -> Announcement? {
        guard progress.nextManeuverIndex < route.maneuvers.count else { return nil }
        let index = progress.nextManeuverIndex
        let m = route.maneuvers[index]
        let distance = progress.distanceToNextManeuver
        let isHighway = route.hasHighways && [.exitRight, .exitLeft, .keepLeft, .keepRight, .rampRight, .rampLeft, .merge].contains(m.kind)
        let t = Self.thresholds(speed: speed, mode: route.mode, isHighway: isHighway)
        // Length of the stretch leading to this maneuver: if it's short, skip the early call.
        let stretch = index > 0 ? route.maneuverDistances[index] - route.maneuverDistances[index - 1] : distance

        let stage: AnnouncementStage?
        if distance <= t.now { stage = .now }
        else if distance <= t.prepare { stage = .prepare }
        else if distance <= t.early && stretch > t.early * 1.2 { stage = .early }
        else { stage = nil }
        guard let stage else { return nil }
        // Arrival itself is announced by the arrival detector, not by distance.
        if stage == .now && (m.kind == .arrive || m.kind == .arriveWaypoint) { return nil }

        let key = "\(route.id.uuidString)#\(index)#\(stage.rawValue)"
        guard !spoken.contains(key) else { return nil }
        // Never speak an earlier stage after a later one for the same maneuver.
        for later in [AnnouncementStage.prepare, .now] where later > stage {
            if spoken.contains("\(route.id.uuidString)#\(index)#\(later.rawValue)") { return nil }
        }
        spoken.insert(key)

        let text: String
        switch stage {
        case .now:
            // Chain the following maneuver if it comes right after (< 150 m).
            var following: Maneuver?
            if index + 1 < route.maneuvers.count {
                let gap = route.maneuverDistances[index + 1] - route.maneuverDistances[index]
                if gap < 150, route.maneuvers[index + 1].kind != .arrive { following = route.maneuvers[index + 1] }
            }
            text = formatter.spokenText(for: m, distance: nil, then: following)
        case .prepare, .early:
            text = formatter.spokenText(for: m, distance: distance)
        }
        return Announcement(key: key, text: text, language: formatter.language, createdAt: now)
    }

    /// One-off announcements (departure, arrival, reroute) deduplicated by key.
    public mutating func oneOff(key: String, text: String, language: AppLanguage, now: Date = Date()) -> Announcement? {
        guard !spoken.contains(key) else { return nil }
        spoken.insert(key)
        return Announcement(key: key, text: text, language: language, createdAt: now)
    }

    public mutating func reset() { spoken.removeAll() }
}
