# Infrastructure & operating cost estimates

**These are planning estimates, not quotes.** Provider prices change, and none were checked
against a live price list for this document. Check current pricing and terms before you commit.
Server sizes are starting points to benchmark against your own traffic, not measured figures.

## Fixed costs

| Item | Notes |
|---|---|
| Apple Developer Program | Annual membership, required for TestFlight, the App Store and the CarPlay entitlement request |
| Mac for building | Any Apple-silicon Mac with current Xcode. CI can use hosted macOS runners: GitHub Actions minutes are free for public repositories and billed at a premium for private ones |
| CarPlay test hardware | A CarPlay-capable vehicle or an aftermarket head unit, for real-world verification |

## Usage-driven services

Each service has two options.

### 1. Vector tiles + glyphs

| Option | Cost drivers |
|---|---|
| Self-hosted (Planetiler → PMTiles on object storage + CDN) | Storage is small for a Saudi or GCC extract, roughly a few GB. Cost scales mostly with **CDN egress**: each map session downloads tiles, and caching on the device and CDN brings that down. A weekly rebuild needs a machine with plenty of RAM for a few hours |
| Hosted (for example MapTiler, or another OpenMapTiles-compatible host) | Per-request or per-session pricing with free tiers. Check that the terms allow navigation use in a mobile app and how they count requests |

### 2. Routing (Valhalla)

| Option | Cost drivers |
|---|---|
| Self-hosted Valhalla (Docker), GCC extract | One mid-size VM with several cores and moderate RAM is a reasonable first guess for a country-sized graph. Benchmark route latency for Riyadh and scale horizontally. Each navigation session sends one preview request plus one per reroute |
| Hosted Valhalla-compatible API | Per-request pricing. Reroutes count, and the app limits them to one in flight and no more than once every 5 s |

### 3. Search / geocoding

| Option | Cost drivers |
|---|---|
| Self-hosted Nominatim (Saudi extract) | One VM with fast disk. The import takes hours and needs periodic updates |
| Self-hosted Pelias | Several services (Elasticsearch and others), so more operational work but better autocomplete |
| Hosted Pelias or geocoding API | Per-request pricing. The app searches when the user submits, not on every keystroke (saved places match locally), which keeps the request count down |

### 4. Key-injecting proxy (recommended for any paid API)

A small stateless service (serverless or one small VM) that adds provider keys server-side and
rate-limits per install. It costs little next to the services it fronts.

## How to estimate monthly cost

1. Estimate **monthly active users × sessions per user × requests per session**:
   - Tiles: depends on how much the map moves. Measure it with the app against a test tile server.
   - Routing: about 1–2 preview requests per trip, plus reroutes (measure how often they happen in
     Riyadh traffic).
   - Search: about 1–3 per trip.
2. Multiply by each provider's current unit price, or size self-hosted VMs from load tests.
3. Add CDN egress for tiles and glyphs. For self-hosting, this is usually the largest variable cost.

## What is free in development

Debug builds use free community services: FOSSGIS Valhalla, OSM Nominatim and OpenFreeMap. They
cost nothing, but their usage policies make them unsuitable for production. See
[`API_CONFIGURATION.md`](API_CONFIGURATION.md).
