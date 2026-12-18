import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import GeoCore
import Networking
import AppCore
import IconSystem

public struct Place: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var address: String?
    public var coordinate: Coordinate
    public var kind: BlipKind?
    /// Provider name, for attribution and debugging.
    public var source: String

    public init(id: String, name: String, address: String?, coordinate: Coordinate, kind: BlipKind?, source: String) {
        self.id = id
        self.name = name
        self.address = address
        self.coordinate = coordinate
        self.kind = kind
        self.source = source
    }
}

public struct SearchQuery: Sendable, Equatable {
    public var text: String
    public var near: Coordinate?
    public var language: AppLanguage
    public var limit: Int
    public init(text: String, near: Coordinate?, language: AppLanguage, limit: Int = 10) {
        self.text = text
        self.near = near
        self.language = language
        self.limit = limit
    }
}

public enum SearchError: Error, Equatable, Sendable {
    case offline, provider(String), emptyQuery
}

/// Geocoder abstraction (Nominatim, Pelias, commercial, or a future Saudi National Address adapter).
public protocol SearchProvider: Sendable {
    var name: String { get }
    func search(_ query: SearchQuery) async throws -> [Place]
    func reverse(_ coordinate: Coordinate, language: AppLanguage) async throws -> Place?
}

/// Arabic-aware normalisation for matching user input against names (saved places, categories,
/// de-duplication). Strips diacritics/tatweel, unifies alef/yeh/teh-marbuta forms, ASCII digits.
public enum ArabicTextNormalizer {
    public static func normalize(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for s in Numerals.asciiDigits(text).unicodeScalars {
            switch s.value {
            case 0x064B...0x065F, 0x0670, 0x0640: continue                        // tashkeel, superscript alef, tatweel
            case 0x0622, 0x0623, 0x0625, 0x0671: out.append(UnicodeScalar(0x0627)!) // آ أ إ ٱ → ا
            case 0x0649: out.append(UnicodeScalar(0x064A)!)                         // ى → ي
            case 0x0629: out.append(UnicodeScalar(0x0647)!)                         // ة → ه
            case 0x0624: out.append(UnicodeScalar(0x0648)!)                         // ؤ → و
            case 0x0626: out.append(UnicodeScalar(0x064A)!)                         // ئ → ي
            default: out.append(s)
            }
        }
        return String(out).lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    public static func matches(_ candidate: String, query: String) -> Bool {
        let q = normalize(query)
        guard !q.isEmpty else { return false }
        return normalize(candidate).contains(q)
    }
}

/// Maps a free-text query to a POI category (both languages), for "fuel", "محطة بنزين", etc.
public enum CategoryQuery {
    static let terms: [BlipKind: [String]] = [
        .fuel: ["gas station", "petrol", "fuel", "محطه وقود", "محطه بنزين", "بنزين", "وقود"],
        .evCharging: ["ev charging", "charging station", "شحن كهربائي", "شاحن"],
        .repair: ["car repair", "mechanic", "ورشه", "صيانه سيارات"],
        .carWash: ["car wash", "مغسله"],
        .parking: ["parking", "مواقف", "موقف سيارات"],
        .restaurant: ["restaurant", "مطعم", "مطاعم"],
        .fastFood: ["fast food", "burger", "وجبات سريعه"],
        .cafe: ["cafe", "coffee", "مقهى", "مقهي", "كافيه", "قهوه"],
        .clothing: ["clothing", "clothes", "ملابس"],
        .barber: ["barber", "حلاق", "صالون"],
        .convenience: ["convenience", "grocery", "بقاله", "تموينات"],
        .supermarket: ["supermarket", "هايبر", "سوبرماركت"],
        .gym: ["gym", "نادي رياضي", "جيم"],
        .golf: ["golf", "غولف", "جولف"],
        .hotel: ["hotel", "فندق", "فنادق"],
        .hospital: ["hospital", "مستشفي", "مستشفى"],
        .pharmacy: ["pharmacy", "صيدليه"],
        .atm: ["atm", "bank", "صراف", "بنك"],
        .mosque: ["mosque", "masjid", "مسجد", "جامع"],
        .airport: ["airport", "مطار"],
        .transit: ["metro", "bus station", "مترو", "محطه حافلات"],
    ]

    public static func category(for text: String) -> BlipKind? {
        let n = ArabicTextNormalizer.normalize(text)
        for (kind, words) in terms where words.contains(where: { ArabicTextNormalizer.normalize($0) == n }) { return kind }
        return nil
    }
}

// MARK: - Nominatim

/// Nominatim `/search` + `/reverse` (https://nominatim.org/release-docs/latest/api/).
/// The public OSMF instance allows ≤1 req/s and forbids autocomplete-as-you-type; production
/// must use a self-hosted or commercial instance. A rate limiter enforces the 1 req/s floor.
public struct NominatimSearchProvider: SearchProvider {
    public let name = "nominatim"
    private let baseURL: URL
    private let http: HTTPClient
    private let limiter: RateLimiter

    public init(baseURL: URL, http: HTTPClient, minimumInterval: TimeInterval = 1.0) {
        self.baseURL = baseURL
        self.http = http
        self.limiter = RateLimiter(minimumInterval: minimumInterval)
    }

    public func search(_ query: SearchQuery) async throws -> [Place] {
        let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw SearchError.emptyQuery }
        var items = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "format", value: "jsonv2"),
            URLQueryItem(name: "limit", value: String(query.limit)),
            URLQueryItem(name: "addressdetails", value: "1"),
            URLQueryItem(name: "namedetails", value: "1"),
            URLQueryItem(name: "accept-language", value: query.language.providerCode),
        ]
        if let near = query.near {
            let box = BoundingBox.around(LocationPrivacyShim.coarse(near), radius: 40_000)
            items.append(URLQueryItem(name: "viewbox", value: "\(box.southWest.longitude),\(box.northEast.latitude),\(box.northEast.longitude),\(box.southWest.latitude)"))
            items.append(URLQueryItem(name: "bounded", value: "0"))
        }
        let data = try await get("search", items)
        let results: [NominatimResult]
        do { results = try JSONDecoder().decode([NominatimResult].self, from: data) }
        catch { throw SearchError.provider("Unreadable search response") }
        return results.compactMap { $0.place(language: query.language) }
    }

    public func reverse(_ coordinate: Coordinate, language: AppLanguage) async throws -> Place? {
        let data = try await get("reverse", [
            URLQueryItem(name: "lat", value: String(coordinate.latitude)),
            URLQueryItem(name: "lon", value: String(coordinate.longitude)),
            URLQueryItem(name: "format", value: "jsonv2"),
            URLQueryItem(name: "zoom", value: "18"),
            URLQueryItem(name: "namedetails", value: "1"),
            URLQueryItem(name: "accept-language", value: language.providerCode),
        ])
        return (try? JSONDecoder().decode(NominatimResult.self, from: data))?.place(language: language)
    }

    private func get(_ path: String, _ items: [URLQueryItem]) async throws -> Data {
        var c = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        c.queryItems = items
        await limiter.waitTurn()
        do {
            return try await http.send(URLRequest(url: c.url!)).validated().body
        } catch let e as NetworkError where e.isConnectivityProblem {
            throw SearchError.offline
        } catch let e as NetworkError {
            throw SearchError.provider("\(e)")
        }
    }
}

struct NominatimResult: Decodable {
    var placeId: Int?
    var osmType: String?
    var osmId: Int?
    var lat: String
    var lon: String
    var name: String?
    var displayName: String?
    var category: String?
    var type: String?
    var namedetails: [String: String]?

    enum CodingKeys: String, CodingKey {
        case lat, lon, name, category, type, namedetails
        case placeId = "place_id", osmType = "osm_type", osmId = "osm_id", displayName = "display_name"
    }

    func place(language: AppLanguage) -> Place? {
        guard let la = Double(lat), let lo = Double(lon) else { return nil }
        let localized = namedetails?["name:\(language.providerCode)"]
        let title = [localized, name, namedetails?["name"], displayName?.components(separatedBy: ",").first]
            .compactMap { $0 }.first { !$0.isEmpty } ?? ""
        guard !title.isEmpty else { return nil }
        let id = [osmType, osmId.map(String.init)].compactMap { $0 }.joined(separator: "/")
        return Place(id: id.isEmpty ? "nominatim/\(placeId ?? 0)" : id, name: title, address: displayName,
                     coordinate: Coordinate(latitude: la, longitude: lo),
                     kind: type.flatMap(BlipKind.kind(forSubclass:)), source: "nominatim")
    }
}

// MARK: - Pelias

/// Pelias `/v1/search` + `/v1/reverse` (Stadia Maps, Geocode Earth, or self-hosted).
public struct PeliasSearchProvider: SearchProvider {
    public let name = "pelias"
    private let baseURL: URL
    private let apiKey: String?
    private let http: HTTPClient

    public init(baseURL: URL, apiKey: String?, http: HTTPClient) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.http = http
    }

    public func search(_ query: SearchQuery) async throws -> [Place] {
        let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw SearchError.emptyQuery }
        var items = [URLQueryItem(name: "text", value: text), URLQueryItem(name: "size", value: String(query.limit)),
                     URLQueryItem(name: "lang", value: query.language.providerCode)]
        if let near = query.near {
            let c = LocationPrivacyShim.coarse(near)
            items += [URLQueryItem(name: "focus.point.lat", value: String(c.latitude)),
                      URLQueryItem(name: "focus.point.lon", value: String(c.longitude))]
        }
        return try await features("v1/search", items)
    }

    public func reverse(_ coordinate: Coordinate, language: AppLanguage) async throws -> Place? {
        try await features("v1/reverse", [
            URLQueryItem(name: "point.lat", value: String(coordinate.latitude)),
            URLQueryItem(name: "point.lon", value: String(coordinate.longitude)),
            URLQueryItem(name: "size", value: "1"),
            URLQueryItem(name: "lang", value: language.providerCode),
        ]).first
    }

    private func features(_ path: String, _ items: [URLQueryItem]) async throws -> [Place] {
        var c = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        c.queryItems = items + (apiKey.map { [URLQueryItem(name: "api_key", value: $0)] } ?? [])
        let data: Data
        do { data = try await http.send(URLRequest(url: c.url!)).validated().body }
        catch let e as NetworkError where e.isConnectivityProblem { throw SearchError.offline }
        catch let e as NetworkError { throw SearchError.provider("\(e)") }
        guard let fc = try? JSONDecoder().decode(PeliasFeatureCollection.self, from: data) else {
            throw SearchError.provider("Unreadable search response")
        }
        return fc.features.compactMap { f in
            guard f.geometry.coordinates.count >= 2 else { return nil }
            let p = f.properties
            return Place(id: p.gid ?? UUID().uuidString, name: p.name ?? p.label ?? "", address: p.label,
                         coordinate: Coordinate(latitude: f.geometry.coordinates[1], longitude: f.geometry.coordinates[0]),
                         kind: nil, source: "pelias")
        }
    }
}

struct PeliasFeatureCollection: Decodable {
    struct Feature: Decodable { var geometry: Geometry; var properties: Properties }
    struct Geometry: Decodable { var coordinates: [Double] }
    struct Properties: Decodable { var gid: String?; var name: String?; var label: String? }
    var features: [Feature]
}

/// Search bias points are coarsened (~110 m) — the provider doesn't need the exact position.
enum LocationPrivacyShim {
    static func coarse(_ c: Coordinate) -> Coordinate {
        Coordinate(latitude: (c.latitude * 1000).rounded() / 1000, longitude: (c.longitude * 1000).rounded() / 1000)
    }
}
