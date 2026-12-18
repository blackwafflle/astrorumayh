# AstroRumayh: native iPhone + CarPlay navigation

AstroRumayh is a turn-by-turn navigation app for iPhone and Apple CarPlay. It starts with
Riyadh and runs on OpenStreetMap data, with a custom MapLibre style in an **original**
"Rumayh HUD" visual identity (see [`docs/DESIGN_DIRECTION.md`](docs/DESIGN_DIRECTION.md)).
It is written in Swift with SwiftUI, UIKit, MapLibre Native, CoreLocation, AVFoundation and the
CarPlay framework. There is no web view and no PWA.

> AstroRumayh is an independent project. It is not affiliated with, endorsed by or derived from
> Rockstar Games or Take-Two Interactive, and it contains none of their assets.

## Status

| Area | State |
|---|---|
| Core logic (`Packages/RumayhKit`, 13 modules) | Implemented, with unit tests that CI runs on Linux and macOS |
| iOS app + CarPlay scenes | Implemented. CI builds it for Simulator and device (unsigned) |
| Map styles (day/night × en/ar) | Generated and validated with `gl-style-validate` |
| Physical iPhone, CarPlay Simulator, real car | **Not tested yet.** See [`docs/TESTING.md`](docs/TESTING.md) |
| CarPlay navigation entitlement | **Not granted.** Apple has to approve it. See [`docs/CARPLAY_ENTITLEMENT.md`](docs/CARPLAY_ENTITLEMENT.md) |
| Performance | **Not profiled** |

The full list of gaps is in [`docs/KNOWN_LIMITATIONS.md`](docs/KNOWN_LIMITATIONS.md).

## Quick start (macOS)

Requirements: Xcode 16 or later, iOS 17 SDK or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig   # optional; set team + bundle id
xcodegen generate
open AstroRumayh.xcodeproj
```

Run the **AstroRumayh** scheme on an iPhone simulator. Debug builds point at free community
servers (FOSSGIS Valhalla, OSM Nominatim, OpenFreeMap). That is enough to try the app, but not
for production. See [`docs/API_CONFIGURATION.md`](docs/API_CONFIGURATION.md).

**Simulated GPS.** In Debug and Testing builds, Settings → Developer → *Simulated GPS* drives the
puck along the active route. A "SIMULATED GPS" badge stays on screen while it is on. Release
builds turn it off no matter what the configuration says.

**CarPlay Simulator.** In the Simulator choose I/O → External Displays → CarPlay. A CarPlay
navigation app only appears if its signing profile has `com.apple.developer.carplay-maps`. Before
Apple grants it, the Simulator works with a development profile only in the ways Apple permits;
see the entitlement doc.

**Core tests without Xcode:** `swift test --package-path Packages/RumayhKit` works on macOS and on
Linux with Swift 6.x.

## Layout

```
App/                      iOS app target (composition root, map, iPhone UI, CarPlay, resources)
Packages/RumayhKit/       Platform-independent core: geo, routing, search, navigation, voice,
                          shared state, persistence, privacy, map style policy, icons (+ tests)
design/                   Tokens, original SVG blips, icon sheet, style guide
tools/                    Style/icon generators and the consistency checker (used by CI)
Config/                   xcconfig files; Secrets.xcconfig is git-ignored
docs/                     Architecture, APIs, CarPlay, deployment, testing, costs, limitations
project.yml               XcodeGen spec (the .xcodeproj is generated, not committed)
```

The repository also contains `index.html` and `astrorumayh`. They belong to an earlier,
unrelated page and the app does not use them.

## Documentation

- [Design direction](docs/DESIGN_DIRECTION.md) · [Style guide](design/STYLE_GUIDE.md) · [Icon system](design/ICON_SYSTEM.md)
- [Architecture](docs/ARCHITECTURE.md)
- [API configuration](docs/API_CONFIGURATION.md)
- [CarPlay entitlement checklist](docs/CARPLAY_ENTITLEMENT.md)
- [TestFlight & App Store](docs/DEPLOYMENT.md)
- [Testing plan & report](docs/TESTING.md)
- [Costs](docs/COSTS.md)
- [Known limitations](docs/KNOWN_LIMITATIONS.md)

## Data attribution

Map data © OpenStreetMap contributors, available under the ODbL. The app shows this
attribution on the map and in Settings, as the license requires.
