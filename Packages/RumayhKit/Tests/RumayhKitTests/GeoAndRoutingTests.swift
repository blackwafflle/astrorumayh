import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GeoCore
@testable import RoutingEngine
@testable import Networking
import AppCore

final class GeoTests: XCTestCase {
    func testDistanceOfOneDegreeLatitude() {
        let d = Geo.distance(Coordinate(latitude: 24, longitude: 46), Coordinate(latitude: 25, longitude: 46))
        XCTAssertEqual(d, 111_195, accuracy: 50)
    }

    func testBearings() {
        let o = Coordinate(latitude: 24.7, longitude: 46.7)
        XCTAssertEqual(Geo.bearing(from: o, to: Coordinate(latitude: 24.8, longitude: 46.7)), 0, accuracy: 0.01)
        XCTAssertEqual(Geo.bearing(from: o, to: Coordinate(latitude: 24.7, longitude: 46.8)), 90, accuracy: 0.1)
        XCTAssertEqual(Geo.angleDifference(350, 10), 20)
        XCTAssertEqual(Geo.angleDifference(10, 350), -20)
    }

    func testDestinationRoundTrip() {
        let o = Coordinate(latitude: 24.7136, longitude: 46.6753)
        let p = Geo.destination(from: o, distance: 1234, bearing: 37)
        XCTAssertEqual(Geo.distance(o, p), 1234, accuracy: 0.5)
        XCTAssertEqual(Geo.bearing(from: o, to: p), 37, accuracy: 0.1)
    }

    func testPolylineCodecMatchesReferenceExample() throws {
        // Reference example from the encoded polyline algorithm documentation (precision 5).
        let coords = try PolylineCodec.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@", precision: 5)
        XCTAssertEqual(coords.count, 3)
        XCTAssertEqual(coords[0].latitude, 38.5, accuracy: 1e-6)
        XCTAssertEqual(coords[0].longitude, -120.2, accuracy: 1e-6)
        XCTAssertEqual(coords[2].latitude, 43.252, accuracy: 1e-6)
        XCTAssertEqual(coords[2].longitude, -126.453, accuracy: 1e-6)
        XCTAssertEqual(PolylineCodec.encode(coords, precision: 5), "_p~iF~ps|U_ulLnnqC_mqNvxq`@")
    }

    func testPolylineCodecPrecision6RoundTrip() throws {
        let coords = TestRoutes.lShapeCoordinates
        let decoded = try PolylineCodec.decode(PolylineCodec.encode(coords, precision: 6), precision: 6)
        XCTAssertEqual(decoded.count, coords.count)
        for (a, b) in zip(coords, decoded) { XCTAssertLessThan(Geo.distance(a, b), 0.2) }
        XCTAssertThrowsError(try PolylineCodec.decode("_p~iF~ps|U_", precision: 6))
    }

    func testProjectionOntoPolyline() {
        let line = Polyline(TestRoutes.lShapeCoordinates)
        // 20 m east of a point 500 m up the first leg.
        let onLine = Geo.destination(from: TestRoutes.start, distance: 500, bearing: 0)
        let off = Geo.destination(from: onLine, distance: 20, bearing: 90)
        let p = line.project(off)!
        XCTAssertEqual(p.distanceAlong, 500, accuracy: 2)
        XCTAssertEqual(p.distanceFromLine, 20, accuracy: 1)
        XCTAssertEqual(p.segmentBearing, 0, accuracy: 0.5)
    }

    func testCoordinateAtDistanceAndSlice() {
        let line = Polyline(TestRoutes.lShapeCoordinates)
        let mid = line.coordinate(atDistance: line.cumulativeDistances[10])!
        XCTAssertLessThan(Geo.distance(mid, TestRoutes.corner), 0.5)
        let s = line.slice(from: 100, to: 300)
        XCTAssertEqual(s.length, 200, accuracy: 1)
    }
}

final class ValhallaTests: XCTestCase {
    func testRequestBody() throws {
        let req = RouteRequest(origin: TestRoutes.start, originHeading: 271.6, stops: [Waypoint(coordinate: TestRoutes.end)],
                               mode: .driving, alternatives: 2, language: .arabic)
        let body = ValhallaRoutingProvider.body(for: req)
        XCTAssertEqual(body["costing"] as? String, "auto")
        XCTAssertEqual(body["units"] as? String, "kilometers")
        XCTAssertEqual(body["alternates"] as? Int, 2)
        let locs = body["locations"] as! [[String: Any]]
        XCTAssertEqual(locs.count, 2)
        XCTAssertEqual(locs[0]["heading"] as? Int, 272)
        let walk = ValhallaRoutingProvider.body(for: RouteRequest(origin: TestRoutes.start, originHeading: 10,
                                                                  stops: [Waypoint(coordinate: TestRoutes.corner), Waypoint(coordinate: TestRoutes.end)],
                                                                  mode: .walking, language: .english))
        XCTAssertEqual(walk["costing"] as? String, "pedestrian")
        XCTAssertNil(walk["alternates"], "Valhalla only supports alternates for two locations")
        XCTAssertNil((walk["locations"] as! [[String: Any]])[0]["heading"])
    }

    func testParsesSyntheticResponseWithAlternates() async throws {
        let data = TestRoutes.valhallaJSON(legs: [TestRoutes.lShapeCoordinates], alternates: 1)
        let http = MockHTTPClient(response: HTTPResponse(statusCode: 200, body: data))
        let provider = ValhallaRoutingProvider(baseURL: URL(string: "https://routing.example.com")!, apiKey: "k", http: http)
        let routes = try await provider.routes(for: RouteRequest(origin: TestRoutes.start, stops: [Waypoint(coordinate: TestRoutes.end)],
                                                                 mode: .driving, language: .english))
        XCTAssertEqual(routes.count, 2)
        let r = routes[0]
        XCTAssertEqual(r.geometry.coordinates.count, TestRoutes.lShapeCoordinates.count)
        XCTAssertEqual(r.maneuvers.map(\.kind), [.depart, .roundaboutEnter, .arrive])
        XCTAssertEqual(r.maneuvers[1].roundaboutExitCount, 2)
        XCTAssertEqual(r.maneuvers[1].exitNumber, "7")
        XCTAssertTrue(r.hasHighways)
        XCTAssertEqual(r.distance, r.geometry.length, accuracy: 1)
        XCTAssertEqual(http.requests.first?.httpMethod, "POST")
        XCTAssertTrue(http.requests.first?.url?.absoluteString.contains("api_key=k") ?? false)
    }

    func testMultiLegIndicesAreOffsetAndWaypointArrivalIsDistinct() throws {
        let leg1 = TestRoutes.densified(TestRoutes.start, TestRoutes.corner, steps: 10)
        let leg2 = TestRoutes.densified(TestRoutes.corner, TestRoutes.end, steps: 10)
        let data = TestRoutes.valhallaJSON(legs: [leg1, leg2])
        let request = RouteRequest(origin: TestRoutes.start, stops: [Waypoint(coordinate: TestRoutes.corner), Waypoint(coordinate: TestRoutes.end)],
                                   mode: .driving, language: .english)
        let route = try ValhallaRoutingProvider.parse(data, request: request)[0]
        XCTAssertEqual(route.geometry.coordinates.count, 21, "shared junction vertex is not duplicated")
        XCTAssertEqual(route.maneuvers.map(\.kind), [.depart, .roundaboutEnter, .arriveWaypoint, .roundaboutEnter, .arrive])
        XCTAssertEqual(route.maneuvers[3].shapeIndex, 10 + 5)
        XCTAssertEqual(route.maneuvers.last?.shapeIndex, 20)
        XCTAssertEqual(route.maneuvers[3].legIndex, 1)
    }

    func testErrorMapping() async {
        let errBody = Data(#"{"error_code":442,"error":"No path could be found for input","status_code":400,"status":"Bad Request"}"#.utf8)
        let http = MockHTTPClient(response: HTTPResponse(statusCode: 400, body: errBody))
        let provider = ValhallaRoutingProvider(baseURL: URL(string: "https://routing.example.com")!, apiKey: nil, http: http)
        let req = RouteRequest(origin: TestRoutes.start, stops: [Waypoint(coordinate: TestRoutes.end)], mode: .driving, language: .english)
        do { _ = try await provider.routes(for: req); XCTFail("expected error") }
        catch { XCTAssertEqual(error as? RoutingError, .noRoute("No path could be found for input")) }

        http.error = NetworkError.offline
        do { _ = try await provider.routes(for: req); XCTFail("expected error") }
        catch { XCTAssertEqual(error as? RoutingError, .offline) }
    }

    func testManeuverTypeTable() {
        XCTAssertEqual(ValhallaRoutingProvider.kind(for: 10), .right)
        XCTAssertEqual(ValhallaRoutingProvider.kind(for: 15), .left)
        XCTAssertEqual(ValhallaRoutingProvider.kind(for: 20), .exitRight)
        XCTAssertEqual(ValhallaRoutingProvider.kind(for: 26), .roundaboutEnter)
        XCTAssertEqual(ValhallaRoutingProvider.kind(for: 38), .mergeLeft)
        XCTAssertEqual(ValhallaRoutingProvider.kind(for: 99), .other)
    }
}
