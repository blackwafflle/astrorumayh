import Foundation

/// Which geocoding backend to use. All are replaceable behind `SearchProvider`.
public enum GeocoderKind: String, Codable, Sendable {
    /// Nominatim API (self-hosted in production; the public OSMF instance is for development only,
    /// max 1 request/second and no autocomplete — see docs/API_CONFIGURATION.md).
    case nominatim
    /// Pelias API (Stadia Maps, Geocode Earth or self-hosted).
    case pelias
}

/// Build-flavour of the running app.
public enum BuildEnvironment: String, Codable, Sendable {
    case development, testing, production
}

/// Runtime configuration, populated from Info.plist keys that the xcconfig files fill in.
/// Secrets never live in source control: see Config/Secrets.example.xcconfig.
public struct AppConfiguration: Sendable, Equatable {
    public var environment: BuildEnvironment
    /// Valhalla-compatible routing endpoint, e.g. https://valhalla.example.com
    public var routingBaseURL: URL
    public var routingAPIKey: String?
    public var geocoderKind: GeocoderKind
    public var geocoderBaseURL: URL
    public var geocoderAPIKey: String?
    /// TileJSON URL for an OpenMapTiles-schema vector tile source.
    public var tilesURL: URL
    /// Glyph template URL containing `{fontstack}` and `{range}`.
    public var glyphsURL: String
    /// Allows the clearly-labelled simulated GPS mode (never enabled in production builds).
    public var simulatedLocationAllowed: Bool
    /// HTTP User-Agent identifying the app (required by OSM-community API usage policies).
    public var userAgent: String

    public init(environment: BuildEnvironment, routingBaseURL: URL, routingAPIKey: String?, geocoderKind: GeocoderKind,
                geocoderBaseURL: URL, geocoderAPIKey: String?, tilesURL: URL, glyphsURL: String,
                simulatedLocationAllowed: Bool, userAgent: String) {
        self.environment = environment
        self.routingBaseURL = routingBaseURL
        self.routingAPIKey = routingAPIKey
        self.geocoderKind = geocoderKind
        self.geocoderBaseURL = geocoderBaseURL
        self.geocoderAPIKey = geocoderAPIKey
        self.tilesURL = tilesURL
        self.glyphsURL = glyphsURL
        self.simulatedLocationAllowed = simulatedLocationAllowed && environment != .production
        self.userAgent = userAgent
    }

    public enum ConfigurationError: Error, Equatable, CustomStringConvertible {
        case missing(String)
        case invalid(String)
        public var description: String {
            switch self {
            case .missing(let k): return "Missing configuration key \(k)"
            case .invalid(let k): return "Invalid configuration value for \(k)"
            }
        }
    }

    /// Builds a configuration from an Info.plist-style dictionary.
    /// Hosts are stored without scheme in xcconfig (xcconfig treats `//` as a comment), so
    /// `https://` is prepended here.
    public static func from(infoDictionary info: [String: Any]) throws -> AppConfiguration {
        func string(_ key: String) -> String? {
            guard let v = info[key] as? String else { return nil }
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty || t.hasPrefix("$(") ? nil : t
        }
        func url(_ key: String) throws -> URL {
            guard let raw = string(key) else { throw ConfigurationError.missing(key) }
            let full = raw.contains("://") ? raw : "https://" + raw
            guard let u = URL(string: full), u.host != nil else { throw ConfigurationError.invalid(key) }
            return u
        }
        let env = BuildEnvironment(rawValue: string("RMAppEnvironment") ?? "development") ?? .development
        guard let kindRaw = string("RMGeocoderKind"), let kind = GeocoderKind(rawValue: kindRaw) else {
            throw ConfigurationError.missing("RMGeocoderKind")
        }
        guard let glyphsHost = string("RMGlyphsURL") else { throw ConfigurationError.missing("RMGlyphsURL") }
        let glyphs = glyphsHost.contains("://") ? glyphsHost : "https://" + glyphsHost
        guard glyphs.contains("{fontstack}"), glyphs.contains("{range}") else { throw ConfigurationError.invalid("RMGlyphsURL") }
        let version = string("CFBundleShortVersionString") ?? "0"
        return AppConfiguration(
            environment: env,
            routingBaseURL: try url("RMRoutingHost"),
            routingAPIKey: string("RMRoutingAPIKey"),
            geocoderKind: kind,
            geocoderBaseURL: try url("RMGeocoderHost"),
            geocoderAPIKey: string("RMGeocoderAPIKey"),
            tilesURL: try url("RMTilesURL"),
            glyphsURL: glyphs,
            simulatedLocationAllowed: (string("RMSimulatedGPSAllowed") ?? "NO").uppercased() == "YES",
            userAgent: "AstroRumayh/\(version) (iOS navigation app)"
        )
    }
}

/// Default map regions. Riyadh is the launch market; nothing in the engine is Riyadh-specific.
public enum LaunchRegion {
    public static let riyadhCenter = (latitude: 24.7136, longitude: 46.6753)
}
