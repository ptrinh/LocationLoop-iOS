import Foundation

public enum PlaceKind: String, Codable, CaseIterable, Sendable {
    case home, work, cafe, food, gym, shop, park, other
}

public enum TravelMode: String, Codable, CaseIterable, Sendable {
    case walk, motorbike, car

    public var isVehicle: Bool { self != .walk }

    /// Cruise speed in m/s; one value is drawn per trip.
    var cruise: ClosedRange<Double> {
        switch self {
        case .walk: return 1.1...1.45
        case .motorbike: return 5.0...8.0
        case .car: return 4.0...7.0
        }
    }

    /// Mean distance between stops in meters, and how long a stop lasts in seconds.
    var stops: (every: Double, seconds: ClosedRange<Double>) {
        switch self {
        case .walk: return (500, 4...25)
        case .motorbike, .car: return (350, 6...50)
        }
    }

    /// The fastest this mode moves, for checks.
    public var topSpeed: Double { cruise.upperBound }
}

public struct Place: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var kind: PlaceKind
    public var latitude: Double
    public var longitude: Double
    /// How far the position wanders while staying, in meters.
    public var radiusMeters: Double

    public init(id: String, name: String, kind: PlaceKind, latitude: Double, longitude: Double, radiusMeters: Double = 12) {
        self.id = id
        self.name = name
        self.kind = kind
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = radiusMeters
    }

    public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
}

/// "Around `startMinute`, go to one of `candidates`."
public struct Block: Codable, Hashable, Sendable {
    /// Minutes after midnight, 0...1439.
    public var startMinute: Int
    public var jitterMinutes: Int
    public var candidates: [String]
    /// 0...1: how often the block is left out.
    public var skipChance: Double

    public init(startMinute: Int, jitterMinutes: Int = 10, candidates: [String], skipChance: Double = 0) {
        self.startMinute = startMinute
        self.jitterMinutes = jitterMinutes
        self.candidates = candidates
        self.skipChance = skipChance
    }
}

public struct Routine: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var seed: UInt64
    public var timeZone: String
    /// Place id; every day starts and ends there.
    public var home: String
    public var vehicle: TravelMode
    /// Shorter trips are walked.
    public var walkUpToMeters: Double
    /// Latest return home, minutes after midnight.
    public var bedtimeMinute: Int
    public var bedtimeJitterMinutes: Int
    public var places: [Place]
    public var weekday: [Block]
    public var weekend: [Block]

    public init(
        seed: UInt64, timeZone: String, home: String, vehicle: TravelMode = .motorbike,
        walkUpToMeters: Double = 500, bedtimeMinute: Int = 22 * 60 + 30, bedtimeJitterMinutes: Int = 30,
        places: [Place], weekday: [Block], weekend: [Block]
    ) {
        version = Self.currentVersion
        self.seed = seed
        self.timeZone = timeZone
        self.home = home
        self.vehicle = vehicle
        self.walkUpToMeters = walkUpToMeters
        self.bedtimeMinute = bedtimeMinute
        self.bedtimeJitterMinutes = bedtimeJitterMinutes
        self.places = places
        self.weekday = weekday
        self.weekend = weekend
    }

    /// A routine with nothing in it yet, for a first launch.
    public static func empty(seed: UInt64, timeZone: String) -> Routine {
        Routine(seed: seed, timeZone: timeZone, home: "", places: [], weekday: [], weekend: [])
    }

    public func place(_ id: String) -> Place? { places.first { $0.id == id } }

    public var zone: TimeZone { TimeZone(identifier: timeZone) ?? TimeZone(identifier: "UTC")! }

    public var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    public func mode(from: Place, to: Place) -> TravelMode {
        from.coordinate.distance(to: to.coordinate) <= walkUpToMeters ? .walk : vehicle
    }

    /// Every route the blocks can need. Pairs near the walking limit are listed both ways of
    /// travelling: a walk can also lead back to where the vehicle was parked.
    public func possibleTrips() -> [(from: Place, to: Place, mode: TravelMode)] {
        var ids: [String] = [home]
        for block in weekday + weekend {
            for id in block.candidates where !ids.contains(id) { ids.append(id) }
        }
        let used = ids.compactMap(place)
        var result: [(Place, Place, TravelMode)] = []
        for a in used {
            for b in used where a.id != b.id {
                let distance = a.coordinate.distance(to: b.coordinate)
                if !vehicle.isVehicle || distance <= 2 * walkUpToMeters { result.append((a, b, .walk)) }
                if vehicle.isVehicle, distance > walkUpToMeters { result.append((a, b, vehicle)) }
            }
        }
        return result
    }

    public static let maxDistanceFromHome = 30_000.0

    public func validate() throws {
        guard version == Self.currentVersion else { throw RoutineError.unsupportedVersion(version) }
        guard TimeZone(identifier: timeZone) != nil else { throw RoutineError.unknownTimeZone(timeZone) }
        var seen = Set<String>()
        for place in places {
            guard !place.id.isEmpty, seen.insert(place.id).inserted else { throw RoutineError.duplicatePlace(place.id) }
            guard place.coordinate.isValid else { throw RoutineError.badCoordinate(place.name) }
            guard place.radiusMeters.isFinite, (1...200).contains(place.radiusMeters) else {
                throw RoutineError.badRadius(place.name)
            }
        }
        guard let homePlace = place(home) else { throw RoutineError.noHome }
        for place in places where place.coordinate.distance(to: homePlace.coordinate) > Self.maxDistanceFromHome {
            throw RoutineError.tooFar(place.name)
        }
        guard (0..<1440).contains(bedtimeMinute), (0...180).contains(bedtimeJitterMinutes) else {
            throw RoutineError.badBedtime
        }
        guard walkUpToMeters.isFinite, walkUpToMeters >= 0 else { throw RoutineError.badWalkDistance }
        for (name, blocks) in [("weekday", weekday), ("weekend", weekend)] {
            var previous = -1
            for (index, block) in blocks.enumerated() {
                let label = "\(name) #\(index + 1)"
                guard (0..<1440).contains(block.startMinute) else { throw RoutineError.badStart(label) }
                guard block.startMinute >= previous else { throw RoutineError.outOfOrder(label) }
                previous = block.startMinute
                guard (0...180).contains(block.jitterMinutes) else { throw RoutineError.badJitter(label) }
                guard block.skipChance.isFinite, (0...1).contains(block.skipChance) else {
                    throw RoutineError.badSkipChance(label)
                }
                guard !block.candidates.isEmpty else { throw RoutineError.noCandidates(label) }
                for id in block.candidates where place(id) == nil {
                    throw RoutineError.unknownPlace(id, label)
                }
            }
        }
    }
}

public enum RoutineError: Error, Equatable, CustomStringConvertible, Sendable {
    case unsupportedVersion(Int)
    case unknownTimeZone(String)
    case duplicatePlace(String)
    case badCoordinate(String)
    case badRadius(String)
    case noHome
    case tooFar(String)
    case badBedtime
    case badWalkDistance
    case badStart(String)
    case outOfOrder(String)
    case badJitter(String)
    case badSkipChance(String)
    case noCandidates(String)
    case unknownPlace(String, String)

    public var description: String {
        switch self {
        case .unsupportedVersion(let version): return "Routine version \(version) is not supported."
        case .unknownTimeZone(let zone): return "Unknown time zone \"\(zone)\"."
        case .duplicatePlace(let id): return "Place id \"\(id)\" is empty or used twice."
        case .badCoordinate(let name): return "\"\(name)\" has a coordinate outside the valid range."
        case .badRadius(let name): return "\"\(name)\" needs a radius between 1 and 200 m."
        case .noHome: return "Choose which place is home."
        case .tooFar(let name): return "\"\(name)\" is more than 30 km from home."
        case .badBedtime: return "Bedtime is outside the day, or its variation is above 3 hours."
        case .badWalkDistance: return "The walking distance must be zero or more."
        case .badStart(let block): return "Block \(block) starts outside the day."
        case .outOfOrder(let block): return "Block \(block) starts before the one above it."
        case .badJitter(let block): return "Block \(block) varies by more than 3 hours."
        case .badSkipChance(let block): return "Block \(block) needs a skip chance between 0 and 1."
        case .noCandidates(let block): return "Block \(block) has no place to go to."
        case .unknownPlace(let id, let block): return "Block \(block) names the unknown place \"\(id)\"."
        }
    }
}

/// Road geometry between places, fetched once and kept.
public struct RouteBook: Equatable, Sendable {
    public private(set) var routes: [String: [Coordinate]]

    public init(routes: [String: [Coordinate]] = [:]) { self.routes = routes }

    /// Walking and driving routes differ; motorbikes use the driving one.
    public static func key(from: Place, to: Place, mode: TravelMode) -> String {
        "\(from.id)>\(to.id):\(mode.isVehicle ? "drive" : "walk")"
    }

    /// Ties a stored route to the coordinates it was made for, so moving a place drops it.
    static func stamp(_ from: Place, _ to: Place) -> [Coordinate] { [from.coordinate, to.coordinate] }

    public func route(from: Place, to: Place, mode: TravelMode) -> [Coordinate]? {
        guard let stored = routes[Self.key(from: from, to: to, mode: mode)], stored.count >= 4 else { return nil }
        // The first two entries are the stamp.
        guard Array(stored.prefix(2)) == Self.stamp(from, to) else { return nil }
        return Array(stored.dropFirst(2))
    }

    public mutating func store(_ points: [Coordinate], from: Place, to: Place, mode: TravelMode) {
        let simplified = Path(points, minimumSpacing: 3).points
        routes[Self.key(from: from, to: to, mode: mode)] = Self.stamp(from, to) + simplified
    }

    /// Drops routes no trip of `routine` can use any more.
    public mutating func prune(for routine: Routine) {
        let wanted = Set(routine.possibleTrips().map { Self.key(from: $0.from, to: $0.to, mode: $0.mode) })
        routes = routes.filter { wanted.contains($0.key) }
    }

    public func missing(for routine: Routine) -> [(from: Place, to: Place, mode: TravelMode)] {
        routine.possibleTrips().filter { route(from: $0.from, to: $0.to, mode: $0.mode) == nil }
    }
}

extension RouteBook: Codable {
    // Flat number arrays keep the file a fraction of the size of keyed objects.
    public init(from decoder: Decoder) throws {
        let flat = try decoder.singleValueContainer().decode([String: [Double]].self)
        routes = flat.mapValues { numbers in
            stride(from: 0, to: numbers.count - 1, by: 2).map {
                Coordinate(latitude: numbers[$0], longitude: numbers[$0 + 1])
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(routes.mapValues { $0.flatMap { [$0.latitude, $0.longitude] } })
    }
}
