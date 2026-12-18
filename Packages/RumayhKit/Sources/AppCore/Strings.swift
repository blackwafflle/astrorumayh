import Foundation

/// In-app string table (English + Arabic). Kept in code rather than .strings files so the
/// in-app language override applies identically to SwiftUI, CarPlay templates and speech,
/// and so every key is checked for both languages by unit tests.
public enum StringKey: String, CaseIterable, Sendable {
    case appName
    case index, search, searchPlaceholder, recenter, mode2D, mode3D, settings, close
    case navigate, startNavigation, endNavigation, cancel, save, saved, remove, routes
    case setWaypoint, droppedPin, yourLocation, unnamedPlace
    case driving, walking
    case eta, remaining, arrival, arrived, rerouting, offlineRouteUnavailable, gpsWeak
    case noRouteFound, searchNoResults, searching, locationPermissionNeeded, openSettings
    case voiceOn, voiceOff, theme, themeAuto, themeDay, themeNight, language, languageSystem
    case history, historyEnabled, deleteHistory, historyDeleted, privacy, attribution
    case simulationBadge, simulationMode, places, categories, home, parkedVehicle, rememberParking
    case noLiveTraffic, estimatedHeightsNote, viaRoute, addStop, changeDestination, pan
    case zoomIn, zoomOut, mute, unmute, end, go, overview
}

public struct Strings: Sendable {
    public let language: AppLanguage
    public init(_ language: AppLanguage) { self.language = language }

    public func callAsFunction(_ key: StringKey) -> String { text(key) }

    public func text(_ key: StringKey) -> String {
        let table = language == .arabic ? Self.arabic : Self.english
        return table[key] ?? Self.english[key] ?? key.rawValue
    }

    public static func hasCompleteTable(for language: AppLanguage) -> Bool {
        let table = language == .arabic ? arabic : english
        return StringKey.allCases.allSatisfy { table[$0] != nil }
    }

    static let english: [StringKey: String] = [
        .appName: "AstroRumayh",
        .index: "Index", .search: "Search", .searchPlaceholder: "Search places or addresses",
        .recenter: "Recenter", .mode2D: "2D", .mode3D: "3D", .settings: "Settings", .close: "Close",
        .navigate: "Navigate", .startNavigation: "Start", .endNavigation: "End navigation", .cancel: "Cancel",
        .save: "Save", .saved: "Saved", .remove: "Remove", .routes: "Routes",
        .setWaypoint: "Set waypoint", .droppedPin: "Dropped pin", .yourLocation: "Your location",
        .unnamedPlace: "Unnamed place",
        .driving: "Drive", .walking: "Walk",
        .eta: "Arrival", .remaining: "Remaining", .arrival: "Arrival", .arrived: "You have arrived",
        .rerouting: "Rerouting…", .offlineRouteUnavailable: "No connection — keeping last route",
        .gpsWeak: "Weak GPS signal",
        .noRouteFound: "No route found", .searchNoResults: "No results", .searching: "Searching…",
        .locationPermissionNeeded: "Location access is needed for navigation.", .openSettings: "Open Settings",
        .voiceOn: "Voice on", .voiceOff: "Voice off", .theme: "Map theme", .themeAuto: "Automatic",
        .themeDay: "Day", .themeNight: "Night", .language: "Language", .languageSystem: "System",
        .history: "Navigation history", .historyEnabled: "Keep recent destinations",
        .deleteHistory: "Delete history", .historyDeleted: "History deleted", .privacy: "Privacy",
        .attribution: "Map data © OpenStreetMap contributors",
        .simulationBadge: "SIMULATED GPS", .simulationMode: "Simulated GPS (development)",
        .places: "Places", .categories: "Categories", .home: "Home", .parkedVehicle: "Parked vehicle",
        .rememberParking: "Remember where I park (when CarPlay disconnects)",
        .noLiveTraffic: "Times estimated without live traffic",
        .estimatedHeightsNote: "Some building heights are estimated",
        .viaRoute: "via", .addStop: "Add stop", .changeDestination: "Change destination", .pan: "Pan",
        .zoomIn: "Zoom in", .zoomOut: "Zoom out", .mute: "Mute", .unmute: "Unmute", .end: "End", .go: "Go",
        .overview: "Overview",
    ]

    static let arabic: [StringKey: String] = [
        .appName: "أسترو رميح",
        .index: "الفهرس", .search: "بحث", .searchPlaceholder: "ابحث عن مكان أو عنوان",
        .recenter: "توسيط", .mode2D: "ثنائي", .mode3D: "ثلاثي", .settings: "الإعدادات", .close: "إغلاق",
        .navigate: "انتقال", .startNavigation: "ابدأ", .endNavigation: "إنهاء الملاحة", .cancel: "إلغاء",
        .save: "حفظ", .saved: "المحفوظة", .remove: "حذف", .routes: "المسارات",
        .setWaypoint: "تعيين نقطة", .droppedPin: "دبوس", .yourLocation: "موقعك",
        .unnamedPlace: "مكان بلا اسم",
        .driving: "قيادة", .walking: "مشي",
        .eta: "الوصول", .remaining: "المتبقي", .arrival: "الوصول", .arrived: "لقد وصلت",
        .rerouting: "جارٍ إعادة التوجيه…", .offlineRouteUnavailable: "لا يوجد اتصال — الإبقاء على المسار الأخير",
        .gpsWeak: "إشارة GPS ضعيفة",
        .noRouteFound: "لم يتم العثور على مسار", .searchNoResults: "لا توجد نتائج", .searching: "جارٍ البحث…",
        .locationPermissionNeeded: "يلزم الوصول إلى الموقع للملاحة.", .openSettings: "فتح الإعدادات",
        .voiceOn: "الصوت مفعّل", .voiceOff: "الصوت متوقف", .theme: "مظهر الخريطة", .themeAuto: "تلقائي",
        .themeDay: "نهاري", .themeNight: "ليلي", .language: "اللغة", .languageSystem: "لغة النظام",
        .history: "سجل الملاحة", .historyEnabled: "الاحتفاظ بالوجهات الأخيرة",
        .deleteHistory: "حذف السجل", .historyDeleted: "تم حذف السجل", .privacy: "الخصوصية",
        .attribution: "بيانات الخريطة © مساهمو OpenStreetMap",
        .simulationBadge: "GPS محاكى", .simulationMode: "محاكاة GPS (للتطوير)",
        .places: "الأماكن", .categories: "الفئات", .home: "المنزل", .parkedVehicle: "مكان السيارة",
        .rememberParking: "تذكّر مكان الوقوف (عند فصل CarPlay)",
        .noLiveTraffic: "الأوقات تقديرية بدون حركة مرور مباشرة",
        .estimatedHeightsNote: "بعض ارتفاعات المباني تقديرية",
        .viaRoute: "عبر", .addStop: "إضافة توقف", .changeDestination: "تغيير الوجهة", .pan: "تحريك",
        .zoomIn: "تكبير", .zoomOut: "تصغير", .mute: "كتم", .unmute: "إلغاء الكتم", .end: "إنهاء", .go: "انطلق",
        .overview: "نظرة عامة",
    ]
}
