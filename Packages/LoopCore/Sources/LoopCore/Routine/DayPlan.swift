import Foundation

public struct Segment: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case stay(Place)
        case travel(Trip, from: Place, to: Place)
    }

    public let kind: Kind
    /// Seconds after the start of the day.
    public let start: Double
    public let end: Double

    public var isTravel: Bool {
        if case .travel = kind { return true }
        return false
    }
}

/// What the simulated person does on one local day. Segments cover the whole day without gaps;
/// the first and the last are stays at home.
public struct DayPlan: Sendable, Equatable {
    public let dayStart: Date
    public let length: Double
    /// Days since 1970 in the routine's calendar; part of every seed of the day.
    public let dayNumber: Int
    public let isWeekend: Bool
    public let segments: [Segment]

    public func index(at seconds: Double) -> Int {
        var low = 0, high = segments.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if segments[mid].start <= seconds { low = mid } else { high = mid - 1 }
        }
        return low
    }
}

public struct Planner: Sendable {
    public let routine: Routine
    public let routes: RouteBook

    static let minimumStay = 300.0
    /// The day ends at home with at least this much time left.
    static let endMargin = 60.0

    public init(routine: Routine, routes: RouteBook) {
        self.routine = routine
        self.routes = routes
    }

    /// The local day that contains `date`.
    public func day(containing date: Date) -> (start: Date, length: Double, number: Int, isWeekend: Bool) {
        let calendar = routine.calendar
        let start = calendar.startOfDay(for: date)
        let next = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: start)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let civil = utc.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)) ?? start
        let number = Int((civil.timeIntervalSince1970 / 86_400).rounded())
        let weekend = parts.weekday == 1 || parts.weekday == 7
        return (start, next.timeIntervalSince(start), number, weekend)
    }

    public func plan(for date: Date) -> DayPlan {
        let day = day(containing: date)
        let dayKey = Seed.signed(day.number)
        guard let home = routine.place(routine.home) else {
            return DayPlan(dayStart: day.start, length: day.length, dayNumber: day.number,
                           isWeekend: day.isWeekend, segments: [])
        }

        // The vehicle stays where it was parked: after a walk the person has to fetch it before
        // riding again, so a day never has a motorbike appear out of nowhere.
        struct Journey {
            var legs: [(trip: Trip, from: Place, to: Place)]
            /// Seconds spent at the vehicle between two legs.
            var pickup: Double
            var vehicleAfter: String
            var duration: Double { legs.reduce(0) { $0 + $1.trip.duration } + (legs.count > 1 ? pickup : 0) }
        }

        func leg(_ from: Place, _ to: Place, _ mode: TravelMode, seed: UInt64) -> (trip: Trip, from: Place, to: Place) {
            // A walk along a pair only known as a drive follows the same streets.
            let route = routes.route(from: from, to: to, mode: mode)
                ?? routes.route(from: from, to: to, mode: mode.isVehicle ? .walk : routine.vehicle)
            return (Trip.build(from: from, to: to, mode: mode, route: route, seed: seed), from, to)
        }

        func journey(_ from: Place, _ to: Place, vehicleAt: String, seed: UInt64) -> Journey {
            let near = from.coordinate.distance(to: to.coordinate) <= routine.walkUpToMeters
            guard routine.vehicle.isVehicle else {
                return Journey(legs: [leg(from, to, .walk, seed: seed)], pickup: 0, vehicleAfter: vehicleAt)
            }
            if vehicleAt == from.id {
                return near
                    ? Journey(legs: [leg(from, to, .walk, seed: seed)], pickup: 0, vehicleAfter: vehicleAt)
                    : Journey(legs: [leg(from, to, routine.vehicle, seed: seed)], pickup: 0, vehicleAfter: to.id)
            }
            guard !near, vehicleAt != to.id, let parked = routine.place(vehicleAt) else {
                // Close by, or the vehicle is where the person is going anyway.
                return Journey(legs: [leg(from, to, .walk, seed: seed)], pickup: 0, vehicleAfter: vehicleAt)
            }
            var random = SplitMix64(seed: Seed.mix(seed, 9))
            return Journey(
                legs: [leg(from, parked, .walk, seed: Seed.mix(seed, 1)),
                       leg(parked, to, routine.vehicle, seed: Seed.mix(seed, 2))],
                pickup: random.value(in: 90...180), vehicleAfter: to.id)
        }
        // The same journey whenever it is asked for, so the check below and the plan agree.
        func journeyHome(from place: Place, vehicleAt: String) -> Journey {
            journey(place, home, vehicleAt: vehicleAt,
                    seed: Seed.mix(routine.seed, dayKey, 3, Seed.text(place.id), Seed.text(vehicleAt)))
        }

        var segments: [Segment] = []
        var current = home
        var vehicleAt = home.id
        var clock = 0.0

        func add(_ journey: Journey, departing depart: Double) {
            segments.append(Segment(kind: .stay(current), start: clock, end: depart))
            var time = depart
            for (index, leg) in journey.legs.enumerated() {
                if index > 0 {
                    segments.append(Segment(kind: .stay(leg.from), start: time, end: time + journey.pickup))
                    time += journey.pickup
                }
                segments.append(Segment(kind: .travel(leg.trip, from: leg.from, to: leg.to),
                                        start: time, end: time + leg.trip.duration))
                time += leg.trip.duration
            }
            if let last = journey.legs.last { current = last.to }
            vehicleAt = journey.vehicleAfter
            clock = time
        }

        for (index, block) in (day.isWeekend ? routine.weekend : routine.weekday).enumerated() {
            var random = SplitMix64(seed: Seed.mix(routine.seed, dayKey, 1, UInt64(index)))
            // Drawn in a fixed order, so changing one block's chance does not reshuffle its choice.
            let skip = random.chance(block.skipChance)
            let shift = random.triangular() * Double(block.jitterMinutes) * 60
            let pick = random.unit()
            guard !skip else { continue }
            let options = block.candidates.compactMap(routine.place).filter { $0.id != current.id }
            guard !options.isEmpty else { continue }
            let destination = options[min(options.count - 1, Int(pick * Double(options.count)))]

            let depart = max(Double(block.startMinute) * 60 + shift, clock + (segments.isEmpty ? 0 : Self.minimumStay))
            let out = journey(current, destination, vehicleAt: vehicleAt,
                              seed: Seed.mix(routine.seed, dayKey, 2, UInt64(index)))
            let arrive = depart + out.duration
            // There must be time to stay a little and still get home before the day ends.
            let back = destination.id == home.id
                ? 0 : Self.minimumStay + journeyHome(from: destination, vehicleAt: out.vehicleAfter).duration
            guard arrive + back <= day.length - Self.endMargin else { continue }
            add(out, departing: depart)
        }

        if current.id != home.id {
            var random = SplitMix64(seed: Seed.mix(routine.seed, dayKey, 4))
            let back = journeyHome(from: current, vehicleAt: vehicleAt)
            let bedtime = Double(routine.bedtimeMinute) * 60
                + random.triangular() * Double(routine.bedtimeJitterMinutes) * 60
            let latest = day.length - Self.endMargin - back.duration
            add(back, departing: max(clock, min(max(bedtime, clock + Self.minimumStay), latest)))
        }
        segments.append(Segment(kind: .stay(home), start: clock, end: max(clock, day.length)))

        return DayPlan(dayStart: day.start, length: day.length, dayNumber: day.number,
                       isWeekend: day.isWeekend, segments: segments)
    }
}
