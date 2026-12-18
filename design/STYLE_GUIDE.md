# Rumayh HUD — map style guide

Original style for AstroRumayh. Source of truth: [`tokens.json`](tokens.json). Generator:
[`../tools/build_style.py`](../tools/build_style.py). Output: `App/Resources/Styles/rumayh-{day,night}-{en,ar}.json`.
Each output passes `gl-style-validate` from `@maplibre/maplibre-gl-style-spec`.

## Data schema

The style uses the OpenMapTiles v3 vector schema: `transportation`, `transportation_name`,
`building`, `landuse`, `landcover`, `park`, `water`, `waterway`, `aeroway`, `aerodrome_label`,
`place`, `poi` and `water_name`. Any provider serving that schema works: self-hosted Planetiler
output, MapTiler, or OpenFreeMap for development.

## Layer order (bottom → top)

1. Background (desert land), landcover (sand, farmland, grass, wood), landuse (residential,
   commercial, industrial), parks, water, waterways, aeroways.
2. Flat building footprints, z13–15.5 (they fade in from z13).
3. Tunnels: dashed casing at 55 % opacity.
4. Surface roads: all casings first, then all fills, minor → motorway, so junctions merge cleanly.
5. Rail (dashed) and paths.
6. Bridges: drawn last so they sit over the roads below them.
7. 3D buildings, z15+: `render_height` / `render_min_height`, fade-in over z15–15.6.
8. **Route overlay**: alternatives, then casing, travelled part, and remaining part.
9. Labels (water, roads along the line) and **POI blips**, one layer per Index category so the
   Index can toggle them.
10. Airport blips, neighbourhood labels (caps, tracked) and city labels.
11. Markers (destination/waypoint pins, saved places, selected POI). They always show and are
    never hidden by collisions.

## Road hierarchy (fill width px at z14 / z18)

| Class | z14 | z18 | Day fill / casing | Night fill / casing |
|---|---|---|---|---|
| motorway | 6.5 | 30 | `#FFC46E` / `#B7853A` | `#B9853F` / `#0D1014` |
| trunk | 5.5 | 26 | `#FFDBA0` / `#B9955E` | `#8E7448` / `#0D1014` |
| primary | 4.5 | 22 | `#FFFFFF` / `#B6A587` | `#5E6873` / `#0D1014` |
| secondary + tertiary | ~3.5 | 17 | `#FFFFFF` / `#C2B39A` | `#4E5761` / `#0D1014` |
| minor | 1.6 | 13 | `#FBF7EF` / `#CEC0A8` | `#3D454E` / `#0D1014` |
| service / track | ~1.0 | 7 | `#F5EFE3` / `#D3C6B0` | `#343B43` / `#0D1014` |

Ramps and links (`ramp = 1`) are drawn at 60 % width. Casing adds up to 3 px at z18. Widths
interpolate exponentially with base 1.4.

## Labels

- English styles use `name:en`, then `name_en`, then `name:latin`, then `name`. Arabic styles use
  `name:ar`, then `name`.
- Font stacks are "Noto Sans Regular" and "Noto Sans Bold" (OFL). Production should self-host
  glyph PBFs that include Arabic coverage (see API_CONFIGURATION.md).
- POI labels appear from z16 and are optional, so the icon wins a collision.

## Camera

| Mode | Pitch (3D / 2D) | Zoom |
|---|---|---|
| Browsing (iPhone) | 40° / 0° | user |
| Guidance | 55° / 0° | 17 below 30 km/h → 15 above 120 km/h; ≥16.8 within 250 m of a maneuver |
| Walking | 55° / 0° | 17.5 |

During guidance the view is heading-up (`followWithCourse`), with the puck placed in the lower
third of the screen.
