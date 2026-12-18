import Foundation

/// A WGS-84 coordinate. Independent of CoreLocation so it can be used on every platform.
public struct Coordinate: Hashable, Codable, Sendable, CustomStringConvertible {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    public var description: String { String(format: "%.6f,%.6f", latitude, longitude) }
}

/// Axis-aligned bounding box in degrees.
public struct BoundingBox: Hashable, Codable, Sendable {
    public var southWest: Coordinate
    public var northEast: Coordinate

    public init(southWest: Coordinate, northEast: Coordinate) {
        self.southWest = southWest
        self.northEast = northEast
    }

    public init?(coordinates: [Coordinate]) {
        guard let first = coordinates.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude
        for c in coordinates.dropFirst() {
            minLat = min(minLat, c.latitude); maxLat = max(maxLat, c.latitude)
            minLon = min(minLon, c.longitude); maxLon = max(maxLon, c.longitude)
        }
        self.init(southWest: .init(latitude: minLat, longitude: minLon), northEast: .init(latitude: maxLat, longitude: maxLon))
    }

    public func contains(_ c: Coordinate) -> Bool {
        (southWest.latitude...northEast.latitude).contains(c.latitude)
            && (southWest.longitude...northEast.longitude).contains(c.longitude)
    }

    /// Box of roughly `radius` metres around a centre (used for search viewboxes).
    public static func around(_ center: Coordinate, radius: Double) -> BoundingBox {
        let sw = Geo.destination(from: Geo.destination(from: center, distance: radius, bearing: 180), distance: radius, bearing: 270)
        let ne = Geo.destination(from: Geo.destination(from: center, distance: radius, bearing: 0), distance: radius, bearing: 90)
        return BoundingBox(southWest: sw, northEast: ne)
    }
}

/// Spherical-earth geodesy helpers. Accuracy (≈0.3 %) is ample for navigation over city distances.
public enum Geo {
    public static let earthRadius: Double = 6_371_008.8

    @inlinable public static func radians(_ deg: Double) -> Double { deg * .pi / 180 }
    @inlinable public static func degrees(_ rad: Double) -> Double { rad * 180 / .pi }

    /// Great-circle distance in metres (haversine).
    public static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        let lat1 = radians(a.latitude), lat2 = radians(b.latitude)
        let dLat = lat2 - lat1
        let dLon = radians(b.longitude - a.longitude)
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    /// Initial bearing from `a` to `b`, degrees clockwise from true north in [0, 360).
    public static func bearing(from a: Coordinate, to b: Coordinate) -> Double {
        let lat1 = radians(a.latitude), lat2 = radians(b.latitude)
        let dLon = radians(b.longitude - a.longitude)
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return normalizeBearing(degrees(atan2(y, x)))
    }

    /// Point reached by travelling `distance` metres from `start` on `bearing`.
    public static func destination(from start: Coordinate, distance: Double, bearing: Double) -> Coordinate {
        let delta = distance / earthRadius
        let theta = radians(bearing)
        let lat1 = radians(start.latitude), lon1 = radians(start.longitude)
        let lat2 = asin(sin(lat1) * cos(delta) + cos(lat1) * sin(delta) * cos(theta))
        let lon2 = lon1 + atan2(sin(theta) * sin(delta) * cos(lat1), cos(delta) - sin(lat1) * sin(lat2))
        var lon = degrees(lon2)
        lon = (lon + 540).truncatingRemainder(dividingBy: 360) - 180
        return Coordinate(latitude: degrees(lat2), longitude: lon)
    }

    public static func normalizeBearing(_ b: Double) -> Double {
        let r = b.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    /// Signed smallest difference `b - a` in (-180, 180].
    public static func angleDifference(_ a: Double, _ b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }

    /// Linear interpolation between two coordinates (fine for short segments).
    public static func interpolate(_ a: Coordinate, _ b: Coordinate, fraction t: Double) -> Coordinate {
        Coordinate(latitude: a.latitude + (b.latitude - a.latitude) * t,
                   longitude: a.longitude + (b.longitude - a.longitude) * t)
    }
}
