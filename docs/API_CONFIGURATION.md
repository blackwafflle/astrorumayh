# Provider & API configuration

All endpoints come from `Config/*.xcconfig` via Info.plist and are read by
`AppConfiguration.from(infoDictionary:)`. Keys and production hosts go in
`Config/Secrets.xcconfig`, which is git-ignored (copy `Config/Secrets.example.xcconfig`). Write
hosts without `https://`, because xcconfig treats `//` as the start of a comment.

| Setting | Purpose | Development default |
|---|---|---|
| `RM_ROUTING_HOST` / `RM_ROUTING_API_KEY` | Valhalla-compatible `/route` endpoint | `valhalla1.openstreetmap.de` (FOSSGIS community server) |
| `RM_GEOCODER_KIND` | `nominatim` or `pelias` | `nominatim` |
| `RM_GEOCODER_HOST` / `RM_GEOCODER_API_KEY` | Search + reverse geocoding | `nominatim.openstreetmap.org` |
| `RM_TILES_URL` | TileJSON of an **OpenMapTiles-schema** vector source | `tiles.openfreemap.org/planet` |
| `RM_GLYPHS_URL` | Glyph PBF template with `{fontstack}` and `{range}` | OpenFreeMap fonts |
| `RM_BUNDLE_ID`, `RM_DEVELOPMENT_TEAM` | Signing | placeholders |

## Development defaults are not for production

- **Public Nominatim** (OSMF usage policy): at most 1 request per second, a valid identifying
  User-Agent, and no search-as-you-type. The app enforces 1 req/s with a `RateLimiter` and only
  searches on submit. Saved places are matched locally as you type.
- **FOSSGIS Valhalla** is a free community service for light use only.
- **OpenFreeMap** is free with no key and no SLA. Arabic glyph coverage of its font stacks has not
  been verified (see below).
- Release builds log a fault if they still point at the community servers, and Settings shows a
  warning.

## Recommended production setup (Saudi Arabia first)

1. **Vector tiles**: run [Planetiler](https://github.com/onthegomap/planetiler) with the
   OpenMapTiles profile on the Geofabrik `gcc-states` extract (or the planet for worldwide use).
   Serve the PMTiles/MBTiles with a tile server and CDN. Alternatively use MapTiler, whose schema is
   OpenMapTiles-compatible.
2. **Glyphs**: build PBF glyph ranges from Noto Sans and Noto Sans Arabic (both OFL), for example
   with `font-maker`, merged into the "Noto Sans Regular" and "Noto Sans Bold" stacks the style
   uses. Host them next to the tiles. Without Arabic ranges, Arabic labels will not render.
3. **Routing**: self-host Valhalla from the same extract (Docker image `ghcr.io/valhalla/valhalla`),
   or use a hosted Valhalla-compatible provider. Rebuild tiles weekly for OSM freshness.
4. **Geocoding**: self-hosted Nominatim (Saudi extract) or Pelias, or a commercial Pelias host.
   Test Arabic queries such as `برج المملكة`, `مطار الملك خالد` and `طريق الملك فهد`.
5. **Keys**: anything in the app binary can be extracted. For paid providers, put a thin proxy
   (your backend) in front that adds the key server-side, rate-limits per install and strips
   nothing it doesn't need. Then point `RM_*_HOST` at the proxy.

## Saudi National Address (SPL)

The National Address API (Saudi Post / SPL) requires registration and a commercial subscription,
and its terms limit how results may be stored and displayed. It is **not integrated**: no
credentials were available and its licensing has not been reviewed. To add it, implement
`SearchProvider` (`search` + `reverse`), then compose it with the OSM geocoder (for example, try
the national address format `RRRD2929` first).

## Live traffic

No live-traffic provider is integrated, so none is shown. Arrival times come from the routing
engine's static speed model, and the UI says so ("Times estimated without live traffic").
Adding traffic needs a licensed real-time feed and a routing engine that consumes it.
