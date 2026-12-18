import CarPlay
import MapKit
import UIKit
import GeoCore
import AppCore
import RoutingEngine
import SearchEngine
import NavigationEngine
import SharedNavigationState
import MapStyle
import IconSystem
import Persistence

/// Drives the CarPlay templates from the shared `NavigationStore`.
///
/// The map itself is our own MapLibre view (MapViewController, `.carPlay` presentation) placed in
/// the CPWindow — it is rendered natively, not mirrored from the phone. Everything interactive
/// (buttons, search, trip previews, guidance cards, alerts) uses Apple's templates, as required
/// for the CarPlay navigation category.
@MainActor
final class CarPlayNavigationController: NSObject, CPMapTemplateDelegate, CPSearchTemplateDelegate {
    private let interfaceController: CPInterfaceController
    private let window: CPWindow
    private let container: AppContainer
    private let mapController: MapViewController
    private let mapTemplate = CPMapTemplate()
    private var token: ObservationToken?

    private var session: CPNavigationSession?
    private var sessionTrip: CPTrip?
    private var sessionRouteID: UUID?
    private var sessionDestination: Coordinate?
    private var currentManeuverIndex: Int?
    private var currentManeuver: CPManeuver?
    private var lastEstimateUpdate = Date.distantPast
    private var lastAlert = Date.distantPast
    private var previewShown = false
    private var lastSearchResults: [Place] = []
    private var lastSearchText = ""

    private var store: NavigationStore { container.store }
    private var strings: Strings { container.settings.strings }
    private var language: AppLanguage { container.settings.language }

    init(interfaceController: CPInterfaceController, window: CPWindow, container: AppContainer) {
        self.interfaceController = interfaceController
        self.window = window
        self.container = container
        self.mapController = MapViewController(presentation: .carPlay, container: container)
        super.init()
    }

    func start() {
        mapController.language = language
        mapController.threeDimensional = container.settings.threeDimensional
        mapController.hiddenCategories = container.settings.hiddenCategories
        mapController.onSystemAppearanceChange = { [weak self] dark in self?.applyAppearance(dark: dark) }
        window.rootViewController = mapController
        applyAppearance(dark: interfaceController.carTraitCollection.userInterfaceStyle == .dark)

        mapTemplate.mapDelegate = self
        mapTemplate.automaticallyHidesNavigationBar = true
        interfaceController.setRootTemplate(mapTemplate, animated: false, completion: nil)

        token = store.addObserver { [weak self] event, snapshot in self?.handle(event, snapshot) }
        // Restore whatever is already going on (navigation started on the iPhone, or a reconnect).
        let s = store.snapshot
        switch s.phase {
        case .navigating: if let route = s.activeRoute { beginSession(route: route, snapshot: s) }
        case .previewing: showPreviews(s)
        default: configureBrowsingButtons()
        }
    }

    func stop() {
        if let token { store.removeObserver(token) }
        token = nil
        mapController.stop()
        session = nil
    }

    private func applyAppearance(dark: Bool) {
        let isNight = store.snapshot.lastLocation.map { SolarCalculator.isNight(at: $0.coordinate, date: Date()) }
        mapController.theme = container.settings.themePreference.resolve(systemIsDark: dark, isNight: isNight)
    }

    // MARK: Store events

    private func handle(_ event: NavigationEvent, _ s: NavigationSnapshot) {
        switch event {
        case .previewReady, .selectionChanged:
            if s.phase == .previewing {
                if s.lastError != nil && s.candidateRoutes.isEmpty && !s.isRequestingRoutes { presentIssue(s.lastError!) }
                else if !s.candidateRoutes.isEmpty && (event == .previewReady || !previewShown) { showPreviews(s) }
            }
        case .navigationStarted(let id), .routeReplaced(let id):
            guard let route = s.activeRoute, route.id == id else { return }
            if session == nil || sessionDestination != route.stops.last?.coordinate {
                beginSession(route: route, snapshot: s)
            } else {
                sessionRouteID = route.id
                currentManeuverIndex = nil
                updateGuidance(s, force: true)
            }
        case .progressUpdated:
            updateGuidance(s, force: false)
        case .rerouteStarted:
            session?.pauseTrip(for: .rerouting, description: strings(.rerouting))
        case .rerouteFailed:
            if s.lastError == .offline { presentIssue(.offline) }
            if let route = s.activeRoute { sessionRouteID = route.id; currentManeuverIndex = nil; updateGuidance(s, force: true) }
        case .arrived:
            session?.finishTrip()
            endSessionUI()
        case .navigationEnded:
            session?.cancelTrip()
            mapTemplate.hideTripPreviews()
            previewShown = false
            endSessionUI()
        case .settingsChanged:
            mapController.language = language
            if session != nil { configureNavigatingButtons() } else { configureBrowsingButtons() }
        case .waypointReached, .locationUpdated:
            break
        }
    }

    // MARK: Trip preview

    private func showPreviews(_ s: NavigationSnapshot) {
        guard let origin = s.lastLocation?.coordinate, let dest = s.destination, !s.candidateRoutes.isEmpty else { return }
        let formatter = DistanceFormatting(language: language)
        let choices: [CPRouteChoice] = s.candidateRoutes.map { route in
            let summary = "\(formatter.duration(route.expectedTravelTime)) · \(formatter.short(route.distance))"
            let via = route.majorRoadNames.first.map { "\(strings(.viaRoute)) \($0)" }
            let choice = CPRouteChoice(summaryVariants: [via ?? summary, summary],
                                       additionalInformationVariants: [strings(.noLiveTraffic)],
                                       selectionSummaryVariants: [summary])
            choice.userInfo = route.id
            return choice
        }
        let trip = CPTrip(origin: Self.mapItem(origin, name: strings(.yourLocation)),
                          destination: Self.mapItem(dest.coordinate, name: dest.name ?? strings(.droppedPin)),
                          routeChoices: choices)
        let text = CPTripPreviewTextConfiguration(startButtonTitle: strings(.go),
                                                  additionalRoutesButtonTitle: strings(.routes),
                                                  overviewButtonTitle: strings(.overview))
        mapTemplate.showTripPreviews([trip], textConfiguration: text)
        previewShown = true
        configurePreviewButtons()
    }

    nonisolated func mapTemplate(_ mapTemplate: CPMapTemplate, selectedPreviewFor trip: CPTrip, using routeChoice: CPRouteChoice) {
        MainActor.assumeIsolated {
            if let id = routeChoice.userInfo as? UUID { store.selectRoute(id: id) }
        }
    }

    nonisolated func mapTemplate(_ mapTemplate: CPMapTemplate, startedTrip trip: CPTrip, using routeChoice: CPRouteChoice) {
        MainActor.assumeIsolated {
            mapTemplate.hideTripPreviews()
            previewShown = false
            store.startNavigation(routeID: routeChoice.userInfo as? UUID)
        }
    }

    // MARK: Guidance session

    private func beginSession(route: Route, snapshot s: NavigationSnapshot) {
        session?.cancelTrip()
        mapTemplate.hideTripPreviews()
        previewShown = false
        let origin = s.lastLocation?.coordinate ?? route.geometry.first ?? route.stops[0].coordinate
        let dest = route.stops.last!
        let choice = CPRouteChoice(summaryVariants: [DistanceFormatting(language: language).short(route.distance)],
                                   additionalInformationVariants: [], selectionSummaryVariants: [])
        choice.userInfo = route.id
        let trip = CPTrip(origin: Self.mapItem(origin, name: strings(.yourLocation)),
                          destination: Self.mapItem(dest.coordinate, name: dest.name ?? strings(.droppedPin)),
                          routeChoices: [choice])
        sessionTrip = trip
        session = mapTemplate.startNavigationSession(for: trip)
        sessionRouteID = route.id
        sessionDestination = dest.coordinate
        currentManeuverIndex = nil
        configureNavigatingButtons()
        updateGuidance(s, force: true)
    }

    /// Updates the guidance card(s) when the next maneuver changes, and the estimates at ≤1 Hz.
    private func updateGuidance(_ s: NavigationSnapshot, force: Bool) {
        guard let session, let route = s.activeRoute, let progress = s.progress else { return }
        let formatter = InstructionFormatter(language: language)
        if force || currentManeuverIndex != progress.nextManeuverIndex {
            currentManeuverIndex = progress.nextManeuverIndex
            var maneuvers: [CPManeuver] = []
            for i in progress.nextManeuverIndex..<min(route.maneuvers.count, progress.nextManeuverIndex + 2) {
                let m = route.maneuvers[i]
                let cp = CPManeuver()
                cp.instructionVariants = formatter.variants(for: m)
                cp.symbolImage = CarPlayImages.symbol(m.kind.direction.symbolName, pointSize: 40)
                let distance = route.maneuverDistances[i] - progress.distanceAlong
                cp.initialTravelEstimates = CPTravelEstimates(distanceRemaining: Measurement(value: max(0, distance), unit: UnitLength.meters),
                                                              timeRemaining: m.duration)
                cp.userInfo = i
                maneuvers.append(cp)
            }
            session.upcomingManeuvers = maneuvers
            currentManeuver = maneuvers.first
        }
        let now = Date()
        guard force || now.timeIntervalSince(lastEstimateUpdate) >= 1 else { return }
        lastEstimateUpdate = now
        if let current = currentManeuver {
            session.updateEstimates(CPTravelEstimates(distanceRemaining: Measurement(value: progress.distanceToNextManeuver, unit: UnitLength.meters),
                                                      timeRemaining: progress.distanceToNextManeuver / max(s.lastLocation?.speed ?? 0, 5)),
                                    for: current)
        }
        if let trip = sessionTrip {
            mapTemplate.update(CPTravelEstimates(distanceRemaining: Measurement(value: progress.distanceRemaining, unit: UnitLength.meters),
                                                 timeRemaining: progress.timeRemaining),
                               for: trip, with: .default)
        }
    }

    private func endSessionUI() {
        session = nil
        sessionTrip = nil
        sessionRouteID = nil
        sessionDestination = nil
        currentManeuver = nil
        currentManeuverIndex = nil
        configureBrowsingButtons()
    }

    nonisolated func mapTemplateDidCancelNavigation(_ mapTemplate: CPMapTemplate) {
        // The system cancelled guidance (e.g. the driver started another navigation app).
        MainActor.assumeIsolated {
            session = nil
            store.endNavigation()
        }
    }

    // MARK: Alerts

    private func presentIssue(_ issue: NavigationIssue) {
        guard Date().timeIntervalSince(lastAlert) > 60 else { return }
        lastAlert = Date()
        let title: String
        switch issue {
        case .offline: title = strings(.offlineRouteUnavailable)
        case .locationUnavailable: title = strings(.locationPermissionNeeded)
        case .noRoute, .provider: title = strings(.noRouteFound)
        }
        let alert = CPNavigationAlert(titleVariants: [title], subtitleVariants: nil, image: nil,
                                      primaryAction: CPAlertAction(title: strings(.close), style: .cancel) { _ in },
                                      secondaryAction: nil, duration: 6)
        mapTemplate.present(navigationAlert: alert, animated: true)
    }

    // MARK: Buttons

    private func mapButtons() -> [CPMapButton] {
        let recenter = CPMapButton { [weak self] _ in MainActor.assumeIsolated { self?.mapController.recenter() } }
        recenter.image = CarPlayImages.symbol("location.north.line.fill")
        let zoomIn = CPMapButton { [weak self] _ in MainActor.assumeIsolated { self?.mapController.zoom(by: 1) } }
        zoomIn.image = CarPlayImages.symbol("plus.magnifyingglass")
        let zoomOut = CPMapButton { [weak self] _ in MainActor.assumeIsolated { self?.mapController.zoom(by: -1) } }
        zoomOut.image = CarPlayImages.symbol("minus.magnifyingglass")
        let dimension = CPMapButton { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.container.settings.threeDimensional.toggle()
                self.mapController.threeDimensional = self.container.settings.threeDimensional
                self.container.settings.persist(to: self.container.places)
            }
        }
        dimension.image = CarPlayImages.symbol(container.settings.threeDimensional ? "view.2d" : "view.3d")
        return [recenter, zoomIn, zoomOut, dimension]
    }

    private func configureBrowsingButtons() {
        let search = CPBarButton(title: strings(.search)) { [weak self] _ in MainActor.assumeIsolated { self?.presentSearch() } }
        let places = CPBarButton(title: strings(.places)) { [weak self] _ in MainActor.assumeIsolated { self?.presentPlaces() } }
        let pan = CPBarButton(title: strings(.pan)) { [weak self] _ in
            MainActor.assumeIsolated { self?.mapTemplate.showPanningInterface(animated: true) }
        }
        mapTemplate.leadingNavigationBarButtons = [search, places]
        mapTemplate.trailingNavigationBarButtons = [pan]
        mapTemplate.mapButtons = mapButtons()
    }

    private func configurePreviewButtons() {
        let cancel = CPBarButton(title: strings(.cancel)) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.mapTemplate.hideTripPreviews()
                self?.previewShown = false
                self?.store.endNavigation()
            }
        }
        mapTemplate.leadingNavigationBarButtons = [cancel]
        mapTemplate.trailingNavigationBarButtons = []
        mapTemplate.mapButtons = mapButtons()
    }

    private func configureNavigatingButtons() {
        let muted = store.snapshot.voiceMuted
        let voice = CPBarButton(title: muted ? strings(.unmute) : strings(.mute)) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.store.setVoiceMuted(!self.store.snapshot.voiceMuted)
            }
        }
        let end = CPBarButton(title: strings(.end)) { [weak self] _ in MainActor.assumeIsolated { self?.store.endNavigation() } }
        mapTemplate.leadingNavigationBarButtons = [voice]
        mapTemplate.trailingNavigationBarButtons = [end]
        mapTemplate.mapButtons = mapButtons()
    }

    // MARK: Panning

    nonisolated func mapTemplate(_ mapTemplate: CPMapTemplate, panWith direction: CPMapTemplate.PanDirection) {
        MainActor.assumeIsolated {
            let step = mapController.view.bounds.width / 3
            var dx: CGFloat = 0, dy: CGFloat = 0
            if direction.contains(.left) { dx -= step }
            if direction.contains(.right) { dx += step }
            if direction.contains(.up) { dy -= step }
            if direction.contains(.down) { dy += step }
            mapController.pan(dx: dx, dy: dy)
        }
    }

    nonisolated func mapTemplateDidBeginPanGesture(_ mapTemplate: CPMapTemplate) {
        MainActor.assumeIsolated { mapController.beginPanGesture() }
    }

    nonisolated func mapTemplate(_ mapTemplate: CPMapTemplate, didUpdatePanGestureWithTranslation translation: CGPoint, velocity: CGPoint) {
        MainActor.assumeIsolated { mapController.updatePanGesture(translation: translation) }
    }

    nonisolated func mapTemplateDidDismissPanningInterface(_ mapTemplate: CPMapTemplate) {
        MainActor.assumeIsolated { mapController.recenter() }
    }

    // MARK: Search

    private func presentSearch() {
        let template = CPSearchTemplate()
        template.delegate = self
        interfaceController.pushTemplate(template, animated: true, completion: nil)
    }

    /// As-you-type results are local (saved places) — the geocoder runs when the driver taps Search,
    /// which also respects Nominatim's no-autocomplete policy.
    nonisolated func searchTemplate(_ searchTemplate: CPSearchTemplate, updatedSearchText searchText: String,
                                    completionHandler: @escaping ([CPListItem]) -> Void) {
        MainActor.assumeIsolated {
            lastSearchText = searchText
            let matches = container.settings.savedPlaces.filter { ArabicTextNormalizer.matches($0.name, query: searchText) }
            completionHandler(matches.prefix(12).map { place in
                let item = CPListItem(text: place.name, detailText: place.address, image: BlipImages.image(named: place.kind.imageName()))
                item.userInfo = Waypoint(coordinate: place.coordinate, name: place.name)
                return item
            })
        }
    }

    nonisolated func searchTemplate(_ searchTemplate: CPSearchTemplate, selectedResult item: CPListItem, completionHandler: @escaping () -> Void) {
        MainActor.assumeIsolated {
            if let waypoint = item.userInfo as? Waypoint { route(to: waypoint) }
            completionHandler()
        }
    }

    nonisolated func searchTemplateSearchButtonPressed(_ searchTemplate: CPSearchTemplate) {
        MainActor.assumeIsolated {
            let text = lastSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            runSearch(text, title: text)
        }
    }

    private func runSearch(_ text: String, title: String) {
        let query = SearchQuery(text: text, near: store.snapshot.lastLocation?.coordinate, language: language,
                                limit: min(12, CPListTemplate.maximumItemCount))
        let loading = CPListTemplate(title: title, sections: [CPListSection(items: [CPListItem(text: strings(.searching), detailText: nil)])])
        interfaceController.pushTemplate(loading, animated: true, completion: nil)
        Task {
            let here = store.snapshot.lastLocation?.coordinate
            let formatter = DistanceFormatting(language: language)
            let items: [CPListItem]
            do {
                let results = try await container.search.search(query)
                lastSearchResults = results
                items = results.map { place in
                    let distance = here.map { formatter.short(Geo.distance($0, place.coordinate)) }
                    let item = CPListItem(text: place.name, detailText: [distance, place.address].compactMap { $0 }.joined(separator: " · "),
                                          image: BlipImages.image(named: (place.kind ?? .customMarker).imageName()))
                    item.handler = { [weak self] _, done in
                        MainActor.assumeIsolated { self?.route(to: Waypoint(coordinate: place.coordinate, name: place.name)) }
                        done()
                    }
                    return item
                }
            } catch {
                items = [CPListItem(text: strings(error as? SearchError == .offline ? .offlineRouteUnavailable : .searchNoResults), detailText: nil)]
            }
            loading.updateSections([CPListSection(items: items.isEmpty ? [CPListItem(text: strings(.searchNoResults), detailText: nil)] : items)])
        }
    }

    private func presentPlaces() {
        let saved = container.settings.savedPlaces.map { place -> CPListItem in
            let item = CPListItem(text: place.name, detailText: place.kind.title(language), image: BlipImages.image(named: place.kind.imageName()))
            item.handler = { [weak self] _, done in
                MainActor.assumeIsolated { self?.route(to: Waypoint(coordinate: place.coordinate, name: place.name)) }
                done()
            }
            return item
        }
        let quick: [BlipKind] = [.fuel, .evCharging, .parking, .cafe, .restaurant, .mosque, .pharmacy, .hospital, .atm]
        let categories = quick.map { kind -> CPListItem in
            let item = CPListItem(text: kind.title(language), detailText: nil, image: BlipImages.image(named: kind.imageName()))
            item.handler = { [weak self] _, done in
                MainActor.assumeIsolated { self?.runSearch(kind.title(self?.language ?? .english), title: kind.title(self?.language ?? .english)) }
                done()
            }
            return item
        }
        var sections: [CPListSection] = []
        if !saved.isEmpty { sections.append(CPListSection(items: saved, header: strings(.saved), sectionIndexTitle: nil)) }
        sections.append(CPListSection(items: categories, header: strings(.categories), sectionIndexTitle: nil))
        interfaceController.pushTemplate(CPListTemplate(title: strings(.places), sections: sections), animated: true, completion: nil)
    }

    private func route(to waypoint: Waypoint) {
        interfaceController.popToRootTemplate(animated: true, completion: nil)
        if store.snapshot.phase == .navigating {
            store.changeDestination(to: [waypoint])
        } else {
            store.previewRoutes(to: [waypoint], mode: .driving)
        }
    }

    // MARK: Helpers

    static func mapItem(_ c: Coordinate, name: String) -> MKMapItem {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)))
        item.name = name
        return item
    }
}
