import SwiftUI
import MapLibre
import GeoCore
import AppCore
import RoutingEngine
import SharedNavigationState
import MapStyle
import IconSystem

struct RootView: View {
    @Bindable var model: PhoneViewModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            MapContainer(model: model).ignoresSafeArea()

            VStack(spacing: 8) {
                topArea
                Spacer(minLength: 0)
                bottomArea
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            HStack(alignment: .top, spacing: 0) {
                if model.panel == .index { IndexSidebar(model: model).transition(.move(edge: .leading)) }
                Spacer(minLength: 0)
                MapControls(model: model).padding(.top, 120)
            }
            .padding(.horizontal, 10)

            if model.panel == .search { SearchPanel(model: model).transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.18), value: model.panel)
        .sheet(isPresented: Binding(get: { model.panel == .settings }, set: { if !$0 { model.panel = .none } })) {
            SettingsView(model: model)
        }
        .environment(\.layoutDirection, model.language.isRightToLeft ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: model.language.rawValue))
        .onChange(of: colorScheme, initial: true) { _, scheme in model.systemIsDark = scheme == .dark }
        .statusBarHidden(false)
    }

    @ViewBuilder private var topArea: some View {
        if model.snapshot.phase == .navigating {
            ManeuverBanner(model: model)
        } else {
            HStack(spacing: 8) {
                HUDIconButton(systemName: "list.bullet", label: model.strings(.index), active: model.panel == .index) {
                    model.panel = model.panel == .index ? .none : .index
                }
                Button { model.panel = .search } label: {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        Text(model.strings(.searchPlaceholder)).lineLimit(1)
                        Spacer()
                    }
                    .font(HUD.body(15))
                    .foregroundStyle(HUD.dim)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                }
                .hudPanel()
                HUDIconButton(systemName: "gearshape", label: model.strings(.settings)) { model.panel = .settings }
            }
        }
        if model.snapshot.isSimulatedLocation {
            Text(model.strings(.simulationBadge))
                .font(HUD.heading(12)).tracking(1.2)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(HUD.warning, in: RoundedRectangle(cornerRadius: 3))
                .foregroundStyle(.black)
                .accessibilityLabel(model.strings(.simulationMode))
        }
    }

    @ViewBuilder private var bottomArea: some View {
        switch model.snapshot.phase {
        case .navigating:
            if model.selected != nil { PlaceCard(model: model) }
            TripStrip(model: model)
        case .previewing:
            RoutePreviewPanel(model: model)
        case .arrived:
            ArrivalCard(model: model)
        case .idle:
            if model.selected != nil { PlaceCard(model: model) }
        }
    }
}

/// Bridges the shared MapViewController into SwiftUI.
struct MapContainer: UIViewControllerRepresentable {
    let model: PhoneViewModel

    func makeUIViewController(context: Context) -> MapViewController {
        let vc = MapViewController(presentation: .phone, container: model.container)
        vc.onSelect = { selection in model.handleMapSelection(selection) }
        vc.onFollowChange = { following in model.isFollowing = following }
        context.coordinator.controller = vc
        return vc
    }

    func updateUIViewController(_ vc: MapViewController, context: Context) {
        vc.language = model.language
        vc.theme = model.theme
        vc.threeDimensional = model.settings.threeDimensional
        vc.hiddenCategories = model.settings.hiddenCategories
        vc.extraMarkers = model.mapMarkers
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { weak var controller: MapViewController? }

    static func dismantleUIViewController(_ vc: MapViewController, coordinator: Coordinator) { vc.stop() }
}

/// Right-hand map controls. Recenter appears when the camera is no longer following.
struct MapControls: View {
    @Bindable var model: PhoneViewModel
    var body: some View {
        VStack(spacing: 8) {
            HUDIconButton(systemName: model.settings.threeDimensional ? "view.3d" : "view.2d",
                          label: model.settings.threeDimensional ? model.strings(.mode3D) : model.strings(.mode2D)) {
                model.settings.threeDimensional.toggle()
                model.settingsChanged()
            }
            if model.snapshot.phase == .navigating {
                HUDIconButton(systemName: model.snapshot.voiceMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                              label: model.snapshot.voiceMuted ? model.strings(.unmute) : model.strings(.mute)) { model.toggleVoice() }
            }
            if !model.isFollowing {
                HUDIconButton(systemName: "location.north.line.fill", label: model.strings(.recenter), active: true) {
                    NotificationCenter.default.post(name: .rmRecenter, object: nil)
                }
            }
        }
    }
}

extension Notification.Name {
    static let rmRecenter = Notification.Name("rm.recenter")
}
