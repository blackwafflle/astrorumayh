import Foundation

/// Result of projecting a point onto a polyline.
public struct PolylineProjection: Equatable, Sendable {
    /// Index of the segment start vertex (segment is `index ... index+1`).
    public var segmentIndex: Int
    /// Position within the segment, 0...1.
    public var fraction: Double
    /// Closest point on the line.
    public var point: Coordinate
    /// Metres from the line's start to `point`.
    public var distanceAlong: Double
    /// Metres from the query point to `point`.
    public var distanceFromLine: Double
    /// Bearing of the segment the point lies on.
    public var segmentBearing: Double
}

/// An immutable line string with precomputed cumulative distances.
public struct Polyline: Equatable, Sendable {
    public let coordinates: [Coordinate]
    /// `cumulativeDistances[i]` = metres from the first vertex to vertex `i`.
    public let cumulativeDistances: [Double]

    public init(_ coordinates: [Coordinate]) {
        self.coordinates = coordinates
        var cumulative = [Double]()
        cumulative.reserveCapacity(coordinates.count)
        var total = 0.0
        for (i, c) in coordinates.enumerated() {
            if i > 0 { total += Geo.distance(coordinates[i - 1], c) }
            cumulative.append(total)
        }
        self.cumulativeDistances = cumulative
    }

    public var length: Double { cumulativeDistances.last ?? 0 }
    public var isEmpty: Bool { coordinates.isEmpty }
    public var first: Coordinate? { coordinates.first }
    public var last: Coordinate? { coordinates.last }

    /// Coordinate at `distance` metres along the line (clamped).
    public func coordinate(atDistance distance: Double) -> Coordinate? {
        guard let first = coordinates.first else { return nil }
        guard coordinates.count > 1 else { return first }
        let d = min(max(distance, 0), length)
        let i = segmentIndex(forDistance: d)
        let segLen = cumulativeDistances[i + 1] - cumulativeDistances[i]
        let t = segLen > 0 ? (d - cumulativeDistances[i]) / segLen : 0
        return Geo.interpolate(coordinates[i], coordinates[i + 1], fraction: t)
    }

    /// Bearing of the segment containing `distance`.
    public func bearing(atDistance distance: Double) -> Double? {
        guard coordinates.count > 1 else { return nil }
        let i = segmentIndex(forDistance: min(max(distance, 0), length))
        return Geo.bearing(from: coordinates[i], to: coordinates[i + 1])
    }

    /// Index of the segment containing `distance` (binary search).
    public func segmentIndex(forDistance distance: Double) -> Int {
        guard coordinates.count > 1 else { return 0 }
        var lo = 0, hi = coordinates.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cumulativeDistances[mid] <= distance { lo = mid } else { hi = mid }
        }
        return min(lo, coordinates.count - 2)
    }

    /// Sub-line between two distances along the line.
    public func slice(from start: Double, to end: Double) -> Polyline {
        guard coordinates.count > 1, end > start,
              let a = coordinate(atDistance: start), let b = coordinate(atDistance: end) else { return Polyline([]) }
        let i0 = segmentIndex(forDistance: start) + 1
        let i1 = segmentIndex(forDistance: end)
        var coords = [a]
        if i0 <= i1 { coords.append(contentsOf: coordinates[i0...i1]) }
        coords.append(b)
        return Polyline(coords)
    }

    /// Projects `point` onto the line. When `searchFrom`/`searchTo` (segment indices) are given,
    /// only that window is examined — used by the progress tracker to stay O(window) per fix
    /// and to avoid snapping to an earlier/later pass of the same road.
    public func project(_ point: Coordinate, searchFrom: Int = 0, searchTo: Int? = nil) -> PolylineProjection? {
        guard coordinates.count > 1 else {
            guard let only = coordinates.first else { return nil }
            return PolylineProjection(segmentIndex: 0, fraction: 0, point: only, distanceAlong: 0,
                                      distanceFromLine: Geo.distance(point, only), segmentBearing: 0)
        }
        let lastSeg = coordinates.count - 2
        let from = max(0, min(searchFrom, lastSeg))
        let to = max(from, min(searchTo ?? lastSeg, lastSeg))

        // Local equirectangular frame centred on the query point (metres).
        let cosLat = cos(Geo.radians(point.latitude))
        let k = Geo.earthRadius * .pi / 180
        func xy(_ c: Coordinate) -> (Double, Double) {
            ((c.longitude - point.longitude) * cosLat * k, (c.latitude - point.latitude) * k)
        }

        var best: PolylineProjection?
        var bestDistSq = Double.infinity
        for i in from...to {
            let (ax, ay) = xy(coordinates[i])
            let (bx, by) = xy(coordinates[i + 1])
            let dx = bx - ax, dy = by - ay
            let lenSq = dx * dx + dy * dy
            var t = lenSq > 0 ? -(ax * dx + ay * dy) / lenSq : 0
            t = min(max(t, 0), 1)
            let px = ax + t * dx, py = ay + t * dy
            let dSq = px * px + py * py
            if dSq < bestDistSq {
                bestDistSq = dSq
                let segLen = cumulativeDistances[i + 1] - cumulativeDistances[i]
                best = PolylineProjection(
                    segmentIndex: i,
                    fraction: t,
                    point: Geo.interpolate(coordinates[i], coordinates[i + 1], fraction: t),
                    distanceAlong: cumulativeDistances[i] + segLen * t,
                    distanceFromLine: sqrt(dSq),
                    segmentBearing: Geo.bearing(from: coordinates[i], to: coordinates[i + 1])
                )
            }
        }
        return best
    }
}

/// Encoded-polyline codec (Google algorithm). Valhalla uses precision 6, OSRM defaults to 5.
public enum PolylineCodec {
    public enum DecodingError: Error, Equatable { case malformed }

    public static func decode(_ encoded: String, precision: Int = 6) throws -> [Coordinate] {
        let factor = pow(10.0, Double(precision))
        let bytes = Array(encoded.utf8)
        var index = 0
        var lat = 0, lon = 0
        var result: [Coordinate] = []
        result.reserveCapacity(bytes.count / 4)

        func next() throws -> Int {
            var shift = 0, value = 0
            while true {
                guard index < bytes.count else { throw DecodingError.malformed }
                let b = Int(bytes[index]) - 63
                index += 1
                guard b >= 0 else { throw DecodingError.malformed }
                value |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20 { break }
                guard shift < 64 else { throw DecodingError.malformed }
            }
            return (value & 1) != 0 ? ~(value >> 1) : (value >> 1)
        }

        while index < bytes.count {
            lat += try next()
            lon += try next()
            result.append(Coordinate(latitude: Double(lat) / factor, longitude: Double(lon) / factor))
        }
        return result
    }

    public static func encode(_ coordinates: [Coordinate], precision: Int = 6) -> String {
        let factor = pow(10.0, Double(precision))
        var out = [UInt8]()
        var prevLat = 0, prevLon = 0
        func put(_ v: Int) {
            var value = v < 0 ? ~(v << 1) : (v << 1)
            while value >= 0x20 {
                out.append(UInt8((0x20 | (value & 0x1F)) + 63))
                value >>= 5
            }
            out.append(UInt8(value + 63))
        }
        for c in coordinates {
            let lat = Int((c.latitude * factor).rounded())
            let lon = Int((c.longitude * factor).rounded())
            put(lat - prevLat); put(lon - prevLon)
            prevLat = lat; prevLon = lon
        }
        return String(decoding: out, as: UTF8.self)
    }
}
