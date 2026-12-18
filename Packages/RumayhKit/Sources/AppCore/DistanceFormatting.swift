import Foundation

/// Metric distance/time formatting for display and speech (metres and kilometres only).
public struct DistanceFormatting: Sendable {
    public var language: AppLanguage

    public init(language: AppLanguage) { self.language = language }

    /// Rounds a distance the way drivers expect to hear it.
    public static func roundedForGuidance(_ metres: Double) -> (value: Double, isKilometres: Bool) {
        let m = max(0, metres)
        switch m {
        case ..<100: return ((m / 10).rounded() * 10, false)
        case ..<1000:
            let r = (m / 50).rounded() * 50
            return r >= 1000 ? (1, true) : (r, false)
        case ..<10_000: return ((m / 100).rounded() / 10, true)
        default: return ((m / 1000).rounded(), true)
        }
    }

    /// Compact display string, e.g. "450 m", "2.5 km", "٤٥٠ م".
    public func short(_ metres: Double) -> String {
        let (value, km) = Self.roundedForGuidance(metres)
        let number = Self.format(value)
        let unit: String
        switch (language, km) {
        case (.english, false): unit = "m"
        case (.english, true): unit = "km"
        case (.arabic, false): unit = "م"
        case (.arabic, true): unit = "كم"
        }
        return Numerals.localize("\(number) \(unit)", for: language)
    }

    /// Spoken phrase, e.g. "400 meters", "2.5 kilometers", "٤٠٠ متر".
    /// Speech engines read Western digits reliably in both languages, so digits stay ASCII here.
    public func spoken(_ metres: Double) -> String {
        let (value, km) = Self.roundedForGuidance(metres)
        let number = Self.format(value)
        switch (language, km) {
        case (.english, false): return "\(number) meters"
        case (.english, true): return value == 1 ? "1 kilometer" : "\(number) kilometers"
        case (.arabic, false): return "\(number) متر"
        case (.arabic, true): return value == 1 ? "كيلومتر واحد" : "\(number) كيلومتر"
        }
    }

    /// Duration for display: "7 min", "1 h 05 min".
    public func duration(_ seconds: Double) -> String {
        let totalMinutes = max(0, Int((seconds / 60).rounded()))
        let h = totalMinutes / 60, m = totalMinutes % 60
        let text: String
        switch language {
        case .english:
            text = h > 0 ? String(format: "%d h %02d min", h, m) : "\(max(m, totalMinutes == 0 ? 0 : 1)) min"
        case .arabic:
            text = h > 0 ? String(format: "%d س %02d د", h, m) : "\(m) د"
        }
        return Numerals.localize(text, for: language)
    }

    /// Clock time "HH:mm" for an ETA in the given time zone.
    public func clockTime(_ date: Date, timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.hour, .minute], from: date)
        return Numerals.localize(String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0), for: language)
    }

    static func format(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }
}
