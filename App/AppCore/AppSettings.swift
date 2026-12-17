import Foundation
import Observation
import AppCore
import MapStyle
import IconSystem
import Persistence

/// User preferences shared by every screen (observable for SwiftUI; read by CarPlay).
@MainActor
@Observable
final class AppSettings {
    var languagePreference: LanguagePreference = .system
    var themePreference: MapThemePreference = .auto
    var threeDimensional = true
    var hiddenCategories: Set<BlipCategory> = []
    var historyEnabled = false
    var rememberParking = false
    var simulatedGPSEnabled = false
    var savedPlaces: [SavedPlace] = []

    var language: AppLanguage { languagePreference.resolved(systemPreferred: Locale.preferredLanguages) }
    var strings: Strings { Strings(language) }

    func apply(_ state: PersistedState) {
        languagePreference = LanguagePreference(rawValue: state.preferences.language) ?? .system
        themePreference = MapThemePreference(rawValue: state.preferences.theme) ?? .auto
        threeDimensional = state.preferences.threeDimensional
        hiddenCategories = Set(state.preferences.hiddenCategories.compactMap(BlipCategory.init(rawValue:)))
        historyEnabled = state.privacy.historyEnabled
        rememberParking = state.privacy.rememberParking
        savedPlaces = state.places
    }

    func reloadPlaces(from store: PlaceStore) async {
        savedPlaces = await store.places()
    }

    func persist(to store: PlaceStore) {
        let prefs = (languagePreference.rawValue, themePreference.rawValue, threeDimensional, hiddenCategories.map(\.rawValue).sorted())
        let privacy = (historyEnabled, rememberParking)
        Task {
            try? await store.updatePreferences {
                $0.language = prefs.0; $0.theme = prefs.1; $0.threeDimensional = prefs.2; $0.hiddenCategories = prefs.3
            }
            try? await store.updatePrivacy { $0.historyEnabled = privacy.0; $0.rememberParking = privacy.1 }
        }
    }
}
