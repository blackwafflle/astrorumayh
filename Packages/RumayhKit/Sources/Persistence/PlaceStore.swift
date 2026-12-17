import Foundation
import GeoCore
import Privacy
import IconSystem

public struct SavedPlace: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var coordinate: Coordinate
    public var kind: BlipKind
    public var address: String?
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, coordinate: Coordinate, kind: BlipKind = .saved, address: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
        self.kind = kind
        self.address = address
        self.createdAt = createdAt
    }
}

public struct HistoryEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var coordinate: Coordinate
    public var date: Date
    public init(id: UUID = UUID(), name: String, coordinate: Coordinate, date: Date = Date()) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
        self.date = date
    }
}

/// Everything the app persists. Small, so a single JSON document is the simplest correct store.
public struct PersistedState: Codable, Equatable, Sendable {
    public var places: [SavedPlace] = []
    public var history: [HistoryEntry] = []
    public var privacy = PrivacySettings()
    public var preferences = Preferences()
    public init() {}
}

public struct Preferences: Codable, Equatable, Sendable {
    public var language: String = "system"   // LanguagePreference raw value
    public var theme: String = "auto"        // MapThemePreference raw value
    public var voiceMuted = false
    public var threeDimensional = true
    public var hiddenCategories: [String] = []
    public init() {}
}

/// Actor-isolated JSON store with atomic, file-protected writes.
public actor PlaceStore {
    private let fileURL: URL?
    private var state: PersistedState

    /// - Parameter fileURL: nil keeps everything in memory (tests, previews).
    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder.iso.decode(PersistedState.self, from: data) {
            state = decoded
        } else {
            state = PersistedState()
        }
    }

    public func snapshot() -> PersistedState { state }

    // Places
    public func places() -> [SavedPlace] { state.places }

    public func upsert(_ place: SavedPlace) throws {
        // Home and parked vehicle are singletons.
        if place.kind == .home || place.kind == .vehicle {
            state.places.removeAll { $0.kind == place.kind && $0.id != place.id }
        }
        if let i = state.places.firstIndex(where: { $0.id == place.id }) { state.places[i] = place } else { state.places.append(place) }
        try persist()
    }

    public func removePlace(id: UUID) throws {
        state.places.removeAll { $0.id == id }
        try persist()
    }

    // History (opt-in only)
    public func recordDestination(name: String, coordinate: Coordinate, now: Date = Date()) throws {
        guard state.privacy.historyEnabled else { return }
        state.history.removeAll { Geo.distance($0.coordinate, coordinate) < 30 }
        state.history.insert(HistoryEntry(name: name, coordinate: coordinate, date: now), at: 0)
        if state.history.count > 50 { state.history.removeLast(state.history.count - 50) }
        try purgeExpired(now: now)
    }

    public func history(now: Date = Date()) -> [HistoryEntry] {
        state.history.filter { !LocationPrivacy.isExpired($0.date, retentionDays: state.privacy.historyRetentionDays, now: now) }
    }

    public func deleteAllHistory() throws {
        state.history.removeAll()
        try persist()
    }

    public func purgeExpired(now: Date = Date()) throws {
        let days = state.privacy.historyRetentionDays
        state.history.removeAll { LocationPrivacy.isExpired($0.date, retentionDays: days, now: now) }
        try persist()
    }

    // Settings
    public func updatePrivacy(_ change: @Sendable (inout PrivacySettings) -> Void) throws {
        change(&state.privacy)
        if !state.privacy.historyEnabled { state.history.removeAll() } // turning history off deletes it
        try persist()
    }

    public func updatePreferences(_ change: @Sendable (inout Preferences) -> Void) throws {
        change(&state.preferences)
        try persist()
    }

    private func persist() throws {
        guard let fileURL else { return }
        let data = try JSONEncoder.iso.encode(state)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: fileURL, options: [.atomic])
        #endif
    }
}

extension JSONEncoder {
    static let iso: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e }()
}
extension JSONDecoder {
    static let iso: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}
