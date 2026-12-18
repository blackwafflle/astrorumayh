import Foundation
import AppCore
import RoutingEngine

/// Builds visual and spoken instructions on-device in English and Arabic from structured
/// maneuver data. Provider-independent: works with any `RoutingProvider`.
public struct InstructionFormatter: Sendable {
    public let language: AppLanguage
    private let distances: DistanceFormatting

    public init(language: AppLanguage) {
        self.language = language
        self.distances = DistanceFormatting(language: language)
    }

    /// Short banner text without distance, e.g. "Turn right onto Olaya St".
    public func bannerText(for m: Maneuver) -> String {
        sentence(for: m, roadName: displayRoad(m))
    }

    /// Up to three variants, longest first, for CarPlay `instructionVariants`.
    public func variants(for m: Maneuver) -> [String] {
        var out = [bannerText(for: m)]
        let noRoad = sentence(for: m, roadName: nil)
        if noRoad != out[0] { out.append(noRoad) }
        if let road = displayRoad(m), !out.contains(road) { out.append(road) }
        return out
    }

    /// Spoken instruction. `distance` nil = "now" phrasing. Road names in a script the
    /// voice can't pronounce are dropped (e.g. Arabic street names with an English voice).
    public func spokenText(for m: Maneuver, distance: Double?, then following: Maneuver? = nil) -> String {
        let road = displayRoad(m).flatMap { ScriptDetector.isSpeakable($0, in: language) ? $0 : nil }
        if let distance, m.kind == .arrive || m.kind == .arriveWaypoint {
            let d = distances.spoken(distance)
            switch (language, m.kind) {
            case (.arabic, .arrive): return "بعد \(d)، ستصل إلى وجهتك"
            case (.arabic, _): return "بعد \(d)، ستصل إلى نقطة التوقف"
            case (_, .arrive): return "In \(d), you will arrive at your destination"
            default: return "In \(d), you will reach your stop"
            }
        }
        var text = sentence(for: m, roadName: road)
        if let distance, m.kind != .depart {
            let d = distances.spoken(distance)
            text = language == .arabic ? "بعد \(d)، \(text)" : "In \(d), \(lowerFirst(text))"
        }
        if let following, distance == nil {
            // Chained short maneuvers: "Turn right, then turn left".
            let thenText = sentence(for: following, roadName: nil)
            text += language == .arabic ? "، ثم \(thenText)" : ", then \(lowerFirst(thenText))"
        }
        return text
    }

    /// Road name in the UI language's script when OSM provides one. Signposted destinations
    /// (`toward`) are phrased separately ("toward …"), never as the road name.
    func displayRoad(_ m: Maneuver) -> String? {
        let candidates = m.streetNames
        if language == .english, let latin = candidates.first(where: { ScriptDetector.containsLatin($0) }) { return latin }
        if language == .arabic, let ar = candidates.first(where: { ScriptDetector.containsArabic($0) }) { return ar }
        return candidates.first
    }

    func sentence(for m: Maneuver, roadName road: String?) -> String {
        language == .arabic ? arabic(m, road) : english(m, road)
    }

    // MARK: English

    private func english(_ m: Maneuver, _ road: String?) -> String {
        let onto = road.map { " onto \($0)" } ?? ""
        let on = road.map { " on \($0)" } ?? ""
        let toward = m.toward.first(where: { ScriptDetector.containsLatin($0) }).map { " toward \($0)" } ?? ""
        let exitNo = m.exitNumber.map { " \($0)" } ?? ""
        switch m.kind {
        case .depart: return road.map { "Head out on \($0)" } ?? "Start driving"
        case .arrive: return "You have arrived at your destination"
        case .arriveWaypoint: return "You have reached your stop"
        case .continueStraight, .becomes: return "Continue" + (road.map { " on \($0)" } ?? " straight")
        case .slightRight: return "Bear right" + onto
        case .right: return "Turn right" + onto
        case .sharpRight: return "Make a sharp right" + onto
        case .slightLeft: return "Bear left" + onto
        case .left: return "Turn left" + onto
        case .sharpLeft: return "Make a sharp left" + onto
        case .uTurnRight, .uTurnLeft: return "Make a U-turn" + on
        case .rampStraight: return "Take the ramp straight ahead" + onto
        case .rampRight: return "Take the ramp on the right" + onto
        case .rampLeft: return "Take the ramp on the left" + onto
        case .exitRight: return "Take exit\(exitNo) on the right" + (road.map { " onto \($0)" } ?? toward)
        case .exitLeft: return "Take exit\(exitNo) on the left" + (road.map { " onto \($0)" } ?? toward)
        case .keepStraight: return "Keep straight" + (road.map { " on \($0)" } ?? toward)
        case .keepRight: return "Keep right" + (road.map { " on \($0)" } ?? toward)
        case .keepLeft: return "Keep left" + (road.map { " on \($0)" } ?? toward)
        case .merge, .mergeRight, .mergeLeft: return "Merge" + onto
        case .roundaboutEnter:
            if let n = m.roundaboutExitCount, n > 0 { return "At the roundabout, take the \(Self.englishOrdinal(n)) exit" + onto }
            return "Enter the roundabout"
        case .roundaboutExit: return "Exit the roundabout" + onto
        case .ferryEnter: return "Board the ferry"
        case .ferryExit: return "Leave the ferry" + onto
        case .other: return "Continue" + on
        }
    }

    static func englishOrdinal(_ n: Int) -> String {
        let suffix: String
        switch (n % 10, n % 100) {
        case (_, 11...13): suffix = "th"
        case (1, _): suffix = "st"
        case (2, _): suffix = "nd"
        case (3, _): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }

    // MARK: Arabic (Modern Standard, imperative masculine as used by Saudi navigation apps)

    private func arabic(_ m: Maneuver, _ road: String?) -> String {
        let onto = road.map { " إلى \($0)" } ?? ""
        let on = road.map { " على \($0)" } ?? ""
        let toward = m.toward.first(where: { ScriptDetector.containsArabic($0) }).map { " باتجاه \($0)" } ?? ""
        let exitNo = m.exitNumber.map { " رقم \(Numerals.localize($0, for: .arabic))" } ?? ""
        switch m.kind {
        case .depart: return road.map { "انطلق على \($0)" } ?? "ابدأ القيادة"
        case .arrive: return "لقد وصلت إلى وجهتك"
        case .arriveWaypoint: return "لقد وصلت إلى نقطة التوقف"
        case .continueStraight, .becomes: return "استمر" + (road.map { " على \($0)" } ?? " إلى الأمام")
        case .slightRight: return "انعطف قليلاً إلى اليمين" + onto
        case .right: return "انعطف يميناً" + onto
        case .sharpRight: return "انعطف بحدة إلى اليمين" + onto
        case .slightLeft: return "انعطف قليلاً إلى اليسار" + onto
        case .left: return "انعطف يساراً" + onto
        case .sharpLeft: return "انعطف بحدة إلى اليسار" + onto
        case .uTurnRight, .uTurnLeft: return "قم بالدوران للخلف" + on
        case .rampStraight: return "اسلك المنحدر إلى الأمام" + onto
        case .rampRight: return "اسلك المنحدر على اليمين" + onto
        case .rampLeft: return "اسلك المنحدر على اليسار" + onto
        case .exitRight: return "اسلك المخرج\(exitNo) على اليمين" + (road.map { " إلى \($0)" } ?? toward)
        case .exitLeft: return "اسلك المخرج\(exitNo) على اليسار" + (road.map { " إلى \($0)" } ?? toward)
        case .keepStraight: return "ابقَ في المسار الأوسط" + (road.map { " على \($0)" } ?? toward)
        case .keepRight: return "ابقَ على اليمين" + (road.map { " على \($0)" } ?? toward)
        case .keepLeft: return "ابقَ على اليسار" + (road.map { " على \($0)" } ?? toward)
        case .merge, .mergeRight, .mergeLeft: return "اندمج" + onto
        case .roundaboutEnter:
            if let n = m.roundaboutExitCount, n > 0 { return "عند الدوار، اسلك المخرج \(Self.arabicOrdinal(n))" + onto }
            return "ادخل الدوار"
        case .roundaboutExit: return "اخرج من الدوار" + onto
        case .ferryEnter: return "اصعد إلى العبّارة"
        case .ferryExit: return "انزل من العبّارة" + onto
        case .other: return "استمر" + on
        }
    }

    static func arabicOrdinal(_ n: Int) -> String {
        let words = ["الأول", "الثاني", "الثالث", "الرابع", "الخامس", "السادس", "السابع", "الثامن", "التاسع", "العاشر"]
        return (1...words.count).contains(n) ? words[n - 1] : "رقم \(Numerals.localize(String(n), for: .arabic))"
    }

    private func lowerFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        // Keep "U-turn" etc. readable; only lowercase plain leading words.
        return f.lowercased() + s.dropFirst()
    }
}
