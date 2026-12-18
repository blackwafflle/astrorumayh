# Architecture

## Layout

```
Packages/RumayhKit/          Platform-independent core (iOS, macOS, Linux). Unit-tested in CI.
  GeoCore                    Coordinates, haversine/bearing, polyline projection, polyline6 codec
  AppCore                    Languages (en/ar), numerals, string table, distance/time formatting, configuration
  Networking                 HTTPClient protocol, URLSession client (HTTPS-only, ephemeral), rate limiter
  IconSystem                 BlipKind / BlipCategory catalogue, OSM subclass mapping
  RoutingEngine              Provider-neutral route model + ValhallaRoutingProvider
  SearchEngine               SearchProvider protocol, Nominatim + Pelias, Arabic normalisation, category queries
  LocationEngine             LocationSample, LocationProvider protocol, filter, route snapper, GPS simulator
  NavigationEngine           Progress tracker, off-route detector, arrival, on-device en/ar instructions, announcement planner
  VoiceGuidance              SpeechSynthesizing protocol + VoiceGuidanceCoordinator (dedupe, staleness, interruptions)
  Privacy                    Privacy settings, coordinate coarsening, retention
  Persistence                PlaceStore actor (saved places, opt-in history, preferences) — JSON, file-protected
  MapStyle                   Themes, day/night resolution (solar), camera policy, route/marker GeoJSON
  SharedNavigationState      NavigationStore — the single source of truth
App/                         iOS app target (Apple frameworks only here)
  AppCore                    AppDelegate, PhoneSceneDelegate, AppContainer (composition root), AppSettings
  MapEngine                  MapViewController (MapLibre), MapLocationFeed, PlayerPuckView, StyleLoader, BlipImages
  iPhoneInterface            SwiftUI: RootView, Index sidebar, search, place card, route preview, guidance HUD, settings
  CarPlayInterface           CarPlaySceneDelegate, CarPlayDashboardSceneDelegate, CarPlayNavigationController
  LocationEngine             CoreLocationProvider, SwitchableLocationProvider (real ↔ labelled simulator)
  VoiceGuidance              SpeechSynthesizer (AVSpeechSynthesizer + .voicePrompt audio session)
  Resources                  Info.plist, entitlements, privacy manifest, styles, asset catalog, InfoPlist.strings
```

The requested module list maps onto this layout. `Tests` lives at `Packages/RumayhKit/Tests`, and
the iOS-only parts of LocationEngine and VoiceGuidance are adapters in `App/` that implement the
core protocols.

## Data flow

```
CoreLocation ─▶ CoreLocationProvider ─┐
GPS simulator (dev, labelled) ────────┴─▶ SwitchableLocationProvider ─▶ NavigationStore.handle(sample)
                                                                          │ LocationFilter
                                                                          │ RouteProgressTracker (+ RouteSnapper)
                                                                          │ ArrivalDetector / OffRouteDetector ─▶ reroute (throttled, single-flight)
                                                                          │ AnnouncementPlanner ─▶ VoiceGuidanceCoordinator ─▶ SpeechSynthesizer
                                                                          ▼
                                                       observers(event, snapshot)
                              ┌──────────────────────────────┼───────────────────────────────┐
                    PhoneViewModel (SwiftUI)     CarPlayNavigationController (templates)   MapViewController ×3
                                                                                           (phone / CarPlay / dashboard)
```

### Why this meets the synchronisation requirements

| Requirement | Mechanism |
|---|---|
| Start on iPhone, continue on CarPlay | CarPlay reads `store.snapshot` on connect and calls `beginSession` if `phase == .navigating` |
| Pick a destination on CarPlay, see it on iPhone | Both call `store.previewRoutes` / `startNavigation`; the iPhone mirrors the snapshot |
| Destination changes, progress, rerouting | Only the store mutates route state and broadcasts `routeReplaced` / `progressUpdated` |
| Voice settings | `store.setVoiceMuted` is persisted and reflected on both screens |
| No duplicate GPS sessions | One `LocationProvider`; MapLibre map views get positions from `MapLocationFeed` and never start CoreLocation |
| No duplicate routing requests | `previewRoutes` coalesces identical in-flight requests; reroute is single-flight with a 5 s throttle (unit-tested) |
| No repeated voice prompts | Announcements are keyed by route, maneuver and stage, deduplicated in the planner and again in the coordinator (unit-tested) |
| iPhone locked / CarPlay disconnects | Store lives in `AppContainer`, not in a scene; background location + audio modes; CarPlay disconnect cancels nothing |
| Reconnect restore | Same as "start on iPhone": the new CarPlay controller rebuilds the session from the snapshot |
| Separate map views | Each screen owns its own `MapViewController`/`MLNMapView`; no view is moved between windows |

## Routing provider evaluation

| | Valhalla | GraphHopper | OSRM | Commercial (e.g. HERE, TomTom, Google) |
|---|---|---|---|---|
| Saudi coverage | OSM (Geofabrik GCC extract) | OSM | OSM | Proprietary, usually better POI and traffic |
| Maneuver data | Rich: types, signs (exit numbers, toward), roundabout exit count, street names | Good | Basic steps; banner/voice data needs extra tooling | Rich |
| Multi-stop, alternatives, pedestrian | Yes / yes (2-location) / yes | Yes / yes / yes | Yes / yes / yes | Yes |
| Heading-aware origin (reroute without forced U-turn) | Yes | Yes | Yes (bearings) | Yes |
| Arabic narrative | No (generated on-device here) | Partial | No | Varies |
| Live traffic | No | Commercial tier | No | Yes |
| Self-hostable / cost | Yes, open source | Yes (core) / paid SaaS | Yes, open source | Per-request pricing |

**Decision:** Valhalla, behind the `RoutingProvider` protocol. Self-host it from the GCC-states
extract for production, or use a hosted Valhalla-compatible API. Instruction text is generated
on-device from structured maneuvers, so Arabic and English share one code path and work with any
provider. Swapping to GraphHopper or a commercial API means writing one more `RoutingProvider`.

## Map matching

Fixes are snapped onto the active route when they fall within `22 m + accuracy/2` (capped at 45 m)
and the course agrees within 60°. The progress search is windowed forward, so the app doesn't snap
to an earlier pass of the same road. Matching against the full road graph while off-route would
need the routing graph on-device; see KNOWN_LIMITATIONS.md.

## Concurrency

The core is compiled in Swift 5 language mode with minimal strict-concurrency checking, which
keeps framework delegate conformances (MapLibre, CarPlay) straightforward. All navigation state is
`@MainActor`. Network I/O is `async`. `PlaceStore` is an actor.
