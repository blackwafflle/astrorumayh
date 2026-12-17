import XCTest
@testable import GeoCore
@testable import RoutingEngine
@testable import LocationEngine
@testable import NavigationEngine
@testable import SharedNavigationState
@testable import VoiceGuidance
@testable import Persistence
@testable import SearchEngine
@testable import MapStyle
@testable import IconSystem
import Privacy
import AppCore

@MainActor
final class NavigationStoreTests: XCTestCase {
    func makeStore(routing: MockRouting, synth: MockSynth? = nil) -> (NavigationStore, SimulatedLocationProvider, VoiceGuidanceCoordinator) {
        let synth = synth ?? MockSynth()
        let sim = SimulatedLocationProvider(start: TestRoutes.start, speed: 20, tickInterval: 1)
        sim.drivesItself = false
        let voice = VoiceGuidanceCoordinator(synthesizer: synth)
        voice.keepsLog = true
        let store = NavigationStore(routing: routing, location: sim, voice: voice, places: PlaceStore(fileURL: nil), language: .english)
        return (store, sim, voice)
    }

    func testConcurrentPreviewRequestsFromTwoScreensAreCoalesced() async {
        let routing = MockRouting(routes: [TestRoutes.lShape()])
        let (store, sim, _) = makeStore(routing: routing)
        sim.emitTick(now: Date(timeIntervalSince1970: 0))
        let dest = [Waypoint(coordinate: TestRoutes.end, name: "KAFD")]
        store.previewRoutes(to: dest, mode: .driving) // iPhone
        store.previewRoutes(to: dest, mode: .driving) // CarPlay, same intent
        await waitUntil { !store.snapshot.isRequestingRoutes }
        XCTAssertEqual(routing.calls.count, 1)
        XCTAssertEqual(store.snapshot.phase, .previewing)
        XCTAssertEqual(store.snapshot.candidateRoutes.count, 1)
    }

    func testPreviewWithoutLocationReportsIssue() {
        let (store, _, _) = makeStore(routing: MockRouting(routes: [TestRoutes.lShape()]))
        store.previewRoutes(to: [Waypoint(coordinate: TestRoutes.end)], mode: .driving)
        XCTAssertEqual(store.snapshot.lastError, .locationUnavailable)
    }

    func testFullSimulatedDriveArrivesAndSpeaksEachPromptOnce() async {
        let routing = MockRouting(routes: [TestRoutes.lShape()])
        let synth = MockSynth()
        let (store, sim, voice) = makeStore(routing: routing, synth: synth)
        var events: [NavigationEvent] = []
        store.addObserver { e, _ in events.append(e) }   // "iPhone"
        store.addObserver { _, _ in }                    // "CarPlay" — a second observer must not change behaviour
        var clock = Date(timeIntervalSince1970: 1000)
        sim.emitTick(now: clock)
        store.previewRoutes(to: [Waypoint(coordinate: TestRoutes.end, name: "KAFD")], mode: .driving)
        await waitUntil { !store.snapshot.isRequestingRoutes }
        store.startNavigation()
        XCTAssertEqual(store.snapshot.phase, .navigating)
        store.startNavigation() // duplicate start from the other screen is a no-op
        XCTAssertEqual(events.filter { if case .navigationStarted = $0 { return true }; return false }.count, 1)

        for _ in 0..<200 where store.snapshot.phase == .navigating {
            clock.addTimeInterval(1)
            sim.emitTick(now: clock)
            voice.didFinishSpeaking()
        }
        XCTAssertEqual(store.snapshot.phase, .arrived)
        XCTAssertTrue(events.contains(.arrived))
        XCTAssertEqual(routing.calls.count, 1, "no reroute on a clean drive")
        XCTAssertTrue(synth.spoken.contains { $0.contains("Turn right") })
        XCTAssertEqual(synth.spoken.last, "You have arrived at your destination")
        XCTAssertEqual(Set(voice.spokenLog.map(\.key)).count, voice.spokenLog.count, "each prompt spoken once")
    }

    func testOffRouteTriggersSingleThrottledReroute() async {
        let routing = MockRouting(routes: [TestRoutes.lShape()])
        let (store, sim, _) = makeStore(routing: routing)
        var clock = Date(timeIntervalSince1970: 0)
        sim.emitTick(now: clock)
        store.previewRoutes(to: [Waypoint(coordinate: TestRoutes.end)], mode: .driving)
        await waitUntil { !store.snapshot.isRequestingRoutes }
        store.startNavigation()
        let firstRoute = store.snapshot.activeRoute?.id
        sim.follow(nil) // take over manually
        // Drive 150 m west of the route for 8 seconds.
        let off = Geo.destination(from: Geo.destination(from: TestRoutes.start, distance: 300, bearing: 0), distance: 150, bearing: 270)
        for i in 0..<10 {
            clock.addTimeInterval(1)
            store.handle(LocationSample(coordinate: Geo.destination(from: off, distance: Double(i) * 10, bearing: 0),
                                        horizontalAccuracy: 5, course: 0, speed: 10, timestamp: clock))
        }
        await waitUntil { routing.calls.count >= 2 && !store.snapshot.isRerouting }
        XCTAssertEqual(routing.calls.count, 2, "exactly one reroute request")
        XCTAssertNotEqual(store.snapshot.activeRoute?.id, firstRoute)
        XCTAssertEqual(routing.calls.last?.originHeading ?? -1, 0, accuracy: 1, "reroute sends current heading")
    }

    func testOfflineRerouteKeepsCurrentRoute() async {
        let routing = MockRouting(routes: [TestRoutes.lShape()])
        let (store, sim, _) = makeStore(routing: routing)
        var clock = Date(timeIntervalSince1970: 0)
        sim.emitTick(now: clock)
        store.previewRoutes(to: [Waypoint(coordinate: TestRoutes.end)], mode: .driving)
        await waitUntil { !store.snapshot.isRequestingRoutes }
        store.startNavigation()
        let route = store.snapshot.activeRoute?.id
        sim.follow(nil)
        routing.error = RoutingError.offline
        let off = Geo.destination(from: TestRoutes.start, distance: 200, bearing: 270)
        for _ in 0..<8 {
            clock.addTimeInterval(1)
            store.handle(LocationSample(coordinate: off, horizontalAccuracy: 5, course: 0, speed: 8, timestamp: clock))
        }
        await waitUntil { store.snapshot.lastError == .offline }
        XCTAssertEqual(store.snapshot.phase, .navigating)
        XCTAssertEqual(store.snapshot.activeRoute?.id, route)
    }

    func testEndNavigationFromEitherScreenResetsState() async {
        let routing = MockRouting(routes: [TestRoutes.lShape()])
        let (store, sim, _) = makeStore(routing: routing)
        sim.emitTick(now: Date(timeIntervalSince1970: 0))
        store.previewRoutes(to: [Waypoint(coordinate: TestRoutes.end)], mode: .driving)
        await waitUntil { !store.snapshot.isRequestingRoutes }
        store.startNavigation()
        store.endNavigation()
        XCTAssertEqual(store.snapshot.phase, .idle)
        XCTAssertNil(store.snapshot.activeRoute)
        store.endNavigation() // idempotent
        XCTAssertEqual(store.snapshot.phase, .idle)
    }

    func testMutedVoiceSpeaksNothing() {
        let synth = MockSynth()
        let voice = VoiceGuidanceCoordinator(synthesizer: synth, muted: true)
        voice.enqueue(Announcement(key: "a", text: "Turn left", language: .english, createdAt: Date()))
        XCTAssertTrue(synth.spoken.isEmpty)
        voice.setMuted(false)
        voice.enqueue(Announcement(key: "a2", text: "Turn left", language: .english, createdAt: Date()))
        voice.enqueue(Announcement(key: "a2", text: "Turn left", language: .english, createdAt: Date()))
        XCTAssertEqual(synth.spoken, ["Turn left"])
    }

    func testStaleAnnouncementDropped() {
        let synth = MockSynth()
        let voice = VoiceGuidanceCoordinator(synthesizer: synth)
        voice.enqueue(Announcement(key: "old", text: "Old", language: .english, createdAt: Date(timeIntervalSinceNow: -30)))
        XCTAssertTrue(synth.spoken.isEmpty)
    }
}

final class PersistenceTests: XCTestCase {
    func testHistoryIsOptInAndDeletable() async throws {
        let store = PlaceStore(fileURL: nil)
        try await store.recordDestination(name: "Kingdom Centre", coordinate: Coordinate(latitude: 24.7114, longitude: 46.6744))
        let none = await store.history()
        XCTAssertTrue(none.isEmpty, "history is off by default")
        try await store.updatePrivacy { $0.historyEnabled = true }
        try await store.recordDestination(name: "Kingdom Centre", coordinate: Coordinate(latitude: 24.7114, longitude: 46.6744))
        let one = await store.history()
        XCTAssertEqual(one.count, 1)
        try await store.deleteAllHistory()
        let cleared = await store.history()
        XCTAssertTrue(cleared.isEmpty)
    }

    func testRetentionAndTurningOffDeletes() async throws {
        let store = PlaceStore(fileURL: nil)
        try await store.updatePrivacy { $0.historyEnabled = true; $0.historyRetentionDays = 30 }
        let old = Date(timeIntervalSinceNow: -40 * 86_400)
        try await store.recordDestination(name: "Old", coordinate: TestRoutes.start, now: old)
        try await store.purgeExpired()
        let afterPurge = await store.history()
        XCTAssertTrue(afterPurge.isEmpty)
        try await store.recordDestination(name: "New", coordinate: TestRoutes.end)
        try await store.updatePrivacy { $0.historyEnabled = false }
        let snap = await store.snapshot()
        XCTAssertTrue(snap.history.isEmpty)
    }

    func testHomeIsSingletonAndFileRoundTrip() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rm-\(UUID().uuidString)/state.json")
        let store = PlaceStore(fileURL: url)
        try await store.upsert(SavedPlace(name: "Home A", coordinate: TestRoutes.start, kind: .home))
        try await store.upsert(SavedPlace(name: "Home B", coordinate: TestRoutes.end, kind: .home))
        try await store.upsert(SavedPlace(name: "Gym", coordinate: TestRoutes.corner, kind: .gym))
        let reloaded = PlaceStore(fileURL: url)
        let places = await reloaded.places()
        XCTAssertEqual(places.filter { $0.kind == .home }.map(\.name), ["Home B"])
        XCTAssertEqual(places.count, 2)
    }
}

final class SearchAndIconTests: XCTestCase {
    func testArabicNormalization() {
        XCTAssertEqual(ArabicTextNormalizer.normalize("مُسْتَشْفَى  الْمَلِك"), ArabicTextNormalizer.normalize("مستشفي الملك"))
        XCTAssertTrue(ArabicTextNormalizer.matches("مكتبة الملك فهد الوطنية", query: "مكتبه"))
        XCTAssertTrue(ArabicTextNormalizer.matches("إدارة", query: "اداره"))
        XCTAssertEqual(ArabicTextNormalizer.normalize("مخرج ١٢"), "مخرج 12")
    }

    func testCategoryQueries() {
        XCTAssertEqual(CategoryQuery.category(for: "محطة بنزين"), .fuel)
        XCTAssertEqual(CategoryQuery.category(for: "Gas Station"), .fuel)
        XCTAssertEqual(CategoryQuery.category(for: "مسجد"), .mosque)
        XCTAssertNil(CategoryQuery.category(for: "Kingdom Centre"))
    }

    func testNominatimParsingPrefersLocalizedName() throws {
        let json = #"[{"place_id":1,"osm_type":"way","osm_id":42,"lat":"24.7114","lon":"46.6744","name":"برج المملكة","display_name":"برج المملكة, العليا, الرياض","category":"tourism","type":"attraction","namedetails":{"name":"برج المملكة","name:en":"Kingdom Centre"}}]"#
        let results = try JSONDecoder().decode([NominatimResult].self, from: Data(json.utf8))
        XCTAssertEqual(results[0].place(language: .english)?.name, "Kingdom Centre")
        XCTAssertEqual(results[0].place(language: .arabic)?.name, "برج المملكة")
        XCTAssertEqual(results[0].place(language: .english)?.kind, .landmark)
        XCTAssertEqual(results[0].place(language: .english)?.id, "way/42")
    }

    func testEveryTilePOIKindMapsBackFromItsSubclasses() {
        for kind in BlipKind.tilePOIKinds {
            for s in kind.openMapTilesSubclasses { XCTAssertEqual(BlipKind.kind(forSubclass: s), kind, "\(s)") }
        }
        let all = BlipKind.allCases.flatMap(\.openMapTilesSubclasses)
        XCTAssertEqual(all.count, Set(all).count, "a subclass belongs to exactly one blip")
    }

    func testRequiredRealWorldCategoriesExist() {
        let required: [BlipKind] = [.home, .vehicle, .fuel, .evCharging, .repair, .carWash, .parking, .clothing, .barber, .restaurant,
                                    .fastFood, .cafe, .convenience, .supermarket, .gym, .golf, .hotel, .hospital, .pharmacy, .atm,
                                    .entertainment, .landmark, .airport, .transit, .mosque]
        for k in required { XCTAssertFalse(k.title(.english).isEmpty); XCTAssertFalse(k.title(.arabic).isEmpty) }
    }
}

final class MapStyleTests: XCTestCase {
    func testThemeResolution() {
        XCTAssertEqual(MapThemePreference.auto.resolve(systemIsDark: false, isNight: true), .night)
        XCTAssertEqual(MapThemePreference.auto.resolve(systemIsDark: true, isNight: false), .night, "CarPlay dark appearance wins")
        XCTAssertEqual(MapThemePreference.day.resolve(systemIsDark: true, isNight: true), .day)
        XCTAssertEqual(MapTheme.night.styleFileName(language: .arabic), "rumayh-night-ar")
    }

    func testSolarNightInRiyadh() {
        let riyadh = Coordinate(latitude: 24.7136, longitude: 46.6753)
        // 2026-12-17 09:00 UTC = 12:00 Riyadh (AST, UTC+3) → day; 21:00 UTC = 00:00 → night.
        XCTAssertFalse(SolarCalculator.isNight(at: riyadh, date: Date(timeIntervalSince1970: 1_797_498_000)))
        XCTAssertTrue(SolarCalculator.isNight(at: riyadh, date: Date(timeIntervalSince1970: 1_797_541_200)))
    }

    func testCameraZoomBySpeed() {
        let p = CameraPolicy(threeDimensional: true)
        XCTAssertGreaterThan(p.followZoom(speed: 5, distanceToManeuver: nil, mode: .driving), p.followZoom(speed: 33, distanceToManeuver: nil, mode: .driving))
        XCTAssertGreaterThanOrEqual(p.followZoom(speed: 33, distanceToManeuver: 100, mode: .driving), 16.8)
        XCTAssertEqual(CameraPolicy(threeDimensional: false).followPitch, 0)
    }

    func testOverlayGeoJSONSplitsTravelledPart() throws {
        let r = TestRoutes.lShape()
        let data = OverlayGeoJSON.routes([r], selectedID: r.id, travelledDistance: 500)
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let features = obj["features"] as! [[String: Any]]
        XCTAssertEqual(features.count, 2)
        XCTAssertEqual(features.compactMap { ($0["properties"] as? [String: Any])?["travelled"] as? Bool }, [true, false])
        let markers = try JSONSerialization.jsonObject(with: OverlayGeoJSON.markers([.init(id: "d", coordinate: TestRoutes.end, kind: .destination, selected: true)])) as! [String: Any]
        let props = ((markers["features"] as! [[String: Any]])[0]["properties"] as! [String: Any])
        XCTAssertEqual(props["icon"] as? String, "blip.destination.selected")
    }
}
