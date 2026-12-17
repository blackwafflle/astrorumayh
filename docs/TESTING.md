# Testing plan & report

The report separates what was **verified** (it actually ran, with results) from what is
**planned but not run**. Simulated GPS runs are development aids. They don't count as
real-world verification.

## 1. Verified automatically (GitHub Actions, `.github/workflows/ci.yml`)

| Job | What it checks | Result at this revision |
|---|---|---|
| Styles & icons | Regenerates the 4 MapLibre styles and 59 icon images from `tools/` and fails if the committed files differ. Cross-checks the Swift `BlipKind` catalog against style layers and asset names. Validates each style with `gl-style-validate` (MapLibre style spec) | Pass |
| RumayhKit tests (Linux, Swift 6.1) | 49 unit tests | Pass: 49 tests, 0 failures |
| RumayhKit tests (macOS 15, Xcode latest-stable) | Same 49 tests | Pass: 49 tests, 0 failures |
| iOS app build | `xcodegen generate`, then `xcodebuild` for iOS Simulator (Debug) and generic iOS device (Release, unsigned) | Pass: both builds succeed (run 50109399160) |

### 1.1 iOS app build

The build job compiles the app and links MapLibre. It doesn't launch the app. A successful build
shows the app compiles against the iOS SDK. It says nothing about runtime behaviour.

### 1.2 Unit test coverage (`Packages/RumayhKit/Tests`)

| Suite | Covers |
|---|---|
| GeoTests | Distance, bearing, destination round-trip, polyline codec (Google reference example, precision 6), projection, coordinate at distance and slicing |
| ValhallaTests | Request body, parsing with alternates, multi-leg index offsets with a distinct waypoint arrival, error mapping, maneuver type table |
| RouteProgressTests | Progress and maneuver index along a route, snapping (refuses opposite heading), off-route needs persistence, no decision on unusable GPS, arrival detection, location filter (accuracy, jumps, out-of-order) |
| AnnouncementTests | Stages fire once and in order. Thresholds scale with speed |
| InstructionFormatterTests | Banner and spoken text in English and Arabic (turns, roundabout ordinals, exits, arrival). English voice drops Arabic-only street names. CarPlay variants |
| FormattingTests | Distance and duration rounding, Arabic-Indic numerals, string tables complete for both languages, language resolution, configuration parsing (https prefixing, unexpanded `$(...)`, simulation forced off in production) |
| NavigationStoreTests | Concurrent previews from two screens coalesced. Preview without location reports an issue. Full simulated drive arrives and speaks each prompt once. Off-route triggers one throttled reroute. Offline reroute keeps the current route. Ending from either screen resets state. Muted voice is silent. Stale announcements dropped |
| PersistenceTests | History opt-in and deletable. Retention, and turning history off deletes it. Home is a singleton. File round-trip |
| SearchAndIconTests | Arabic normalization (tashkeel, tatweel, alef/ya/ta marbuta, digits). Category queries. Nominatim parsing prefers the localized name. Every tile POI kind maps back from its subclasses. Required real-world categories exist |
| MapStyleTests | Theme resolution, solar day/night (reference epochs checked independently), camera policy, overlay GeoJSON split into travelled and ahead |

All HTTP responses in tests are **synthetic**, built in code in the provider's documented format
(see `Tests/RumayhKitTests/Fixtures/README.md`). They were not recorded from live servers.

### 1.3 Verified manually during development

- The icon sheet (`design/icon-sheet.html`) was rendered in headless Chromium and checked visually
  on day and night backgrounds.
- The app icon was rendered at 1024×1024 and checked.
- `Info.plist`, entitlements and privacy manifest were parsed as valid plists.

## 2. Not run yet (needs a Mac, devices, a vehicle or Apple approval)

Status legend: ⬜ not run.

### 2.1 iPhone (Simulator, then physical device)

| # | Scenario | Expected | Status |
|---|---|---|---|
| P1 | First launch, location permission (allow / deny / approximate) | System prompt with the app's explanation. If denied, the map stays usable with no puck. Check how approximate location behaves | ⬜ |
| P2 | Search "Kingdom Centre" / "برج المملكة" | Results with distance. Arabic matches without diacritics | ⬜ |
| P3 | Route preview with alternatives | Up to 3 routes, selectable, ETA labeled "without live traffic" | ⬜ |
| P4 | Start guidance, then drive the route | Banner and voice at early, prepare and now stages. Camera follows heading | ⬜ |
| P5 | Missed turn | Reroute after about 3 off-route fixes. One request. Voice says "Rerouting" once | ⬜ |
| P6 | Arrival | Arrival card, guidance ends, background location stops | ⬜ |
| P7 | Multi-stop (add stop) | Waypoint reached announcement, then continues to final stop | ⬜ |
| P8 | Airplane mode mid-route | Last route kept, "No connection" shown, reroute resumes once back online | ⬜ |
| P9 | Background with screen locked | Voice continues, blue location indicator shows, other audio ducks | ⬜ |
| P10 | Arabic UI | Full RTL layout, Arabic map labels, Arabic voice, Arabic-Indic numerals | ⬜ |
| P11 | Night mode auto (sunset in Riyadh) and manual | Style switches without losing route or camera | ⬜ |
| P12 | Phone call during guidance | Prompts pause and resume. No stale prompts afterwards (older than 6 s are dropped) | ⬜ |
| P13 | Simulated GPS (Debug) | Badge visible on iPhone and CarPlay. Release build has no toggle | ⬜ |

### 2.2 CarPlay (CarPlay Simulator first, then a head unit or vehicle)

| # | Scenario | Expected | Status |
|---|---|---|---|
| C1 | Connect while the phone is idle | Map template with the current location. No second GPS session | ⬜ |
| C2 | Connect during active iPhone guidance | CarPlay joins the same trip immediately (`CPNavigationSession`) | ⬜ |
| C3 | Search from CarPlay (voice keyboard rules) | Saved places listed as you type. Remote search on submit | ⬜ |
| C4 | Trip preview, choose a route, start | Same route ID on iPhone and CarPlay | ⬜ |
| C5 | Maneuvers and estimates | Upcoming maneuvers with symbols. Estimates updated at most once per second | ⬜ |
| C6 | Reroute | Trip paused, new maneuvers posted, one voice prompt total across both screens | ⬜ |
| C7 | Disconnect mid-trip | Guidance continues on iPhone. Parking location saved if enabled | ⬜ |
| C8 | Dashboard | Map and Home / Parked-vehicle shortcuts | ⬜ |
| C9 | Panning mode | Pan buttons work. Recenter resumes following | ⬜ |
| C10 | Day/night follows the car's appearance | Map style switches | ⬜ |

### 2.3 Performance (Instruments, physical device)

| Metric | How to measure | Status |
|---|---|---|
| Frame rate while following at 60 km/h | Core Animation / MapLibre FPS, iPhone + CarPlay simultaneously | ⬜ |
| Memory over a 30 min drive | Allocations + Leaks | ⬜ |
| Energy | Energy Log during a 30 min drive | ⬜ |
| Thermal state | `ProcessInfo.thermalState` logging | ⬜ |
| Cold launch to map | App Launch template | ⬜ |

No performance target is claimed until these measurements have been taken.

## 3. Running the tests yourself

```sh
swift test --package-path Packages/RumayhKit          # macOS or Linux, Swift 6.x
xcodegen generate && xcodebuild -scheme AstroRumayh \
  -destination 'platform=iOS Simulator,name=iPhone 16' build
```
