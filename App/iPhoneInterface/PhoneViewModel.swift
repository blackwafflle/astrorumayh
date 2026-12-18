import SwiftUI
import Observation
import GeoCore
import AppCore
import RoutingEngine
import SearchEngine
import Persistence
import SharedNavigationState
import MapStyle
import IconSystem

struct SelectedPlace: Equatable, Identifiable {
    var id: String
    var title: String
    var subtitle: String?
    var coordinate: Coordinate
    var kind: BlipKind?
    var savedPlaceID: UUID?
}

enum Panel: Equatable { case none, index, search, settings }

/// iPhone presentation state. Mirrors `NavigationStore` (the shared truth) and adds phone-only UI
/// state; CarPlay has its own controller reading the same store.
@MainActor
@Observable
final class PhoneViewModel {
    let container: AppContainer
    var snapshot: NavigationSnapshot
    var panel: Panel = .none
    var selected: SelectedPlace?
    var searchText = ""
    var searchResults: [Place] = []
    var isSearching = false
    var searchMessage: String?
    var isFollowing = true
    var systemIsDark = false
    var travelMode: TravelMode = .driving
    var simulatedGPS = false { didSet { applySimulation() } }

    var settings: AppSettings { container.settings }
    var strings: Strings { settings.strings }
    var language: AppLanguage { settings.language }
    var distances: DistanceFormatting { DistanceFormatting(language: language) }

    var theme: MapTheme {
        let isNight = snapshot.lastLocation.map { SolarCalculator.isNight(at: $0.coordinate, date: Date()) }
        return settings.themePreference.resolve(systemIsDark: systemIsDark, isNight: isNight)
    }

    private var searchTask: Task<Void, Never>?

    init(container: AppContainer) {
        self.container = container
        self.snapshot = container.store.snapshot
        container.store.addObserver { [weak self] event, snapshot in
            guard let self else { return }
            self.snapshot = snapshot
            if case .navigationStarted = event { self.selected = nil; self.panel = .none }
        }
    }

    // MARK: Map callbacks

    func handleMapSelection(_ s: MapSelection) {
        panel = .none
        let title = s.title ?? (s.isDroppedPin ? strings(.droppedPin) : (s.kind?.title(language) ?? strings(.unnamedPlace)))
        selected = SelectedPlace(id: "\(s.coordinate)", title: title, subtitle: s.kind?.title(language), coordinate: s.coordinate, kind: s.kind)
        if s.isDroppedPin || s.title == nil { reverseGeocode(s.coordinate) }
    }

    private func reverseGeocode(_ c: Coordinate) {
        let language = language
        Task {
            guard let place = try? await container.search.reverse(c, language: language) else { return }
            if selected?.coordinate == c {
                selected?.subtitle = place.address ?? place.name
                if selected?.kind == .customMarker || selected?.kind == nil { selected?.title = place.name }
            }
        }
    }

    var mapMarkers: [OverlayGeoJSON.Marker] {
        var markers = settings.savedPlaces.map { OverlayGeoJSON.Marker(id: $0.id.uuidString, coordinate: $0.coordinate, kind: $0.kind, title: $0.name) }
        if let sel = selected, snapshot.phase == .idle {
            markers.append(.init(id: "selected", coordinate: sel.coordinate, kind: sel.kind ?? .customMarker, selected: true, title: sel.title))
        }
        return markers
    }

    // MARK: Search

    /// Nominatim's public usage policy forbids search-as-you-type, so remote search runs on submit;
    /// saved places are matched locally (Arabic-normalised) as the user types.
    var localMatches: [SavedPlace] {
        guard !searchText.isEmpty else { return [] }
        return settings.savedPlaces.filter { ArabicTextNormalizer.matches($0.name, query: searchText) }
    }

    func submitSearch() {
        let query = SearchQuery(text: searchText, near: snapshot.lastLocation?.coordinate, language: language)
        guard !query.text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        searchTask?.cancel()
        isSearching = true
        searchMessage = nil
        searchTask = Task {
            do {
                let results = try await container.search.search(query)
                guard !Task.isCancelled else { return }
                searchResults = results
                searchMessage = results.isEmpty ? strings(.searchNoResults) : nil
            } catch SearchError.offline {
                searchMessage = strings(.offlineRouteUnavailable)
            } catch {
                searchMessage = strings(.searchNoResults)
            }
            isSearching = false
        }
    }

    func choose(_ place: Place) {
        panel = .none
        selected = SelectedPlace(id: place.id, title: place.name, subtitle: place.address, coordinate: place.coordinate, kind: place.kind)
    }

    func choose(_ saved: SavedPlace) {
        panel = .none
        selected = SelectedPlace(id: saved.id.uuidString, title: saved.name, subtitle: saved.address, coordinate: saved.coordinate,
                                 kind: saved.kind, savedPlaceID: saved.id)
    }

    // MARK: Navigation intents (all go through the shared store)

    func routeToSelected() {
        guard let sel = selected else { return }
        container.store.previewRoutes(to: [Waypoint(coordinate: sel.coordinate, name: sel.title)], mode: travelMode)
    }

    func setTravelMode(_ mode: TravelMode) {
        travelMode = mode
        if snapshot.phase == .previewing { container.store.previewRoutes(to: snapshot.stops, mode: mode) }
    }

    func addSelectedAsStop() {
        guard let sel = selected, snapshot.phase == .navigating else { return }
        var stops = snapshot.stops
        stops.insert(Waypoint(coordinate: sel.coordinate, name: sel.title), at: max(0, stops.count - 1))
        container.store.changeDestination(to: stops)
        selected = nil
    }

    func makeSelectedDestination() {
        guard let sel = selected else { return }
        container.store.changeDestination(to: [Waypoint(coordinate: sel.coordinate, name: sel.title)])
        selected = nil
    }

    func start() { container.store.startNavigation() }
    func end() { container.store.endNavigation() }
    func toggleVoice() { container.store.setVoiceMuted(!snapshot.voiceMuted) }

    func saveSelected(as kind: BlipKind = .saved) {
        guard let sel = selected else { return }
        let place = SavedPlace(name: sel.title, coordinate: sel.coordinate, kind: kind, address: sel.subtitle)
        Task {
            try? await container.places.upsert(place)
            await settings.reloadPlaces(from: container.places)
        }
    }

    func removeSaved(_ id: UUID) {
        Task {
            try? await container.places.removePlace(id: id)
            await settings.reloadPlaces(from: container.places)
            if selected?.savedPlaceID == id { selected = nil }
        }
    }

    // MARK: Settings

    func settingsChanged() {
        settings.persist(to: container.places)
        container.store.setLanguage(settings.language)
    }

    func deleteHistory() {
        Task { try? await container.places.deleteAllHistory() }
    }

    private func applySimulation() {
        let start = snapshot.lastLocation?.coordinate
            ?? Coordinate(latitude: LaunchRegion.riyadhCenter.latitude, longitude: LaunchRegion.riyadhCenter.longitude)
        container.location.setSimulation(enabled: simulatedGPS, start: start)
        settings.simulatedGPSEnabled = simulatedGPS
    }
}
