import Foundation
import GeoCore

/// Central privacy rules. Defaults are conservative: no history, no location traces, ever.
public struct PrivacySettings: Codable, Equatable, Sendable {
    /// Store recent *destinations* (never GPS traces). Off by default; user opt-in.
    public var historyEnabled: Bool = false
    /// Destinations older than this are purged automatically.
    public var historyRetentionDays: Int = 90
    /// Save the parked-car position when CarPlay disconnects. Off by default.
    public var rememberParking: Bool = false

    public init() {}
}

public enum LocationPrivacy {
    /// Precision used when a coordinate is sent somewhere it doesn't need to be exact
    /// (e.g. search focus/bias points): 3 decimals ≈ 110 m.
    public static func coarsened(_ c: Coordinate, decimals: Int = 3) -> Coordinate {
        let f = pow(10.0, Double(decimals))
        return Coordinate(latitude: (c.latitude * f).rounded() / f, longitude: (c.longitude * f).rounded() / f)
    }

    /// Whether a history entry dated `date` is past retention.
    public static func isExpired(_ date: Date, retentionDays: Int, now: Date = Date()) -> Bool {
        now.timeIntervalSince(date) > Double(retentionDays) * 86_400
    }
}
