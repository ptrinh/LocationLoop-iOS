import Foundation

/// Where the simulated person is at one moment.
public struct Fix: Sendable, Equatable {
    public var coordinate: Coordinate
    public var isMoving: Bool
    /// m/s; 0 while staying or stopped on the way.
    public var speed: Double
    public var mode: TravelMode?
    /// While staying.
    public var placeID: String?
    /// While on the way.
    public var destinationID: String?
    /// Seconds to the next change between staying and moving.
    public var untilChange: Double
}

/// The simulated person: a position for every moment, the same one whenever it is asked for.
public final class Persona: @unchecked Sendable {
    public let routine: Routine
    public let routes: RouteBook
    /// How far the reported position wanders from where the person is while staying, in meters.
    public let driftMeters: Double
    private let planner: Planner
    private let lock = NSLock()
    private var cached: [DayPlan] = []

    /// Seconds over which the position eases between a place's center and the spot inside it.
    static let spotGlide = 30.0
    static let jitterFade = 5.0
    static let stayJitter = (meters: 3.0, period: 40.0)
    static let moveJitter = (meters: 2.5, period: 8.0)
    /// The spot inside a place stays within this share of its radius.
    static let spotShare = 0.6
    /// Slow enough to look like a receiver indoors settling, not like walking.
    static let driftPeriod = 240.0
    static let driftFade = 60.0
    public static let driftRange = 0.0...50.0
    public static let defaultDrift = 30.0

    public init(routine: Routine, routes: RouteBook, driftMeters: Double = 0) {
        self.routine = routine
        self.routes = routes
        self.driftMeters = min(max(driftMeters, Self.driftRange.lowerBound), Self.driftRange.upperBound)
        planner = Planner(routine: routine, routes: routes)
    }

    public func plan(for date: Date) -> DayPlan {
        lock.lock()
        defer { lock.unlock() }
        if let hit = cached.first(where: { date >= $0.dayStart && date < $0.dayStart.addingTimeInterval($0.length) }) {
            return hit
        }
        let plan = planner.plan(for: date)
        // Today and a neighbour: around midnight both are asked for in turn.
        cached = Array((cached + [plan]).suffix(2))
        return plan
    }

    /// nil while the routine has no home.
    public func fix(at date: Date) -> Fix? {
        let plan = plan(for: date)
        guard !plan.segments.isEmpty else { return nil }
        let seconds = date.timeIntervalSince(plan.dayStart)
        let index = plan.index(at: seconds)
        let segment = plan.segments[index]
        let absolute = date.timeIntervalSince1970
        let untilChange = max(0, segment.end - seconds)

        // Fades at the edges that border a journey, so staying and moving meet in one point.
        let afterTravel = index > 0 && plan.segments[index - 1].isTravel
        let beforeTravel = index < plan.segments.count - 1 && plan.segments[index + 1].isTravel
        func fade(_ length: Double, start: Bool, end: Bool) -> Double {
            let rise = start ? SmoothNoise.smoothstep((seconds - segment.start) / length) : 1
            let fall = end ? SmoothNoise.smoothstep((segment.end - seconds) / length) : 1
            return min(rise, fall)
        }

        switch segment.kind {
        case .stay(let place):
            let spot = spotOffset(place, at: absolute)
            let glide = fade(Self.spotGlide, start: afterTravel, end: beforeTravel)
            let jitterGain = Self.stayJitter.meters * fade(Self.jitterFade, start: afterTravel, end: beforeTravel)
            let key = Seed.mix(routine.seed, Seed.text(place.id), 20)
            // Per axis 1/sqrt(2) of the setting, so the wander stays within `driftMeters` of the spot.
            let driftGain = driftMeters * 0.5.squareRoot() * fade(Self.driftFade, start: afterTravel, end: beforeTravel)
            let driftKey = Seed.mix(routine.seed, Seed.text(place.id), 22)
            let north = spot.north * glide
                + SmoothNoise.value(seed: key, time: absolute, period: Self.stayJitter.period) * jitterGain
                + SmoothNoise.value(seed: driftKey, time: absolute, period: Self.driftPeriod) * driftGain
            let east = spot.east * glide
                + SmoothNoise.value(seed: key ^ 0xA5A5, time: absolute, period: Self.stayJitter.period) * jitterGain
                + SmoothNoise.value(seed: driftKey ^ 0xA5A5, time: absolute, period: Self.driftPeriod) * driftGain
            return Fix(coordinate: place.coordinate.offset(north: north, east: east), isMoving: false, speed: 0,
                       mode: nil, placeID: place.id, destinationID: nil, untilChange: untilChange)

        case .travel(let trip, _, let destination):
            let state = trip.state(at: seconds - segment.start)
            let onPath = trip.path.point(at: state.distance)
            let gain = Self.moveJitter.meters * fade(Self.jitterFade, start: true, end: true)
            let key = Seed.mix(routine.seed, 21)
            let along = SmoothNoise.value(seed: key, time: absolute, period: Self.moveJitter.period) * gain
            let lateral = SmoothNoise.value(seed: key ^ 0x5A5A, time: absolute, period: Self.moveJitter.period) * gain
            let heading = onPath.heading
            let north = along * cos(heading) - lateral * sin(heading)
            let east = along * sin(heading) + lateral * cos(heading)
            return Fix(coordinate: onPath.coordinate.offset(north: north, east: east), isMoving: true,
                       speed: state.speed, mode: trip.mode, placeID: nil, destinationID: destination.id,
                       untilChange: untilChange)
        }
    }

    /// Where inside the place the person is: a new spot every 10 to 40 minutes (fixed per place),
    /// reached in a short glide.
    private func spotOffset(_ place: Place, at absolute: Double) -> (north: Double, east: Double) {
        let placeKey = Seed.text(place.id)
        let slot = 600 + Double(Seed.mix(routine.seed, placeKey, 11) % 1800)
        let index = (absolute / slot).rounded(.down)
        let into = absolute - index * slot

        func spot(_ slotIndex: Double) -> (Double, Double) {
            var random = SplitMix64(seed: Seed.mix(routine.seed, placeKey, 12, UInt64(bitPattern: Int64(slotIndex))))
            let radius = Self.spotShare * place.radiusMeters * random.unit().squareRoot()
            let angle = 2 * Double.pi * random.unit()
            return (radius * cos(angle), radius * sin(angle))
        }
        let now = spot(index), before = spot(index - 1)
        let glide = SmoothNoise.smoothstep(into / Self.spotGlide)
        return (before.0 + (now.0 - before.0) * glide, before.1 + (now.1 - before.1) * glide)
    }
}

/// How often the position is sent. Sending is what costs battery, so it follows what the person does.
public enum Cadence {
    public static let stayRange = 20.0...90.0
    public static let defaultStay = 45.0

    public static func interval(for fix: Fix, stay: Double = defaultStay) -> (seconds: Double, tolerance: Double) {
        let base: Double, tolerance: Double
        if !fix.isMoving {
            base = min(max(stay, stayRange.lowerBound), stayRange.upperBound)
            tolerance = base / 3
        } else if fix.mode == .walk {
            (base, tolerance) = (5, 1)
        } else {
            (base, tolerance) = (3, 0.5)
        }
        // Wake at the change, so a departure is not late by a whole staying interval.
        let untilChange = fix.untilChange + 0.2
        guard untilChange < base else { return (base, tolerance) }
        return (max(1, untilChange), min(tolerance, 0.5))
    }

    /// A system fix farther than this from the sent position means iOS dropped the simulation.
    public static func jumpThreshold(for fix: Fix?) -> Double {
        fix?.mode?.isVehicle == true ? 400 : 200
    }

    /// Seconds before the next attempt after `failures` failed ones: 3, 6, 12 ... 60.
    public static func retryDelay(failures: Int) -> Double {
        min(60, 3 * pow(2, Double(min(max(failures - 1, 0), 5))))
    }
}
