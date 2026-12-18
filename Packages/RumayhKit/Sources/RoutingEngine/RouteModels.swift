import Foundation
import GeoCore
import AppCore

public enum TravelMode: String, Codable, Sendable, CaseIterable {
    case driving, walking
}

public struct Waypoint: Hashable, Codable, Sendable {
    public var coordinate: Coordinate
    public var name: String?
    public init(coordinate: Coordinate, name: String? = nil) {
        self.coordinate = coordinate
        self.name = name
    }
}

public struct RouteRequest: Hashable, Sendable {
    public var origin: Coordinate
    /// Current course in degrees, used so reroutes don't send the driver into a U-turn.
    public var originHeading: Double?
    /// One or more stops; the last element is the final destination.
    public var stops: [Waypoint]
    public var mode: TravelMode
    public var alternatives: Int
    public var language: AppLanguage

    public init(origin: Coordinate, originHeading: Double? = nil, stops: [Waypoint], mode: TravelMode,
                alternatives: Int = 2, language: AppLanguage) {
        self.origin = origin
        self.originHeading = originHeading
        self.stops = stops
        self.mode = mode
        self.alternatives = alternatives
        self.language = language
    }

    public var destination: Waypoint? { stops.last }
}

/// Provider-neutral maneuver vocabulary.
public enum ManeuverKind: String, Codable, Sendable {
    case depart, arrive, arriveWaypoint
    case continueStraight, becomes
    case slightRight, right, sharpRight, uTurnRight
    case slightLeft, left, sharpLeft, uTurnLeft
    case rampStraight, rampRight, rampLeft
    case exitRight, exitLeft
    case keepStraight, keepRight, keepLeft
    case merge, mergeRight, mergeLeft
    case roundaboutEnter, roundaboutExit
    case ferryEnter, ferryExit
    case other

    /// Coarse turn direction for arrow artwork.
    public var direction: TurnDirection {
        switch self {
        case .slightRight, .rampRight, .keepRight, .mergeRight: return .slightRight
        case .right, .exitRight: return .right
        case .sharpRight: return .sharpRight
        case .uTurnRight: return .uTurnRight
        case .slightLeft, .rampLeft, .keepLeft, .mergeLeft: return .slightLeft
        case .left, .exitLeft: return .left
        case .sharpLeft: return .sharpLeft
        case .uTurnLeft: return .uTurnLeft
        case .roundaboutEnter, .roundaboutExit: return .roundabout
        case .arrive, .arriveWaypoint: return .arrive
        default: return .straight
        }
    }
}

public enum TurnDirection: String, Codable, Sendable {
    case straight, slightRight, right, sharpRight, uTurnRight, slightLeft, left, sharpLeft, uTurnLeft, roundabout, arrive
}

public struct Maneuver: Hashable, Codable, Sendable {
    public var kind: ManeuverKind
    /// Names of the road taken after the maneuver.
    public var streetNames: [String]
    public var beginStreetNames: [String]
    /// Signed exit number, e.g. "7" (Riyadh ring-road exits are numbered).
    public var exitNumber: String?
    public var toward: [String]
    public var roundaboutExitCount: Int?
    /// Metres from this maneuver to the next.
    public var length: Double
    /// Provider's travel-time estimate for that stretch, seconds (no live traffic).
    public var duration: Double
    /// Index into the route's full geometry where this maneuver happens.
    public var shapeIndex: Int
    public var location: Coordinate
    /// Leg this maneuver belongs to.
    public var legIndex: Int
    public var bearingAfter: Double?
    /// Provider's own (English) instruction text, kept for diagnostics only.
    public var providerInstruction: String?

    public init(kind: ManeuverKind, streetNames: [String] = [], beginStreetNames: [String] = [], exitNumber: String? = nil,
                toward: [String] = [], roundaboutExitCount: Int? = nil, length: Double, duration: Double, shapeIndex: Int,
                location: Coordinate, legIndex: Int = 0, bearingAfter: Double? = nil, providerInstruction: String? = nil) {
        self.kind = kind
        self.streetNames = streetNames
        self.beginStreetNames = beginStreetNames
        self.exitNumber = exitNumber
        self.toward = toward
        self.roundaboutExitCount = roundaboutExitCount
        self.length = length
        self.duration = duration
        self.shapeIndex = shapeIndex
        self.location = location
        self.legIndex = legIndex
        self.bearingAfter = bearingAfter
        self.providerInstruction = providerInstruction
    }
}

public struct Route: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var geometry: Polyline
    public var maneuvers: [Maneuver]
    /// Metres (as reported by the provider).
    public var distance: Double
    /// Seconds, provider's static speed model (no live traffic).
    public var expectedTravelTime: Double
    public var mode: TravelMode
    public var stops: [Waypoint]
    public var hasTolls: Bool
    public var hasHighways: Bool
    public var hasFerry: Bool
    /// Most prominent street names, for "via King Fahd Rd" summaries.
    public var majorRoadNames: [String]
    public var provider: String

    /// Metres along `geometry` at which each maneuver occurs (parallel to `maneuvers`).
    public let maneuverDistances: [Double]

    public init(id: UUID = UUID(), geometry: Polyline, maneuvers: [Maneuver], distance: Double, expectedTravelTime: Double,
                mode: TravelMode, stops: [Waypoint], hasTolls: Bool = false, hasHighways: Bool = false, hasFerry: Bool = false,
                majorRoadNames: [String] = [], provider: String) {
        self.id = id
        self.geometry = geometry
        self.maneuvers = maneuvers
        self.distance = distance
        self.expectedTravelTime = expectedTravelTime
        self.mode = mode
        self.stops = stops
        self.hasTolls = hasTolls
        self.hasHighways = hasHighways
        self.hasFerry = hasFerry
        self.majorRoadNames = majorRoadNames
        self.provider = provider
        let lastIndex = max(0, geometry.coordinates.count - 1)
        self.maneuverDistances = maneuvers.map { m in
            geometry.cumulativeDistances.isEmpty ? 0 : geometry.cumulativeDistances[min(max(0, m.shapeIndex), lastIndex)]
        }
    }

    public static func == (a: Route, b: Route) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public enum RoutingError: Error, Equatable, Sendable {
    case noRoute(String)
    case invalidRequest(String)
    case offline
    case provider(String)
}

/// Any routing backend (Valhalla, GraphHopper, a commercial API…) implements this.
public protocol RoutingProvider: Sendable {
    var name: String { get }
    func routes(for request: RouteRequest) async throws -> [Route]
}
