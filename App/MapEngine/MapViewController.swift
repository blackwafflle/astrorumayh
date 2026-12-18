import UIKit
import CoreLocation
import MapLibre
import GeoCore
import AppCore
import RoutingEngine
import LocationEngine
import SharedNavigationState
import MapStyle
import IconSystem

/// A tapped map feature or long-pressed point (iPhone only).
struct MapSelection: Equatable {
    var title: String?
    var kind: BlipKind?
    var coordinate: Coordinate
    var isDroppedPin: Bool
}

/// The single MapLibre map implementation, instantiated separately for each screen:
/// iPhone, CarPlay and the CarPlay dashboard each own a MapViewController (and MLNMapView),
/// and all of them render from the same `NavigationStore` snapshot. Views are never moved
/// between screens.
@MainActor
final class MapViewController: UIViewController, @preconcurrency MLNMapViewDelegate {
    enum Presentation { case phone, carPlay, dashboard }

    let presentation: Presentation
    private let container: AppContainer
    private(set) var mapView: MLNMapView!
    private let feed = MapLocationFeed()
    private var token: ObservationToken?
    private var styleIsLoaded = false
    private var loadedStyleURL: URL?
    private var lastRenderedRouteID: UUID?
    private var lastRenderedAlong: Double = -1000
    private var lastZoomApplied: Double = 0
    private var panAnchorTranslation: CGPoint = .zero
    /// CarPlay and dashboard only: the iPhone shows its own SwiftUI badge.
    private var simulationBadge: UILabel?

    // Configuration pushed in by the owning screen.
    var theme: MapTheme = .day { didSet { if theme != oldValue { reloadStyleIfNeeded() } } }
    var language: AppLanguage = .english { didSet { if language != oldValue { reloadStyleIfNeeded() } } }
    var threeDimensional = true { didSet { applyThreeDimensional(animated: true) } }
    var hiddenCategories: Set<BlipCategory> = [] { didSet { applyCategoryVisibility() } }
    /// Extra markers (saved places, selected POI) supplied by the iPhone UI.
    var extraMarkers: [OverlayGeoJSON.Marker] = [] { didSet { renderMarkers() } }

    var onSelect: ((MapSelection) -> Void)?
    var onFollowChange: ((Bool) -> Void)?
    private(set) var isFollowing = true { didSet { if isFollowing != oldValue { onFollowChange?(isFollowing) } } }

    init(presentation: Presentation, container: AppContainer) {
        self.presentation = presentation
        self.container = container
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        let url = container.styleLoader.styleURL(theme: theme, language: language)
        loadedStyleURL = url
        let map = MLNMapView(frame: view.bounds, styleURL: url)
        map.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        map.delegate = self
        map.locationManager = feed
        map.showsUserLocation = true
        map.minimumZoomLevel = 3
        map.maximumZoomLevel = 19.5
        map.setCenter(CLLocationCoordinate2D(latitude: LaunchRegion.riyadhCenter.latitude, longitude: LaunchRegion.riyadhCenter.longitude),
                      zoomLevel: 12, animated: false)
        map.compassView.isHidden = presentation != .phone
        map.logoView.isHidden = true                 // MapLibre logo is optional; OSM attribution stays visible:
        map.attributionButtonPosition = .bottomLeft  // the attribution button opens the data credits.
        if presentation != .phone {
            map.isRotateEnabled = false
            map.isPitchEnabled = false
            map.isScrollEnabled = false
            map.isZoomEnabled = false
        } else {
            installGestures(on: map)
            NotificationCenter.default.addObserver(self, selector: #selector(recenterRequested), name: .rmRecenter, object: nil)
        }
        view.addSubview(map)
        mapView = map
        if presentation != .phone { installSimulationBadge() }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: MapViewController, _) in
            self.onSystemAppearanceChange?(self.traitCollection.userInterfaceStyle == .dark)
        }
        token = container.store.addObserver { [weak self] event, snapshot in
            self?.handle(event, snapshot)
        }
    }

    /// Called when the screen's light/dark appearance changes (iPhone or CarPlay trait collection).
    var onSystemAppearanceChange: ((Bool) -> Void)?

    func stop() {
        if let token { container.store.removeObserver(token) }
        token = nil
    }

    // MARK: Store → map

    private func handle(_ event: NavigationEvent, _ s: NavigationSnapshot) {
        switch event {
        case .locationUpdated, .progressUpdated:
            pushLocation(s)
            if s.phase == .navigating {
                renderRoutes(s, force: false)
                updateFollowZoom(s)
            }
        case .previewReady, .selectionChanged:
            renderRoutes(s, force: true)
            renderMarkers()
            if s.phase == .previewing { frameRoutes(s) }
        case .navigationStarted, .routeReplaced:
            renderRoutes(s, force: true)
            renderMarkers()
            recenter()
        case .navigationEnded, .arrived:
            renderRoutes(s, force: true)
            renderMarkers()
            recenter()
        case .waypointReached, .rerouteStarted, .rerouteFailed, .settingsChanged:
            break
        }
    }

    private func installSimulationBadge() {
        let label = UILabel()
        label.font = .systemFont(ofSize: 11, weight: .heavy)
        label.textColor = .black
        label.backgroundColor = UIColor(red: 0.96, green: 0.72, blue: 0.20, alpha: 1)
        label.textAlignment = .center
        label.layer.cornerRadius = 3
        label.clipsToBounds = true
        label.isHidden = true
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            label.heightAnchor.constraint(equalToConstant: 18),
        ])
        simulationBadge = label
    }

    private func updateSimulationBadge(_ s: NavigationSnapshot) {
        guard let badge = simulationBadge else { return }
        let simulated = s.isSimulatedLocation
        let text = "  " + Strings(s.language).text(.simulationBadge) + "  "
        if badge.text != text { badge.text = text }
        if badge.isHidden == simulated { badge.isHidden = !simulated }
    }

    private func pushLocation(_ s: NavigationSnapshot) {
        updateSimulationBadge(s)
        guard var sample = s.lastLocation else { return }
        if let p = s.progress, p.isSnapped {
            sample.coordinate = p.displayCoordinate
            sample.course = p.displayCourse ?? sample.course
        }
        feed.push(sample.clLocation)
    }

    private func renderRoutes(_ s: NavigationSnapshot, force: Bool) {
        guard styleIsLoaded, let source = mapView.style?.source(withIdentifier: StyleIDs.routeSource) as? MLNShapeSource else { return }
        let routes: [Route]
        let selected: UUID?
        var along = 0.0
        switch s.phase {
        case .navigating:
            routes = s.activeRoute.map { [$0] } ?? []
            selected = s.activeRoute?.id
            along = s.progress?.distanceAlong ?? 0
        case .previewing:
            routes = s.candidateRoutes
            selected = s.selectedRouteID
        case .idle, .arrived:
            routes = []
            selected = nil
        }
        // Re-slicing the travelled part every fix is wasteful: redraw after 15 m of progress.
        if !force, selected == lastRenderedRouteID, abs(along - lastRenderedAlong) < 15 { return }
        lastRenderedRouteID = selected
        lastRenderedAlong = along
        source.shape = try? MLNShape(data: OverlayGeoJSON.routes(routes, selectedID: selected, travelledDistance: along),
                                     encoding: String.Encoding.utf8.rawValue)
    }

    private func renderMarkers() {
        guard styleIsLoaded, let source = mapView.style?.source(withIdentifier: StyleIDs.markerSource) as? MLNShapeSource else { return }
        let s = container.store.snapshot
        var markers: [OverlayGeoJSON.Marker] = []
        if s.phase != .idle {
            for (i, stop) in s.stops.enumerated() {
                let last = i == s.stops.count - 1
                markers.append(.init(id: "stop-\(i)", coordinate: stop.coordinate, kind: last ? .destination : .waypoint, title: stop.name))
            }
        }
        markers += extraMarkers
        source.shape = try? MLNShape(data: OverlayGeoJSON.markers(markers), encoding: String.Encoding.utf8.rawValue)
    }

    private func frameRoutes(_ s: NavigationSnapshot) {
        let coords = s.candidateRoutes.flatMap(\.geometry.coordinates)
        guard let box = BoundingBox(coordinates: coords) else { return }
        let bounds = MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: box.southWest.latitude, longitude: box.southWest.longitude),
                                         ne: CLLocationCoordinate2D(latitude: box.northEast.latitude, longitude: box.northEast.longitude))
        mapView.setUserTrackingMode(.none, animated: false, completionHandler: nil)
        isFollowing = false
        let pad: UIEdgeInsets = presentation == .phone ? UIEdgeInsets(top: 120, left: 40, bottom: 300, right: 40)
                                                       : UIEdgeInsets(top: 40, left: 40, bottom: 40, right: 40)
        mapView.setVisibleCoordinateBounds(bounds, edgePadding: pad, animated: true, completionHandler: nil)
    }

    // MARK: Camera

    /// Returns to following the user: heading-up while navigating, north-up otherwise.
    func recenter() {
        guard isViewLoaded else { return }
        let navigating = container.store.snapshot.phase == .navigating
        let policy = CameraPolicy(threeDimensional: threeDimensional)
        let camera = mapView.camera
        camera.pitch = navigating ? policy.followPitch : (presentation == .phone ? 0 : policy.followPitch)
        mapView.setCamera(camera, animated: true)
        // While driving the puck sits low on screen so more road ahead is visible.
        let h = mapView.bounds.height
        let inset = navigating ? UIEdgeInsets(top: h * 0.35, left: 0, bottom: 0, right: 0) : .zero
        mapView.setContentInset(inset, animated: true, completionHandler: nil)
        mapView.setUserTrackingMode(navigating || presentation != .phone ? .followWithCourse : .follow, animated: true, completionHandler: nil)
        isFollowing = true
    }

    private func updateFollowZoom(_ s: NavigationSnapshot) {
        guard isFollowing, let sample = s.lastLocation else { return }
        let z = CameraPolicy(threeDimensional: threeDimensional)
            .followZoom(speed: sample.speed ?? 0, distanceToManeuver: s.progress?.distanceToNextManeuver, mode: s.mode)
        if abs(z - lastZoomApplied) >= 0.25 {
            lastZoomApplied = z
            mapView.setZoomLevel(z, animated: true)
        }
    }

    func zoom(by delta: Double) {
        mapView.setZoomLevel(mapView.zoomLevel + delta, animated: true)
    }

    /// CarPlay panning (direction buttons).
    func pan(dx: CGFloat, dy: CGFloat) {
        stopFollowing()
        let center = CGPoint(x: mapView.bounds.midX + dx, y: mapView.bounds.midY + dy)
        mapView.setCenter(mapView.convert(center, toCoordinateFrom: mapView), animated: true)
    }

    /// CarPlay touch-screen panning.
    func beginPanGesture() { stopFollowing(); panAnchorTranslation = .zero }
    func updatePanGesture(translation: CGPoint) {
        let delta = CGPoint(x: translation.x - panAnchorTranslation.x, y: translation.y - panAnchorTranslation.y)
        panAnchorTranslation = translation
        let center = CGPoint(x: mapView.bounds.midX - delta.x, y: mapView.bounds.midY - delta.y)
        mapView.setCenter(mapView.convert(center, toCoordinateFrom: mapView), animated: false)
    }

    private func stopFollowing() {
        mapView.setUserTrackingMode(.none, animated: false, completionHandler: nil)
        isFollowing = false
    }

    private func applyThreeDimensional(animated: Bool) {
        guard isViewLoaded else { return }
        mapView.style?.layer(withIdentifier: StyleIDs.buildingsExtrusion)?.isVisible = threeDimensional
        let camera = mapView.camera
        let navigating = container.store.snapshot.phase == .navigating
        let policy = CameraPolicy(threeDimensional: threeDimensional)
        camera.pitch = navigating ? policy.followPitch : (threeDimensional ? policy.browsePitch : 0)
        mapView.setCamera(camera, animated: animated)
    }

    private func applyCategoryVisibility() {
        guard styleIsLoaded, let style = mapView.style else { return }
        for category in BlipCategory.allCases where category != .personal {
            style.layer(withIdentifier: category.styleLayerID)?.isVisible = !hiddenCategories.contains(category)
        }
        style.layer(withIdentifier: StyleIDs.airportLayer)?.isVisible = !hiddenCategories.contains(.places)
    }

    private func reloadStyleIfNeeded() {
        guard isViewLoaded else { return }
        let url = container.styleLoader.styleURL(theme: theme, language: language)
        guard url != loadedStyleURL else { return }
        loadedStyleURL = url
        styleIsLoaded = false
        mapView.styleURL = url
    }

    // MARK: MLNMapViewDelegate

    func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        for name in BlipImages.allNames {
            if let image = BlipImages.image(named: name) { style.setImage(image, forName: name) }
        }
        styleIsLoaded = true
        applyCategoryVisibility()
        applyThreeDimensional(animated: false)
        lastRenderedRouteID = nil
        renderRoutes(container.store.snapshot, force: true)
        renderMarkers()
        if isFollowing { recenter() }
    }

    /// Fallback for any image a style references before registration completes.
    func mapView(_ mapView: MLNMapView, didFailToLoadImage imageName: String) -> UIImage? {
        BlipImages.image(named: imageName)
    }

    func mapView(_ mapView: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
        annotation is MLNUserLocation ? PlayerPuckView() : nil
    }

    func mapView(_ mapView: MLNMapView, didChange mode: MLNUserTrackingMode, animated: Bool) {
        if mode == .none { isFollowing = false }
    }

    // MARK: iPhone gestures

    private func installGestures(on map: MLNMapView) {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        for recognizer in map.gestureRecognizers ?? [] {
            if let t = recognizer as? UITapGestureRecognizer, t.numberOfTapsRequired == 2 { tap.require(toFail: t) }
        }
        map.addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        press.minimumPressDuration = 0.5
        map.addGestureRecognizer(press)
    }

    @objc private func recenterRequested() { recenter() }

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        let point = g.location(in: mapView)
        let rect = CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32)
        let layers = Set(StyleIDs.poiLayers + [StyleIDs.airportLayer, StyleIDs.markerLayer])
        guard let feature = mapView.visibleFeatures(in: rect, styleLayerIdentifiers: layers).first else { return }
        let nameKey = language == .arabic ? "name:ar" : "name:en"
        let title = (feature.attribute(forKey: nameKey) as? String) ?? (feature.attribute(forKey: "name") as? String)
            ?? (feature.attribute(forKey: "title") as? String)
        var kind = (feature.attribute(forKey: "subclass") as? String).flatMap(BlipKind.kind(forSubclass:))
        if kind == nil, let raw = feature.attribute(forKey: "kind") as? String { kind = BlipKind(rawValue: raw) }
        if kind == nil, feature.attribute(forKey: "iata") != nil || feature.attribute(forKey: "icao") != nil { kind = .airport }
        let c = feature.coordinate
        onSelect?(MapSelection(title: title, kind: kind, coordinate: Coordinate(latitude: c.latitude, longitude: c.longitude), isDroppedPin: false))
    }

    @objc private func handleLongPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        let c = mapView.convert(g.location(in: mapView), toCoordinateFrom: mapView)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onSelect?(MapSelection(title: nil, kind: .customMarker, coordinate: Coordinate(latitude: c.latitude, longitude: c.longitude), isDroppedPin: true))
    }
}
