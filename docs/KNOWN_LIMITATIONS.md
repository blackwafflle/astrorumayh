# Known limitations

These are open as of this revision. Each one is either a deliberate scope decision or something
that could not be done in the build environment.

## Not verified yet

- **No physical device, CarPlay Simulator or vehicle testing has been done.** CI compiles the
  app. It has not been run on an iPhone, displayed in the CarPlay Simulator, or driven. See
  [`TESTING.md`](TESTING.md).
- **Performance has not been profiled.** There are no measured frame-rate, memory, battery or
  thermal figures. The design choices below are intended to help, but none has been measured:
  route redraws throttled to every 15 m of progress, estimates pushed to CarPlay at most once per
  second, a single location session, and coalesced route requests.
- **Arabic glyph coverage** of the development tile host's "Noto Sans" font stacks has not been
  checked. If those PBFs have no Arabic ranges, Arabic labels will be missing. Production should
  serve its own glyphs; see [`API_CONFIGURATION.md`](API_CONFIGURATION.md).
- **Real Riyadh routes** from the routing provider have not been checked against ground truth.
  The parser has been tested with synthetic responses in Valhalla's documented format.

## Not granted

- **The CarPlay navigation entitlement** (`com.apple.developer.carplay-maps`) has not been granted.
  Apple decides, and approval is not guaranteed. Signed device builds cannot include it until then.

## Data and features not provided (and never faked)

- **No live traffic, incidents or road closures.** ETAs come from the routing engine's static speed
  model, and the UI labels them that way.
- **No speed limits or speed cameras.** Not shown, rather than guessed.
- **No lane guidance.** Valhalla can return lane data, but it isn't parsed or shown yet.
- **No Saudi National Address (SPL) lookup.** It needs a commercial agreement; see
  `API_CONFIGURATION.md`.
- **Business details** (hours, ratings, phone numbers) are not shown. OSM coverage is uneven and
  none are invented.
- **Street-name language** follows OSM `name` (often Arabic in Riyadh). The style prefers `name:en`
  or `name:ar` for map labels where they exist. Spoken and banner instructions use whatever names
  the routing provider returns.

## Map style

- **Mosques.** The OpenMapTiles schema has no `religion` attribute, so every `place_of_worship`
  gets the mosque blip. In Riyadh this is usually right, but not always.
- **Building heights.** OpenMapTiles fills in heights where OSM has none, and the tiles can't tell
  estimated heights from real ones. The 3D toggle carries a note saying heights may be estimated.
- **Maneuver arrows** use SF Symbols (Apple system symbols, permitted in apps), not custom
  artwork. On CarPlay, `CPManeuver` gets the same symbols.
- The style needs an **OpenMapTiles-schema** source. Other schemas (Shortbread, Protomaps)
  would need the generator adapted.

## Navigation behaviour

- **Map matching is route-only.** Fixes snap to the active route's polyline. There's no
  road-network map matching when off-route or in free-drive, so the puck shows the filtered raw GPS.
- **Tunnels and urban canyons.** There is no dead reckoning, so with no GPS the puck stops. During
  guidance a "GPS signal weak" state is shown instead of guessing.
- **Multi-stop** works for routes made in the app (`changeDestination` and waypoints). Re-ordering
  stops in the UI is not implemented.
- **Alternatives** are requested only for two-point routes (Valhalla's limit).
- **Reroute** needs connectivity. Offline, the old route stays shown with an "offline" issue.
  There is no on-device routing.
- **Voice** uses `AVSpeechSynthesizer` with system voices. Arabic quality depends on the voices
  installed on the device.

## Platform scope

- **No instrument-cluster scene** (`CPTemplateApplicationInstrumentClusterScene`). Only the main
  CarPlay scene and the CarPlay dashboard are implemented.
- **No Live Activity or Dynamic Island** guidance.
- **No offline map downloads.**
- **No Siri or App Intents** ("navigate home").
- **iOS 17 minimum.**

## Design scope

- The visual identity is **original** ("Rumayh HUD"). It is deliberately not a reproduction of any
  video game's map, icons, palette or UI; see [`DESIGN_DIRECTION.md`](DESIGN_DIRECTION.md). The
  brief's requests for a library of game screenshots, pixel-sampled tokens and a side-by-side icon
  comparison against the game were therefore not produced.
