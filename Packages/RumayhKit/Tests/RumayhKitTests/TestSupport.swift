import Foundation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GeoCore
@testable import RoutingEngine
@testable import Networking
import VoiceGuidance
import AppCore

/// SYNTHETIC test geometry near Olaya, Riyadh — hand-made coordinates, NOT routing output.
/// North 1.1 km along a meridian, then a right turn and 1.0 km east.
enum TestRoutes {
    static let start = Coordinate(latitude: 24.6900, longitude: 46.6850)
    static let corner = Coordinate(latitude: 24.7000, longitude: 46.6850)
    static let end = Coordinate(latitude: 24.7000, longitude: 46.6950)

    static func densified(_ a: Coordinate, _ b: Coordinate, steps: Int) -> [Coordinate] {
        (0...steps).map { Geo.interpolate(a, b, fraction: Double($0) / Double(steps)) }
    }

    static var lShapeCoordinates: [Coordinate] {
        densified(start, corner, steps: 10) + densified(corner, end, steps: 10).dropFirst()
    }

    static func lShape(mode: TravelMode = .driving) -> Route {
        let coords = lShapeCoordinates
        let line = Polyline(coords)
        let leg1 = line.cumulativeDistances[10]
        let leg2 = line.length - leg1
        let maneuvers = [
            Maneuver(kind: .depart, streetNames: ["Olaya Street", "شارع العليا"], length: leg1, duration: leg1 / 12, shapeIndex: 0, location: start),
            Maneuver(kind: .right, streetNames: ["King Fahd Road", "طريق الملك فهد"], length: leg2, duration: leg2 / 15, shapeIndex: 10, location: corner),
            Maneuver(kind: .arrive, length: 0, duration: 0, shapeIndex: coords.count - 1, location: end),
        ]
        return Route(geometry: line, maneuvers: maneuvers, distance: line.length, expectedTravelTime: leg1 / 12 + leg2 / 15,
                     mode: mode, stops: [Waypoint(coordinate: end, name: "Test destination")], provider: "test")
    }

    /// A SYNTHETIC response in Valhalla's documented /route JSON shape, built in code.
    static func valhallaJSON(legs: [[Coordinate]], alternates: Int = 0) -> Data {
        var body: [String: Any] = ["trip": trip(legs, scale: 1)]
        if alternates > 0 {
            let alts: [[String: Any]] = (0..<alternates).map { _ in ["trip": trip(legs, scale: 1.2)] }
            body["alternates"] = alts
        }
        return try! JSONSerialization.data(withJSONObject: body)
    }

    private static func trip(_ legs: [[Coordinate]], scale: Double) -> [String: Any] {
        var legObjects: [[String: Any]] = []
        var totalKm = 0.0
        for leg in legs {
            let km: Double = Polyline(leg).length / 1000 * scale
            totalKm += km
            let mid = leg.count / 2
            let lastIndex = leg.count - 1
            var depart: [String: Any] = ["type": 1, "instruction": "Drive north.", "time": 60.0, "length": km / 2]
            depart["street_names"] = ["Olaya Street"]
            depart["begin_shape_index"] = 0
            depart["end_shape_index"] = mid
            let sign: [String: Any] = ["exit_number_elements": [["text": "7"]], "exit_toward_elements": [["text": "Exit 7"]]]
            var roundabout: [String: Any] = ["type": 26, "instruction": "Enter the roundabout.", "time": 50.0, "length": km / 2]
            roundabout["street_names"] = ["Takhassusi Street"]
            roundabout["roundabout_exit_count"] = 2
            roundabout["begin_shape_index"] = mid
            roundabout["end_shape_index"] = lastIndex
            roundabout["sign"] = sign
            roundabout["highway"] = true
            var arrive: [String: Any] = ["type": 4, "instruction": "Arrive.", "time": 0.0, "length": 0.0]
            arrive["begin_shape_index"] = lastIndex
            arrive["end_shape_index"] = lastIndex
            let maneuvers: [[String: Any]] = [depart, roundabout, arrive]
            let legObject: [String: Any] = ["shape": PolylineCodec.encode(leg, precision: 6), "maneuvers": maneuvers]
            legObjects.append(legObject)
        }
        let summary: [String: Any] = ["length": totalKm, "time": 110.0 * Double(legs.count), "has_toll": false]
        return ["legs": legObjects, "summary": summary, "units": "kilometers", "status": 0, "language": "en-US"]
    }
}

final class MockHTTPClient: HTTPClient, @unchecked Sendable {
    var response: HTTPResponse
    var error: Error?
    private(set) var requests: [URLRequest] = []
    init(response: HTTPResponse) { self.response = response }
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        requests.append(request)
        if let error { throw error }
        return response
    }
}

final class MockRouting: RoutingProvider, @unchecked Sendable {
    let name = "mock"
    var routesToReturn: [Route]
    var error: Error?
    var delayNanoseconds: UInt64 = 20_000_000
    private(set) var calls: [RouteRequest] = []
    init(routes: [Route]) { self.routesToReturn = routes }
    func routes(for request: RouteRequest) async throws -> [Route] {
        calls.append(request)
        try? await Task.sleep(nanoseconds: delayNanoseconds)
        if let error { throw error }
        // Fresh IDs each call, like a real provider.
        return routesToReturn.map { r in
            Route(geometry: r.geometry, maneuvers: r.maneuvers, distance: r.distance, expectedTravelTime: r.expectedTravelTime,
                  mode: request.mode, stops: request.stops, provider: "mock")
        }
    }
}

@MainActor
final class MockSynth: SpeechSynthesizing {
    var isSpeaking = false
    var spoken: [String] = []
    func speak(_ text: String, language: AppLanguage) { spoken.append(text) }
    func stopSpeaking() {}
}

extension XCTestCase {
    @MainActor
    func waitUntil(timeout: TimeInterval = 2, _ condition: @escaping @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
    }
}
