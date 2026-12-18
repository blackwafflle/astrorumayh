import UIKit
import os
import GeoCore
import AppCore
import Networking
import RoutingEngine
import SearchEngine
import LocationEngine
import NavigationEngine
import VoiceGuidance
import Persistence
import Privacy
import SharedNavigationState
import MapStyle
import IconSystem

/// Composition root. Built once in `AppDelegate`, shared by the iPhone scene, the CarPlay scene
/// and the CarPlay dashboard scene. Every provider is injected behind a protocol so mapping,
/// routing and geocoding backends can be swapped without touching UI code.
@MainActor
final class AppContainer {
    static private(set) var shared: AppContainer!

    let configuration: AppConfiguration
    let http: HTTPClient
    let routing: RoutingProvider
    let search: SearchProvider
    let location: SwitchableLocationProvider
    let speech: SpeechSynthesizer
    let voice: VoiceGuidanceCoordinator
    let places: PlaceStore
    let store: NavigationStore
    let styleLoader: StyleLoader
    let settings: AppSettings
    private let log = Logger(subsystem: "AstroRumayh", category: "container")

    private var autoStartStops: [Waypoint]?
    private(set) var isCarPlayConnected = false

    static func bootstrap() {
        precondition(shared == nil)
        shared = AppContainer()
    }

    private init() {
        let config: AppConfiguration
        do {
            config = try AppConfiguration.from(infoDictionary: Bundle.main.infoDictionary ?? [:])
        } catch {
            // A broken build configuration is a developer error; fail loudly.
            fatalError("Invalid app configuration: \(error). See docs/API_CONFIGURATION.md")
        }
        configuration = config
        http = URLSessionHTTPClient(userAgent: config.userAgent)
        routing = ValhallaRoutingProvider(baseURL: config.routingBaseURL, apiKey: config.routingAPIKey, http: http)
        switch config.geocoderKind {
        case .nominatim: search = NominatimSearchProvider(baseURL: config.geocoderBaseURL, http: http)
        case .pelias: search = PeliasSearchProvider(baseURL: config.geocoderBaseURL, apiKey: config.geocoderAPIKey, http: http)
        }
        let stateURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AstroRumayh/state.json")
        places = PlaceStore(fileURL: stateURL)
        settings = AppSettings()
        location = SwitchableLocationProvider(real: CoreLocationProvider(),
                                              simulationAllowed: config.simulatedLocationAllowed)
        speech = SpeechSynthesizer()
        voice = VoiceGuidanceCoordinator(synthesizer: speech)
        speech.coordinator = voice
        store = NavigationStore(routing: routing, location: location, voice: voice, places: places,
                                language: settings.language)
        styleLoader = StyleLoader(configuration: config)

        store.addObserver { [weak self] event, snapshot in
            self?.handleAutoStart(event: event, snapshot: snapshot)
        }
        if config.usesCommunityDemoServers && config.environment == .production {
            log.fault("Production build points at community demo servers — see docs/API_CONFIGURATION.md")
        }
        Task { await self.loadPersistedSettings() }
    }

    private func loadPersistedSettings() async {
        let state = await places.snapshot()
        try? await places.purgeExpired()
        settings.apply(state)
        store.setLanguage(settings.language)
        store.setVoiceMuted(state.preferences.voiceMuted)
    }

    // MARK: Cross-screen intents

    /// Plans a route and optionally starts guidance as soon as it arrives (dashboard shortcuts,
    /// "Navigate" buttons). Works the same whichever screen asked.
    func navigate(to stops: [Waypoint], mode: TravelMode, autoStart: Bool) {
        autoStartStops = autoStart ? stops : nil
        store.previewRoutes(to: stops, mode: mode)
    }

    private func handleAutoStart(event: NavigationEvent, snapshot: NavigationSnapshot) {
        guard event == .previewReady, let stops = autoStartStops else { return }
        autoStartStops = nil
        if snapshot.stops == stops, snapshot.selectedRouteID != nil { store.startNavigation() }
    }

    // MARK: CarPlay lifecycle

    func carPlayDidConnect() {
        isCarPlayConnected = true
        store.activate()
    }

    /// Navigation continues on the phone after disconnect. Optionally remembers where the car was left.
    func carPlayDidDisconnect() {
        isCarPlayConnected = false
        guard let last = store.snapshot.lastLocation, last.horizontalAccuracy <= 30, !last.isSimulated else { return }
        Task {
            let privacy = await places.snapshot().privacy
            guard privacy.rememberParking else { return }
            try? await places.upsert(SavedPlace(name: Strings(settings.language)(.parkedVehicle), coordinate: last.coordinate, kind: .vehicle))
            await settings.reloadPlaces(from: places)
        }
    }
}

extension AppConfiguration {
    /// True when pointed at the free OSM-community/FOSSGIS demo services (development only).
    var usesCommunityDemoServers: Bool {
        ["nominatim.openstreetmap.org", "valhalla1.openstreetmap.de"].contains { host in
            routingBaseURL.host == host || geocoderBaseURL.host == host
        }
    }
}
