// swift-tools-version:5.10
// RumayhKit — platform-independent navigation core for the AstroRumayh iOS + CarPlay app.
//
// Everything in this package compiles on iOS, macOS and Linux (no UIKit, MapLibre,
// CoreLocation, CarPlay or AVFoundation imports), so the routing, navigation, search,
// state and styling logic can be unit-tested on any CI runner. Apple-only adapters
// (MapLibre map views, CoreLocation, CarPlay templates, speech) live in the app target.
import PackageDescription

let coreTargets = [
    "GeoCore", "AppCore", "Networking", "IconSystem", "RoutingEngine", "SearchEngine",
    "LocationEngine", "NavigationEngine", "VoiceGuidance", "Privacy", "Persistence",
    "MapStyle", "SharedNavigationState",
]

let package = Package(
    name: "RumayhKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: coreTargets.map { .library(name: $0, targets: [$0]) },
    targets: [
        .target(name: "GeoCore"),
        .target(name: "AppCore", dependencies: ["GeoCore"]),
        .target(name: "Networking"),
        .target(name: "IconSystem", dependencies: ["AppCore"]),
        .target(name: "RoutingEngine", dependencies: ["GeoCore", "Networking", "AppCore"]),
        .target(name: "SearchEngine", dependencies: ["GeoCore", "Networking", "AppCore", "IconSystem"]),
        .target(name: "LocationEngine", dependencies: ["GeoCore", "RoutingEngine"]),
        .target(name: "NavigationEngine", dependencies: ["GeoCore", "RoutingEngine", "LocationEngine", "AppCore"]),
        .target(name: "VoiceGuidance", dependencies: ["NavigationEngine", "AppCore"]),
        .target(name: "Privacy", dependencies: ["GeoCore"]),
        .target(name: "Persistence", dependencies: ["GeoCore", "Privacy", "IconSystem"]),
        .target(name: "MapStyle", dependencies: ["GeoCore", "RoutingEngine", "IconSystem", "AppCore"]),
        .target(
            name: "SharedNavigationState",
            dependencies: [
                "GeoCore", "AppCore", "RoutingEngine", "LocationEngine", "NavigationEngine",
                "VoiceGuidance", "Persistence", "Privacy",
            ]
        ),
        .testTarget(
            name: "RumayhKitTests",
            dependencies: coreTargets.map { .target(name: $0) },
            resources: [.copy("Fixtures")]
        ),
    ]
)
