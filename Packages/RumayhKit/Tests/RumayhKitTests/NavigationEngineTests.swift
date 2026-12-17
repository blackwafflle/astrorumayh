import XCTest
@testable import GeoCore
@testable import RoutingEngine
@testable import LocationEngine
@testable import NavigationEngine
import AppCore

final class RouteProgressTests: XCTestCase {
    func sample(_ c: Coordinate, course: Double? = 0, speed: Double = 12, t: TimeInterval, accuracy: Double = 5) -> LocationSample {
        LocationSample(coordinate: c, horizontalAccuracy: accuracy, course: course, speed: speed, timestamp: Date(timeIntervalSince1970: t))
    }

    func testProgressAdvancesAndManeuverIndexChangesAfterTurn() {
        let route = TestRoutes.lShape()
        var tracker = RouteProgressTracker(route: route)
        let p1 = tracker.update(with: sample(Geo.destination(from: TestRoutes.start, distance: 300, bearing: 0), t: 0))
        XCTAssertEqual(p1.nextManeuverIndex, 1)
        XCTAssertEqual(p1.distanceAlong, 300, accuracy: 2)
        XCTAssertEqual(p1.distanceToNextManeuver, route.maneuverDistances[1] - 300, accuracy: 2)
        XCTAssertTrue(p1.isSnapped)

        let afterTurn = Geo.destination(from: TestRoutes.corner, distance: 200, bearing: 90)
        let p2 = tracker.update(with: sample(afterTurn, course: 90, t: 100))
        XCTAssertEqual(p2.nextManeuverIndex, 2)
        XCTAssertLessThan(p2.distanceRemaining, p1.distanceRemaining)
        XCTAssertLessThan(p2.timeRemaining, p1.timeRemaining)
        XCTAssertGreaterThan(p2.timeRemaining, 0)
    }

    func testSnapsNearbyFixAndRefusesOppositeHeading() {
        let route = TestRoutes.lShape()
        var tracker = RouteProgressTracker(route: route)
        let onRoad = Geo.destination(from: TestRoutes.start, distance: 400, bearing: 0)
        let p = tracker.update(with: sample(Geo.destination(from: onRoad, distance: 8, bearing: 90), t: 0))
        XCTAssertTrue(p.isSnapped)
        XCTAssertLessThan(Geo.distance(p.displayCoordinate, onRoad), 2)
        var t2 = RouteProgressTracker(route: route)
        let opposite = t2.update(with: sample(Geo.destination(from: onRoad, distance: 8, bearing: 90), course: 180, t: 0))
        XCTAssertFalse(opposite.isSnapped, "a car driving the wrong way is not snapped")
    }

    func testOffRouteNeedsPersistence() {
        let route = TestRoutes.lShape()
        var tracker = RouteProgressTracker(route: route)
        var detector = OffRouteDetector()
        let base = Geo.destination(from: TestRoutes.start, distance: 500, bearing: 0)
        // One noisy fix 80 m off, then back on route: never off-route.
        let noisy = sample(Geo.destination(from: base, distance: 80, bearing: 90), t: 0)
        XCTAssertEqual(detector.evaluate(progress: tracker.update(with: noisy), sample: noisy, mode: .driving, routeBearing: 0), .uncertain)
        let back = sample(base, t: 1)
        XCTAssertEqual(detector.evaluate(progress: tracker.update(with: back), sample: back, mode: .driving, routeBearing: 0), .onRoute)
        // Sustained 120 m off for 4 s → off-route.
        var verdict = OffRouteDetector.Verdict.onRoute
        for i in 0..<5 {
            let s = sample(Geo.destination(from: base, distance: 120, bearing: 90), course: 90, t: 2 + Double(i))
            verdict = detector.evaluate(progress: tracker.update(with: s), sample: s, mode: .driving, routeBearing: 0)
        }
        XCTAssertEqual(verdict, .offRoute)
    }

    func testNoDecisionOnUnusableGPS() {
        let route = TestRoutes.lShape()
        var tracker = RouteProgressTracker(route: route)
        var detector = OffRouteDetector()
        for i in 0..<6 {
            let s = sample(Geo.destination(from: TestRoutes.start, distance: 400, bearing: 90), t: Double(i), accuracy: 150)
            XCTAssertEqual(detector.evaluate(progress: tracker.update(with: s), sample: s, mode: .driving, routeBearing: 0), .uncertain)
        }
    }

    func testArrival() {
        let route = TestRoutes.lShape()
        var tracker = RouteProgressTracker(route: route)
        let near = Geo.destination(from: TestRoutes.end, distance: 12, bearing: 270)
        let s = sample(near, course: 90, speed: 3, t: 0)
        XCTAssertTrue(ArrivalDetector().hasArrived(progress: tracker.update(with: s), sample: s, destination: TestRoutes.end, mode: .driving))
    }

    func testLocationFilterRejectsJumpsAndBadAccuracy() {
        var f = LocationFilter()
        XCTAssertNotNil(f.accept(sample(TestRoutes.start, t: 0)))
        XCTAssertNil(f.accept(sample(Geo.destination(from: TestRoutes.start, distance: 5000, bearing: 0), t: 1)), "5 km in 1 s")
        XCTAssertNil(f.accept(sample(TestRoutes.start, t: 2, accuracy: 500)))
        XCTAssertNil(f.accept(sample(TestRoutes.start, t: -1)), "out of order")
    }
}

final class AnnouncementTests: XCTestCase {
    func testStagesFireOnceAndInOrder() {
        let route = TestRoutes.lShape()
        var tracker = RouteProgressTracker(route: route)
        var planner = AnnouncementPlanner()
        let formatter = InstructionFormatter(language: .english)
        var keys: [String] = []
        var texts: [String] = []
        // Drive the first leg in 10 m steps at 15 m/s.
        var d = 0.0
        var t = 0.0
        while d < route.maneuverDistances[1] + 20 {
            let c = route.geometry.coordinate(atDistance: d)!
            let p = tracker.update(with: LocationSample(coordinate: c, horizontalAccuracy: 5, course: 0, speed: 15, timestamp: Date(timeIntervalSince1970: t)))
            if let a = planner.plan(route: route, progress: p, speed: 15, formatter: formatter) { keys.append(a.key); texts.append(a.text) }
            d += 10; t += 0.7
        }
        XCTAssertEqual(Set(keys).count, keys.count, "no duplicate announcements")
        XCTAssertEqual(keys.map { Int($0.split(separator: "#").last!)! }, [0, 1, 2], "early → prepare → now")
        XCTAssertTrue(texts[1].hasPrefix("In "), texts[1])
        XCTAssertTrue(texts[2].contains("Turn right"), texts[2])
        XCTAssertTrue(texts[2].contains("King Fahd Road"))
    }

    func testThresholdsScaleWithSpeed() {
        let slow = AnnouncementPlanner.thresholds(speed: 8, mode: .driving, isHighway: false)
        let fast = AnnouncementPlanner.thresholds(speed: 33, mode: .driving, isHighway: true)
        XCTAssertGreaterThan(fast.prepare, slow.prepare)
        XCTAssertGreaterThan(fast.early, slow.early)
        XCTAssertLessThan(slow.now, slow.prepare)
    }
}

final class InstructionFormatterTests: XCTestCase {
    let right = Maneuver(kind: .right, streetNames: ["Olaya Street", "شارع العليا"], length: 100, duration: 10, shapeIndex: 1, location: TestRoutes.corner)

    func testEnglish() {
        let f = InstructionFormatter(language: .english)
        XCTAssertEqual(f.bannerText(for: right), "Turn right onto Olaya Street")
        XCTAssertEqual(f.spokenText(for: right, distance: 400), "In 400 meters, turn right onto Olaya Street")
        let rb = Maneuver(kind: .roundaboutEnter, streetNames: [], roundaboutExitCount: 3, length: 1, duration: 1, shapeIndex: 0, location: TestRoutes.start)
        XCTAssertEqual(f.bannerText(for: rb), "At the roundabout, take the 3rd exit")
        let exit = Maneuver(kind: .exitRight, exitNumber: "9", toward: ["Al Khaleej"], length: 1, duration: 1, shapeIndex: 0, location: TestRoutes.start)
        XCTAssertEqual(f.bannerText(for: exit), "Take exit 9 on the right toward Al Khaleej")
    }

    func testArabic() {
        let f = InstructionFormatter(language: .arabic)
        XCTAssertEqual(f.bannerText(for: right), "انعطف يميناً إلى شارع العليا")
        XCTAssertEqual(f.spokenText(for: right, distance: 400), "بعد 400 متر، انعطف يميناً إلى شارع العليا")
        let rb = Maneuver(kind: .roundaboutEnter, roundaboutExitCount: 2, length: 1, duration: 1, shapeIndex: 0, location: TestRoutes.start)
        XCTAssertEqual(f.bannerText(for: rb), "عند الدوار، اسلك المخرج الثاني")
    }

    func testEnglishVoiceDropsArabicOnlyStreetNames() {
        let m = Maneuver(kind: .left, streetNames: ["طريق الملك فهد"], length: 1, duration: 1, shapeIndex: 0, location: TestRoutes.start)
        let f = InstructionFormatter(language: .english)
        XCTAssertEqual(f.spokenText(for: m, distance: nil), "Turn left")
        XCTAssertEqual(f.bannerText(for: m), "Turn left onto طريق الملك فهد", "display keeps the real name")
    }

    func testVariantsForCarPlay() {
        let v = InstructionFormatter(language: .english).variants(for: right)
        XCTAssertEqual(v.first, "Turn right onto Olaya Street")
        XCTAssertTrue(v.contains("Turn right"))
    }
}

final class FormattingTests: XCTestCase {
    func testDistanceRounding() {
        let en = DistanceFormatting(language: .english)
        XCTAssertEqual(en.short(37), "40 m")
        XCTAssertEqual(en.short(437), "450 m")
        XCTAssertEqual(en.short(990), "1 km")
        XCTAssertEqual(en.short(2_460), "2.5 km")
        XCTAssertEqual(en.short(12_600), "13 km")
        XCTAssertEqual(en.spoken(2_460), "2.5 kilometers")
        let ar = DistanceFormatting(language: .arabic)
        XCTAssertEqual(ar.short(437), "٤٥٠ م")
        XCTAssertEqual(ar.short(2_460), "٢٫٥ كم")
        XCTAssertEqual(ar.spoken(437), "450 متر")
    }

    func testDuration() {
        XCTAssertEqual(DistanceFormatting(language: .english).duration(65 * 60), "1 h 05 min")
        XCTAssertEqual(DistanceFormatting(language: .english).duration(420), "7 min")
        XCTAssertEqual(DistanceFormatting(language: .arabic).duration(420), "٧ د")
    }

    func testStringTablesAreComplete() {
        XCTAssertTrue(Strings.hasCompleteTable(for: .english))
        XCTAssertTrue(Strings.hasCompleteTable(for: .arabic))
    }

    func testLanguageResolution() {
        XCTAssertEqual(AppLanguage.resolve(preferred: ["ar-SA", "en-US"]), .arabic)
        XCTAssertEqual(AppLanguage.resolve(preferred: ["fr-FR", "en-GB"]), .english)
        XCTAssertEqual(LanguagePreference.arabic.resolved(systemPreferred: ["en-US"]), .arabic)
        XCTAssertEqual(Numerals.asciiDigits("طريق ١٢٣"), "طريق 123")
    }

    func testConfigurationParsing() throws {
        let info: [String: Any] = [
            "RMAppEnvironment": "production", "RMRoutingHost": "valhalla.example.com", "RMGeocoderKind": "pelias",
            "RMGeocoderHost": "api.example.com", "RMTilesURL": "tiles.example.com/planet",
            "RMGlyphsURL": "fonts.example.com/{fontstack}/{range}.pbf", "RMSimulatedGPSAllowed": "YES", "RMRoutingAPIKey": "$(ROUTING_API_KEY)",
        ]
        let c = try AppConfiguration.from(infoDictionary: info)
        XCTAssertEqual(c.routingBaseURL.absoluteString, "https://valhalla.example.com")
        XCTAssertNil(c.routingAPIKey, "unexpanded build settings are treated as absent")
        XCTAssertFalse(c.simulatedLocationAllowed, "simulation can never be enabled in production")
        XCTAssertEqual(c.geocoderKind, .pelias)
        XCTAssertThrowsError(try AppConfiguration.from(infoDictionary: [:]))
    }
}
