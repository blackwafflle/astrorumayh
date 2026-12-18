import UIKit
import AppCore
import MapStyle
import IconSystem

/// Loads a bundled Rumayh style and points its tile + glyph sources at the configured providers.
/// The rewritten style is cached on disk; MapLibre loads it via a file URL (no WebView, no HTML).
@MainActor
final class StyleLoader {
    private let configuration: AppConfiguration
    private var cache: [String: URL] = [:]

    init(configuration: AppConfiguration) {
        self.configuration = configuration
    }

    func styleURL(theme: MapTheme, language: AppLanguage) -> URL {
        let name = theme.styleFileName(language: language)
        if let url = cache[name] { return url }
        guard let bundled = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: bundled),
              var style = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            preconditionFailure("Missing bundled style \(name).json — run tools/build_style.py")
        }
        style["glyphs"] = configuration.glyphsURL
        if var sources = style["sources"] as? [String: Any], var omt = sources["openmaptiles"] as? [String: Any] {
            omt["url"] = configuration.tilesURL.absoluteString
            sources["openmaptiles"] = omt
            style["sources"] = sources
        }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("styles", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent("\(name).json")
        if let rewritten = try? JSONSerialization.data(withJSONObject: style) { try? rewritten.write(to: out, options: .atomic) }
        cache[name] = out
        return out
    }
}

/// Rasterises the vector blip assets (Assets.xcassets/Blips) for MapLibre's image registry.
@MainActor
enum BlipImages {
    private static var cache: [String: UIImage] = [:]

    static var allNames: [String] {
        var names = ["player.arrow"]
        for kind in BlipKind.allCases {
            names.append(kind.imageName())
            names.append(kind.imageName(selected: true))
        }
        return names
    }

    /// Bitmap copy of the vector asset at 3× (MapLibre needs CGImage-backed images).
    static func image(named name: String) -> UIImage? {
        if let cached = cache[name] { return cached }
        guard let vector = UIImage(named: name) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        let bitmap = UIGraphicsImageRenderer(size: vector.size, format: format).image { _ in
            vector.draw(in: CGRect(origin: .zero, size: vector.size))
        }
        cache[name] = bitmap
        return bitmap
    }
}
