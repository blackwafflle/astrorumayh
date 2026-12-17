import Foundation
import AppCore

/// Every map blip the app can draw. Artwork is ORIGINAL to this project (see design/ICON_SYSTEM.md):
/// a pointy-top hexagon badge with a dark core, a category-coloured rim and a light glyph.
/// No icon is traced from, or intended to replicate, any commercial game's assets.
public enum BlipKind: String, CaseIterable, Codable, Sendable {
    // Personal
    case home, vehicle, saved, customMarker = "custom", waypoint, destination
    // Vehicle services
    case fuel, evCharging = "ev", repair, carWash = "carwash", parking
    // Food & drink
    case restaurant, fastFood = "fastfood", cafe
    // Shopping & personal care
    case clothing, barber, convenience, supermarket
    // Health & money
    case hospital, pharmacy, atm
    // Leisure & lodging
    case gym, golf, hotel, entertainment
    // Places & transport
    case landmark, mosque, airport, transit

    /// Asset / style image name for the given state, e.g. `blip.fuel` / `blip.fuel.selected`.
    public func imageName(selected: Bool = false) -> String {
        selected ? "blip.\(rawValue).selected" : "blip.\(rawValue)"
    }

    public var category: BlipCategory {
        switch self {
        case .home, .vehicle, .saved, .customMarker, .waypoint, .destination: return .personal
        case .fuel, .evCharging, .repair, .carWash, .parking: return .vehicle
        case .restaurant, .fastFood, .cafe: return .food
        case .clothing, .barber, .convenience, .supermarket: return .shopping
        case .hospital, .pharmacy, .atm: return .services
        case .gym, .golf, .hotel, .entertainment: return .leisure
        case .landmark, .mosque, .airport, .transit: return .places
        }
    }

    public func title(_ language: AppLanguage) -> String {
        let t = Self.titles[self] ?? (rawValue, rawValue)
        return language == .arabic ? t.1 : t.0
    }

    private static let titles: [BlipKind: (String, String)] = [
        .home: ("Home", "المنزل"), .vehicle: ("Parked vehicle", "مكان السيارة"), .saved: ("Saved place", "مكان محفوظ"),
        .customMarker: ("Marker", "علامة"), .waypoint: ("Waypoint", "نقطة طريق"), .destination: ("Destination", "الوجهة"),
        .fuel: ("Gas station", "محطة وقود"), .evCharging: ("EV charging", "شحن كهربائي"), .repair: ("Vehicle repair", "صيانة سيارات"),
        .carWash: ("Car wash", "مغسلة سيارات"), .parking: ("Parking", "مواقف"),
        .restaurant: ("Restaurant", "مطعم"), .fastFood: ("Fast food", "وجبات سريعة"), .cafe: ("Café", "مقهى"),
        .clothing: ("Clothing", "ملابس"), .barber: ("Barber", "حلاق"), .convenience: ("Convenience store", "بقالة"),
        .supermarket: ("Supermarket", "سوبرماركت"),
        .hospital: ("Hospital", "مستشفى"), .pharmacy: ("Pharmacy", "صيدلية"), .atm: ("ATM", "صراف آلي"),
        .gym: ("Gym", "نادٍ رياضي"), .golf: ("Golf", "غولف"), .hotel: ("Hotel", "فندق"), .entertainment: ("Entertainment", "ترفيه"),
        .landmark: ("Landmark", "معلم"), .mosque: ("Mosque", "مسجد"), .airport: ("Airport", "مطار"), .transit: ("Public transport", "نقل عام"),
    ]

    /// OSM tag values (`amenity`, `shop`, `leisure`, `tourism`, `railway`…) as exposed in the
    /// OpenMapTiles `poi.subclass` attribute. Shared by the style generator and the tap handler.
    public var openMapTilesSubclasses: [String] {
        switch self {
        case .fuel: return ["fuel"]
        case .evCharging: return ["charging_station"]
        case .repair: return ["car_repair", "tyres", "car_parts"]
        case .carWash: return ["car_wash"]
        case .parking: return ["parking", "parking_entrance"]
        case .restaurant: return ["restaurant", "food_court"]
        case .fastFood: return ["fast_food"]
        case .cafe: return ["cafe", "coffee", "tea"]
        case .clothing: return ["clothes", "fashion", "shoes", "boutique"]
        case .barber: return ["hairdresser", "beauty", "barber"]
        case .convenience: return ["convenience", "kiosk"]
        case .supermarket: return ["supermarket", "mall", "department_store"]
        case .hospital: return ["hospital", "clinic"]
        case .pharmacy: return ["pharmacy", "chemist"]
        case .atm: return ["atm", "bank", "bureau_de_change"]
        case .gym: return ["fitness_centre", "sports_centre"]
        case .golf: return ["golf_course", "golf", "miniature_golf"]
        case .hotel: return ["hotel", "motel", "guest_house", "hostel", "apartment"]
        case .entertainment: return ["cinema", "theatre", "theme_park", "amusement_arcade", "bowling_alley", "water_park", "zoo", "stadium"]
        case .landmark: return ["attraction", "monument", "museum", "viewpoint", "memorial", "castle", "artwork"]
        // OpenMapTiles' poi layer has no `religion` attribute; in Saudi Arabia public places of
        // worship are mosques. A custom tile build adding `religion` is required for global accuracy
        // (documented in docs/KNOWN_LIMITATIONS.md).
        case .mosque: return ["place_of_worship"]
        case .transit: return ["station", "subway", "bus_station", "halt", "tram_stop"]
        case .airport: return [] // drawn from the `aerodrome_label` layer
        case .home, .vehicle, .saved, .customMarker, .waypoint, .destination: return []
        }
    }

    /// Kinds drawn from vector-tile POIs (as opposed to user data).
    public static var tilePOIKinds: [BlipKind] {
        allCases.filter { !$0.openMapTilesSubclasses.isEmpty }
    }

    /// Reverse lookup used when the user taps a rendered POI.
    public static func kind(forSubclass subclass: String) -> BlipKind? {
        subclassIndex[subclass]
    }

    private static let subclassIndex: [String: BlipKind] = {
        var map: [String: BlipKind] = [:]
        for kind in allCases { for s in kind.openMapTilesSubclasses where map[s] == nil { map[s] = kind } }
        return map
    }()
}

/// Groups shown in the Index sidebar. Toggling a category toggles its map layer.
public enum BlipCategory: String, CaseIterable, Codable, Sendable {
    case personal, vehicle, food, shopping, services, leisure, places

    public var kinds: [BlipKind] { BlipKind.allCases.filter { $0.category == self } }

    public func title(_ language: AppLanguage) -> String {
        switch (self, language) {
        case (.personal, .english): return "Personal"
        case (.personal, .arabic): return "شخصي"
        case (.vehicle, .english): return "Vehicle"
        case (.vehicle, .arabic): return "السيارة"
        case (.food, .english): return "Food & drink"
        case (.food, .arabic): return "مطاعم ومشروبات"
        case (.shopping, .english): return "Shopping"
        case (.shopping, .arabic): return "تسوق"
        case (.services, .english): return "Health & money"
        case (.services, .arabic): return "صحة ومال"
        case (.leisure, .english): return "Leisure & stay"
        case (.leisure, .arabic): return "ترفيه وإقامة"
        case (.places, .english): return "Places & transport"
        case (.places, .arabic): return "معالم ونقل"
        }
    }

    /// Rim colour (hex) — mirrors design/tokens.json `blip.categories`.
    public var rimHex: String {
        switch self {
        case .personal: return "#F4F1EA"
        case .vehicle: return "#F2A93B"
        case .food: return "#FF7A59"
        case .shopping: return "#5EB8FF"
        case .services: return "#FF5A6A"
        case .leisure: return "#FFD34D"
        case .places: return "#3CCB9A"
        }
    }

    /// Style layer id that renders this category's tile POIs (see tools/build_style.py).
    public var styleLayerID: String { "blips-\(rawValue)" }
}
