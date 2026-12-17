import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import GeoCore
import Networking
import AppCore

/// Valhalla `/route` client (https://valhalla.github.io/valhalla/api/turn-by-turn/api-reference/).
///
/// Chosen as the default engine (see docs/ARCHITECTURE.md §Routing) because it returns rich
/// maneuver data (exit signs, roundabout exit counts, street names), supports multi-stop,
/// alternates, heading-aware origins and pedestrian costing, and can be self-hosted from the
/// Geofabrik GCC-states extract. Instruction *text* is generated on-device (NavigationEngine)
/// because Valhalla does not ship an Arabic narrative locale.
public struct ValhallaRoutingProvider: RoutingProvider {
    public let name = "valhalla"
    private let baseURL: URL
    private let apiKey: String?
    private let http: HTTPClient

    public init(baseURL: URL, apiKey: String?, http: HTTPClient) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.http = http
    }

    public func routes(for request: RouteRequest) async throws -> [Route] {
        guard !request.stops.isEmpty else { throw RoutingError.invalidRequest("No destination") }
        let urlRequest = try makeURLRequest(for: request)
        let response: HTTPResponse
        do {
            response = try await http.send(urlRequest)
        } catch let e as NetworkError where e.isConnectivityProblem {
            throw RoutingError.offline
        }
        if !(200..<300).contains(response.statusCode) {
            if let err = try? JSONDecoder().decode(ValhallaDTO.ErrorBody.self, from: response.body) {
                // 4xx "No path could be found" / "No suitable edges near location" → noRoute
                if (400..<500).contains(response.statusCode) { throw RoutingError.noRoute(err.error ?? "No route") }
                throw RoutingError.provider(err.error ?? "HTTP \(response.statusCode)")
            }
            throw RoutingError.provider("HTTP \(response.statusCode)")
        }
        return try Self.parse(response.body, request: request)
    }

    func makeURLRequest(for request: RouteRequest) throws -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent("route"), resolvingAgainstBaseURL: false)!
        if let apiKey { components.queryItems = [URLQueryItem(name: "api_key", value: apiKey)] }
        var req = URLRequest(url: components.url!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: Self.body(for: request), options: [.sortedKeys])
        return req
    }

    static func body(for request: RouteRequest) -> [String: Any] {
        var locations: [[String: Any]] = []
        var origin: [String: Any] = ["lat": request.origin.latitude, "lon": request.origin.longitude, "type": "break"]
        if let heading = request.originHeading, request.mode == .driving {
            origin["heading"] = Int(Geo.normalizeBearing(heading).rounded()) % 360
            origin["heading_tolerance"] = 45
        }
        locations.append(origin)
        for stop in request.stops {
            locations.append(["lat": stop.coordinate.latitude, "lon": stop.coordinate.longitude, "type": "break"])
        }
        var body: [String: Any] = [
            "locations": locations,
            "costing": request.mode == .driving ? "auto" : "pedestrian",
            "units": "kilometers",
            "directions_type": "maneuvers",
            // English narrative is only used for diagnostics; user-facing text is built on-device.
            "language": "en-US",
        ]
        // Valhalla only computes alternates for 2-location requests.
        if request.alternatives > 0 && request.stops.count == 1 { body["alternates"] = request.alternatives }
        return body
    }

    // MARK: Parsing

    static func parse(_ data: Data, request: RouteRequest) throws -> [Route] {
        let decoded: ValhallaDTO.Response
        do { decoded = try JSONDecoder().decode(ValhallaDTO.Response.self, from: data) }
        catch { throw RoutingError.provider("Unreadable routing response: \(error)") }
        var trips = [decoded.trip]
        trips.append(contentsOf: (decoded.alternates ?? []).map(\.trip))
        let routes = try trips.map { try route(from: $0, request: request) }
        guard !routes.isEmpty else { throw RoutingError.noRoute("Empty response") }
        return routes
    }

    static func route(from trip: ValhallaDTO.Trip, request: RouteRequest) throws -> Route {
        guard trip.status == nil || trip.status == 0 else { throw RoutingError.noRoute(trip.statusMessage ?? "Status \(trip.status!)") }
        let unitFactor = (trip.units ?? "kilometers").hasPrefix("mi") ? 1609.344 : 1000
        var coordinates: [Coordinate] = []
        var maneuvers: [Maneuver] = []
        var hasTolls = false, hasHighways = false, hasFerry = false
        var roadLengths: [String: Double] = [:]

        for (legIndex, leg) in trip.legs.enumerated() {
            let legCoords = try PolylineCodec.decode(leg.shape, precision: 6)
            // Consecutive legs share their junction point; drop the duplicate so indices stay contiguous.
            let dropFirst = !coordinates.isEmpty && legCoords.first == coordinates.last
            let offset = coordinates.count - (dropFirst ? 1 : 0)
            coordinates.append(contentsOf: dropFirst ? Array(legCoords.dropFirst()) : legCoords)
            let isLastLeg = legIndex == trip.legs.count - 1

            for m in leg.maneuvers {
                let idx = min(max(0, m.beginShapeIndex), max(0, legCoords.count - 1))
                var kind = kind(for: m.type)
                if !isLastLeg, kind == .arrive { kind = .arriveWaypoint }
                // Skip the synthetic "depart" of every leg after the first: driving straight through a waypoint.
                if legIndex > 0, kind == .depart { continue }
                hasTolls = hasTolls || (m.toll ?? false)
                hasHighways = hasHighways || (m.highway ?? false)
                hasFerry = hasFerry || kind == .ferryEnter
                let length = (m.length ?? 0) * unitFactor
                for n in m.streetNames ?? [] { roadLengths[n, default: 0] += length }
                maneuvers.append(Maneuver(
                    kind: kind,
                    streetNames: m.streetNames ?? [],
                    beginStreetNames: m.beginStreetNames ?? [],
                    exitNumber: m.sign?.exitNumberElements?.first?.text,
                    toward: (m.sign?.exitTowardElements ?? []).map(\.text) + (m.sign?.exitBranchElements ?? []).map(\.text),
                    roundaboutExitCount: m.roundaboutExitCount,
                    length: length,
                    duration: m.time ?? 0,
                    shapeIndex: offset + idx,
                    location: legCoords.isEmpty ? request.origin : legCoords[idx],
                    legIndex: legIndex,
                    bearingAfter: m.bearingAfter,
                    providerInstruction: m.instruction
                ))
            }
        }
        guard coordinates.count >= 2 else { throw RoutingError.noRoute("Route geometry is empty") }
        let majorRoads = roadLengths.sorted { $0.value > $1.value }.prefix(2).map(\.key)
        return Route(
            geometry: Polyline(coordinates),
            maneuvers: maneuvers,
            distance: (trip.summary?.length ?? 0) * unitFactor,
            expectedTravelTime: trip.summary?.time ?? maneuvers.reduce(0) { $0 + $1.duration },
            mode: request.mode,
            stops: request.stops,
            hasTolls: hasTolls || (trip.summary?.hasToll ?? false),
            hasHighways: hasHighways || (trip.summary?.hasHighway ?? false),
            hasFerry: hasFerry || (trip.summary?.hasFerry ?? false),
            majorRoadNames: majorRoads,
            provider: "valhalla"
        )
    }

    /// Valhalla maneuver type codes (valhalla/proto/directions.proto, `TripDirections.Maneuver.Type`).
    static func kind(for type: Int) -> ManeuverKind {
        switch type {
        case 1, 2, 3: return .depart
        case 4, 5, 6: return .arrive
        case 7: return .becomes
        case 8: return .continueStraight
        case 9: return .slightRight
        case 10: return .right
        case 11: return .sharpRight
        case 12: return .uTurnRight
        case 13: return .uTurnLeft
        case 14: return .sharpLeft
        case 15: return .left
        case 16: return .slightLeft
        case 17: return .rampStraight
        case 18: return .rampRight
        case 19: return .rampLeft
        case 20: return .exitRight
        case 21: return .exitLeft
        case 22: return .keepStraight
        case 23: return .keepRight
        case 24: return .keepLeft
        case 25: return .merge
        case 26: return .roundaboutEnter
        case 27: return .roundaboutExit
        case 28: return .ferryEnter
        case 29: return .ferryExit
        case 37: return .mergeRight
        case 38: return .mergeLeft
        default: return .other
        }
    }
}

/// Wire format of Valhalla's JSON response (only the fields we use).
enum ValhallaDTO {
    struct ErrorBody: Decodable {
        var error: String?
        var errorCode: Int?
        enum CodingKeys: String, CodingKey { case error, errorCode = "error_code" }
    }

    struct Response: Decodable {
        var trip: Trip
        var alternates: [Alternate]?
    }

    struct Alternate: Decodable { var trip: Trip }

    struct Trip: Decodable {
        var legs: [Leg]
        var summary: Summary?
        var units: String?
        var status: Int?
        var statusMessage: String?
        enum CodingKeys: String, CodingKey { case legs, summary, units, status, statusMessage = "status_message" }
    }

    struct Summary: Decodable {
        var length: Double?
        var time: Double?
        var hasToll: Bool?
        var hasHighway: Bool?
        var hasFerry: Bool?
        enum CodingKeys: String, CodingKey {
            case length, time, hasToll = "has_toll", hasHighway = "has_highway", hasFerry = "has_ferry"
        }
    }

    struct Leg: Decodable {
        var maneuvers: [ManeuverDTO]
        var shape: String
    }

    struct SignElement: Decodable { var text: String }

    struct Sign: Decodable {
        var exitNumberElements: [SignElement]?
        var exitBranchElements: [SignElement]?
        var exitTowardElements: [SignElement]?
        var exitNameElements: [SignElement]?
        enum CodingKeys: String, CodingKey {
            case exitNumberElements = "exit_number_elements", exitBranchElements = "exit_branch_elements"
            case exitTowardElements = "exit_toward_elements", exitNameElements = "exit_name_elements"
        }
    }

    struct ManeuverDTO: Decodable {
        var type: Int
        var instruction: String?
        var streetNames: [String]?
        var beginStreetNames: [String]?
        var time: Double?
        var length: Double?
        var beginShapeIndex: Int
        var endShapeIndex: Int?
        var roundaboutExitCount: Int?
        var toll: Bool?
        var highway: Bool?
        var sign: Sign?
        var bearingAfter: Double?
        enum CodingKeys: String, CodingKey {
            case type, instruction, time, length, toll, highway, sign
            case streetNames = "street_names", beginStreetNames = "begin_street_names"
            case beginShapeIndex = "begin_shape_index", endShapeIndex = "end_shape_index"
            case roundaboutExitCount = "roundabout_exit_count", bearingAfter = "bearing_after"
        }
    }
}
