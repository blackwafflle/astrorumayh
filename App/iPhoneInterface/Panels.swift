import SwiftUI
import GeoCore
import AppCore
import RoutingEngine
import SearchEngine
import Persistence
import NavigationEngine
import SharedNavigationState
import IconSystem

// MARK: - Index sidebar

/// Map Index: expandable categories, each toggling its blips on the map, plus saved places.
struct IndexSidebar: View {
    @Bindable var model: PhoneViewModel
    @State private var expanded: Set<BlipCategory> = [.personal]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.strings(.index).uppercased())
                .font(HUD.heading(15)).tracking(1.5)
                .padding(.horizontal, 12).padding(.vertical, 10)
            Divider().overlay(HUD.edge)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(BlipCategory.allCases, id: \.self) { category in
                        categoryRow(category)
                        if expanded.contains(category) { categoryContents(category) }
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .frame(width: 250)
        .frame(maxHeight: 520)
        .hudPanel()
        .padding(.top, 60)
    }

    private func categoryRow(_ category: BlipCategory) -> some View {
        let visible = category == .personal || !model.settings.hiddenCategories.contains(category)
        return HStack(spacing: 8) {
            Button {
                if expanded.contains(category) { expanded.remove(category) } else { expanded.insert(category) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: expanded.contains(category) ? "chevron.down" : "chevron.forward")
                        .font(.system(size: 11, weight: .bold)).frame(width: 12)
                    Rectangle().fill(Color(hex: category.rimHex)).frame(width: 3, height: 18)
                    Text(category.title(model.language).uppercased()).font(HUD.heading(13)).tracking(0.8)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            if category != .personal {
                Button {
                    if visible { model.settings.hiddenCategories.insert(category) } else { model.settings.hiddenCategories.remove(category) }
                    model.settingsChanged()
                } label: {
                    Image(systemName: visible ? "eye" : "eye.slash").foregroundStyle(visible ? HUD.text : HUD.dim)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(category.title(model.language))
            }
        }
        .padding(.horizontal, 12).frame(height: 36)
    }

    @ViewBuilder private func categoryContents(_ category: BlipCategory) -> some View {
        if category == .personal {
            if model.settings.savedPlaces.isEmpty {
                Text("—").font(HUD.body(13)).foregroundStyle(HUD.dim).padding(.leading, 44)
            }
            ForEach(model.settings.savedPlaces) { place in
                Button { model.choose(place) } label: { blipRow(place.kind, title: place.name) }.buttonStyle(.plain)
            }
        } else {
            ForEach(category.kinds, id: \.self) { kind in
                Button {
                    model.searchText = kind.title(model.language)
                    model.panel = .search
                    model.submitSearch()
                } label: { blipRow(kind, title: kind.title(model.language)) }
                .buttonStyle(.plain)
            }
        }
    }

    private func blipRow(_ kind: BlipKind, title: String) -> some View {
        HStack(spacing: 10) {
            Image(kind.imageName()).resizable().scaledToFit().frame(width: 24, height: 24)
            Text(title).font(HUD.body(14)).lineLimit(1)
            Spacer()
        }
        .padding(.leading, 34).padding(.trailing, 12).frame(height: 32)
        .contentShape(Rectangle())
    }
}

// MARK: - Search

struct SearchPanel: View {
    @Bindable var model: PhoneViewModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(HUD.dim)
                TextField(model.strings(.searchPlaceholder), text: $model.searchText)
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit { model.submitSearch() }
                    .autocorrectionDisabled()
                    .foregroundStyle(HUD.text)
                if model.isSearching { ProgressView().tint(HUD.text) }
                Button(model.strings(.close)) { model.panel = .none }.font(HUD.body(14)).foregroundStyle(HUD.accent)
            }
            .padding(.horizontal, 12).frame(height: 48)
            Divider().overlay(HUD.edge)
            List {
                ForEach(model.localMatches) { saved in
                    Button { model.choose(saved) } label: { row(kind: saved.kind, title: saved.name, subtitle: saved.address) }
                        .listRowBackground(Color.clear)
                }
                ForEach(model.searchResults) { place in
                    Button { model.choose(place) } label: {
                        row(kind: place.kind ?? .customMarker, title: place.name, subtitle: place.address, coordinate: place.coordinate)
                    }
                    .listRowBackground(Color.clear)
                }
                if let message = model.searchMessage {
                    Text(message).foregroundStyle(HUD.dim).listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            Text(model.strings(.attribution)).font(.system(size: 10)).foregroundStyle(HUD.dim).padding(6)
        }
        .hudPanel()
        .padding(10)
        .onAppear { focused = true }
    }

    private func row(kind: BlipKind, title: String, subtitle: String?, coordinate: Coordinate? = nil) -> some View {
        HStack(spacing: 10) {
            Image(kind.imageName()).resizable().scaledToFit().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(HUD.body(15)).foregroundStyle(HUD.text).lineLimit(1)
                if let subtitle { Text(subtitle).font(.system(size: 12)).foregroundStyle(HUD.dim).lineLimit(1) }
            }
            Spacer()
            if let coordinate, let here = model.snapshot.lastLocation?.coordinate {
                Text(model.distances.short(Geo.distance(here, coordinate))).font(HUD.figure(13)).foregroundStyle(HUD.dim)
            }
        }
    }
}

// MARK: - Selected place

struct PlaceCard: View {
    @Bindable var model: PhoneViewModel

    var body: some View {
        if let place = model.selected {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image((place.kind ?? .customMarker).imageName(selected: true)).resizable().scaledToFit().frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.title).font(HUD.body(17)).lineLimit(2)
                        if let subtitle = place.subtitle { Text(subtitle).font(.system(size: 12)).foregroundStyle(HUD.dim).lineLimit(2) }
                        if let here = model.snapshot.lastLocation?.coordinate {
                            Text(model.distances.short(Geo.distance(here, place.coordinate))).font(HUD.figure(13)).foregroundStyle(HUD.accent)
                        }
                    }
                    Spacer()
                    Button { model.selected = nil } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)) }
                        .buttonStyle(.plain).accessibilityLabel(model.strings(.close))
                }
                HStack(spacing: 8) {
                    if model.snapshot.phase == .navigating {
                        HUDTextButton(title: model.strings(.addStop)) { model.addSelectedAsStop() }
                        HUDTextButton(title: model.strings(.changeDestination), prominent: true) { model.makeSelectedDestination() }
                    } else {
                        HUDTextButton(title: model.strings(.navigate), prominent: true) { model.routeToSelected() }
                        if let id = place.savedPlaceID {
                            HUDTextButton(title: model.strings(.remove)) { model.removeSaved(id) }
                        } else {
                            Menu {
                                Button(model.strings(.save)) { model.saveSelected(as: .saved) }
                                Button(model.strings(.home)) { model.saveSelected(as: .home) }
                                Button(BlipKind.customMarker.title(model.language)) { model.saveSelected(as: .customMarker) }
                            } label: {
                                Text(model.strings(.save).uppercased()).font(HUD.heading(14)).tracking(0.8)
                                    .padding(.horizontal, 14).frame(minHeight: 40)
                                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: HUD.corner))
                            }
                        }
                    }
                }
            }
            .padding(12)
            .hudPanel()
        }
    }
}

// MARK: - Route preview

struct RoutePreviewPanel: View {
    @Bindable var model: PhoneViewModel

    var body: some View {
        let s = model.snapshot
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text((s.destination?.name ?? model.strings(.droppedPin)).uppercased()).font(HUD.heading(15)).tracking(0.8).lineLimit(1)
                Spacer()
                Picker("", selection: Binding(get: { model.travelMode }, set: { model.setTravelMode($0) })) {
                    Text(model.strings(.driving)).tag(TravelMode.driving)
                    Text(model.strings(.walking)).tag(TravelMode.walking)
                }
                .pickerStyle(.segmented).frame(width: 150)
            }
            if s.isRequestingRoutes {
                HStack { ProgressView().tint(HUD.text); Text(model.strings(.searching)).foregroundStyle(HUD.dim) }
            } else if let error = s.lastError {
                Text(message(for: error)).foregroundStyle(HUD.warning)
            } else {
                ForEach(s.candidateRoutes) { route in
                    Button { model.container.store.selectRoute(id: route.id) } label: { routeRow(route, selected: route.id == s.selectedRouteID) }
                        .buttonStyle(.plain)
                }
                Text(model.strings(.noLiveTraffic)).font(.system(size: 11)).foregroundStyle(HUD.dim)
            }
            HStack(spacing: 8) {
                HUDTextButton(title: model.strings(.cancel)) { model.end() }
                HUDTextButton(title: model.strings(.startNavigation), prominent: true) { model.start() }
                    .disabled(s.selectedRouteID == nil)
            }
        }
        .padding(12)
        .hudPanel()
    }

    private func routeRow(_ route: Route, selected: Bool) -> some View {
        HStack {
            Rectangle().fill(selected ? HUD.accent : HUD.dim).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.distances.duration(route.expectedTravelTime)).font(HUD.figure(20))
                if let via = route.majorRoadNames.first {
                    Text("\(model.strings(.viaRoute)) \(via)").font(.system(size: 12)).foregroundStyle(HUD.dim).lineLimit(1)
                }
            }
            Spacer()
            Text(model.distances.short(route.distance)).font(HUD.figure(15)).foregroundStyle(HUD.dim)
        }
        .frame(height: 46)
        .contentShape(Rectangle())
    }

    private func message(for issue: NavigationIssue) -> String {
        switch issue {
        case .locationUnavailable: return model.strings(.locationPermissionNeeded)
        case .noRoute, .provider: return model.strings(.noRouteFound)
        case .offline: return model.strings(.offlineRouteUnavailable)
        }
    }
}

// MARK: - Guidance

struct ManeuverBanner: View {
    @Bindable var model: PhoneViewModel

    var body: some View {
        let s = model.snapshot
        let formatter = InstructionFormatter(language: model.language)
        HStack(spacing: 12) {
            if let m = s.nextManeuver {
                Image(systemName: m.kind.direction.symbolName)
                    .font(.system(size: 34, weight: .bold))
                    .frame(width: 52)
                    .environment(\.layoutDirection, .leftToRight) // arrows are physical directions
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.distances.short(s.progress?.distanceToNextManeuver ?? 0)).font(HUD.figure(28))
                    Text(formatter.bannerText(for: m)).font(HUD.body(16)).lineLimit(2)
                }
            } else {
                ProgressView().tint(HUD.text)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .hudPanel()
        .overlay(alignment: .bottomLeading) {
            if s.isRerouting { statusTag(model.strings(.rerouting)) }
            else if s.lastError == .offline { statusTag(model.strings(.offlineRouteUnavailable)) }
            else if s.gpsQuality == .unusable { statusTag(model.strings(.gpsWeak)) }
        }
        .accessibilityElement(children: .combine)
    }

    private func statusTag(_ text: String) -> some View {
        Text(text.uppercased()).font(HUD.heading(11)).tracking(0.8)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(HUD.warning, in: RoundedRectangle(cornerRadius: 3)).foregroundStyle(.black)
            .offset(x: 12, y: 10)
    }
}

struct TripStrip: View {
    @Bindable var model: PhoneViewModel

    var body: some View {
        let p = model.snapshot.progress
        HStack(spacing: 16) {
            metric(model.strings(.eta), p.map { model.distances.clockTime($0.estimatedArrival(from: Date())) } ?? "—")
            metric(model.strings(.remaining), p.map { model.distances.duration($0.timeRemaining) } ?? "—")
            metric("", p.map { model.distances.short($0.distanceRemaining) } ?? "—")
            Spacer()
            HUDTextButton(title: model.strings(.end)) { model.end() }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .hudPanel()
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(HUD.figure(20))
            Text(label.uppercased()).font(HUD.heading(10)).tracking(0.8).foregroundStyle(HUD.dim)
        }
    }
}

struct ArrivalCard: View {
    @Bindable var model: PhoneViewModel
    var body: some View {
        HStack {
            Image(BlipKind.destination.imageName(selected: true)).resizable().scaledToFit().frame(width: 36, height: 44)
            VStack(alignment: .leading) {
                Text(model.strings(.arrived).uppercased()).font(HUD.heading(15)).tracking(0.8)
                if let name = model.snapshot.destination?.name { Text(name).font(HUD.body(14)).foregroundStyle(HUD.dim) }
            }
            Spacer()
            HUDTextButton(title: model.strings(.close), prominent: true) { model.end() }
        }
        .padding(12)
        .hudPanel()
    }
}

extension Color {
    init(hex: String) {
        let v = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
