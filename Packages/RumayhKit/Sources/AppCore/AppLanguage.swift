import Foundation

/// UI / guidance language. The app ships English and Arabic; the enum is the single switch
/// that drives strings, layout direction, map label field, speech voice and routing locale.
public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case english = "en"
    case arabic = "ar"

    public var isRightToLeft: Bool { self == .arabic }

    /// BCP-47 tag for speech synthesis.
    public var speechVoiceIdentifier: String {
        switch self {
        case .english: return "en-US"
        case .arabic: return "ar-SA"
        }
    }

    /// Value for `Accept-Language` / provider `lang` parameters.
    public var providerCode: String { rawValue }

    /// Resolves a language from preferred language codes such as `["ar-SA", "en-GB"]`.
    public static func resolve(preferred: [String]) -> AppLanguage {
        for tag in preferred {
            let code = tag.lowercased().prefix(2)
            if code == "ar" { return .arabic }
            if code == "en" { return .english }
        }
        return .english
    }
}

/// User-selectable language preference (system default or explicit override).
public enum LanguagePreference: String, Codable, CaseIterable, Sendable {
    case system, english, arabic

    public func resolved(systemPreferred: [String]) -> AppLanguage {
        switch self {
        case .system: return AppLanguage.resolve(preferred: systemPreferred)
        case .english: return .english
        case .arabic: return .arabic
        }
    }
}

/// Converts Western digits to the numeral system customary for the language.
/// Arabic UI text in Saudi Arabia conventionally uses Arabic-Indic digits (٠-٩).
public enum Numerals {
    private static let arabicIndic: [Character] = ["٠", "١", "٢", "٣", "٤", "٥", "٦", "٧", "٨", "٩"]

    public static func localize(_ text: String, for language: AppLanguage) -> String {
        guard language == .arabic else { return text }
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            if let d = ch.wholeNumberValue, ch.isASCII { out.append(arabicIndic[d]) }
            else if ch == "." { out.append("٫") } // Arabic decimal separator
            else { out.append(ch) }
        }
        return out
    }

    /// Normalises Arabic-Indic and Eastern Arabic-Indic digits back to ASCII.
    public static func asciiDigits(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0660...0x0669: out.unicodeScalars.append(UnicodeScalar(scalar.value - 0x0660 + 0x30)!)
            case 0x06F0...0x06F9: out.unicodeScalars.append(UnicodeScalar(scalar.value - 0x06F0 + 0x30)!)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}

/// Script detection used to avoid feeding Arabic street names to an English voice (and vice versa).
public enum ScriptDetector {
    public static func containsArabic(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value) || (0xFB50...0xFDFF).contains($0.value) || (0xFE70...0xFEFF).contains($0.value) }
    }

    public static func containsLatin(_ text: String) -> Bool {
        text.unicodeScalars.contains { ("A"..."Z").contains($0) || ("a"..."z").contains($0) }
    }

    /// True if the text can be spoken sensibly by a voice of `language`.
    public static func isSpeakable(_ text: String, in language: AppLanguage) -> Bool {
        switch language {
        case .english: return !containsArabic(text)
        case .arabic: return containsArabic(text) || !containsLatin(text)
        }
    }
}
