import Foundation

/// A WGS-84 position. Kept free of CoreLocation so the package builds on Linux.
public struct Coordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    static let earthRadius = 6_371_000.0

    public var isValid: Bool {
        latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180
    }

    /// Great-circle distance in meters.
    public func distance(to other: Coordinate) -> Double {
        let lat1 = latitude * .pi / 180, lat2 = other.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (other.longitude - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * Self.earthRadius * asin(min(1, sqrt(a)))
    }

    /// Moved by meters to the north and east. Accurate enough for the few hundred meters used here.
    public func offset(north: Double, east: Double) -> Coordinate {
        let dLat = north / Self.earthRadius * 180 / .pi
        let dLon = east / (Self.earthRadius * max(0.01, cos(latitude * .pi / 180))) * 180 / .pi
        return Coordinate(latitude: latitude + dLat, longitude: longitude + dLon)
    }

    /// Direction to `other` in radians, clockwise from north.
    public func bearing(to other: Coordinate) -> Double {
        let lat1 = latitude * .pi / 180, lat2 = other.latitude * .pi / 180
        let dLon = (other.longitude - longitude) * .pi / 180
        return atan2(sin(dLon) * cos(lat2), cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon))
    }

    static func lerp(_ a: Coordinate, _ b: Coordinate, _ t: Double) -> Coordinate {
        Coordinate(latitude: a.latitude + (b.latitude - a.latitude) * t,
                   longitude: a.longitude + (b.longitude - a.longitude) * t)
    }
}

/// A line of points with distances along it.
public struct Path: Sendable, Equatable {
    public let points: [Coordinate]
    /// Distance from the first point to each point, in meters.
    let cumulative: [Double]

    public var length: Double { cumulative.last ?? 0 }

    /// Points closer than `minimumSpacing` to the one before are dropped, the last one is kept.
    public init(_ raw: [Coordinate], minimumSpacing: Double = 0.5) {
        var kept: [Coordinate] = []
        for (index, point) in raw.enumerated() {
            guard let last = kept.last else { kept.append(point); continue }
            let isLast = index == raw.count - 1
            if last.distance(to: point) >= minimumSpacing {
                kept.append(point)
            } else if isLast, kept.count > 1 {
                kept[kept.count - 1] = point
            }
        }
        var sums: [Double] = []
        var total = 0.0
        for (index, point) in kept.enumerated() {
            if index > 0 { total += kept[index - 1].distance(to: point) }
            sums.append(total)
        }
        points = kept
        cumulative = sums
    }

    /// The position `distance` meters along the path and the heading there, in radians.
    public func point(at distance: Double) -> (coordinate: Coordinate, heading: Double) {
        guard let first = points.first else { return (Coordinate(latitude: 0, longitude: 0), 0) }
        guard points.count > 1 else { return (first, 0) }
        let d = min(max(distance, 0), length)
        // First vertex past d.
        var low = 1, high = points.count - 1
        while low < high {
            let mid = (low + high) / 2
            if cumulative[mid] < d { low = mid + 1 } else { high = mid }
        }
        let a = points[low - 1], b = points[low]
        let span = cumulative[low] - cumulative[low - 1]
        let t = span > 0 ? (d - cumulative[low - 1]) / span : 0
        return (Coordinate.lerp(a, b, t), a.bearing(to: b))
    }

    /// How sharply the path turns at each inner vertex, in radians (0 = straight on).
    func turns() -> [(distance: Double, angle: Double)] {
        guard points.count > 2 else { return [] }
        return (1..<points.count - 1).map { index in
            let before = points[index - 1].bearing(to: points[index])
            let after = points[index].bearing(to: points[index + 1])
            var delta = abs(after - before)
            if delta > .pi { delta = 2 * .pi - delta }
            return (cumulative[index], delta)
        }
    }
}
