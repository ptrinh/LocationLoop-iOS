import Foundation

/// One journey between two places, compiled into legs so the position at any moment is a lookup.
public struct Trip: Sendable, Equatable {
    public let fromID: String
    public let toID: String
    public let mode: TravelMode
    public let path: Path
    /// False when no road route was known and the path is a straight line.
    public let hasRoute: Bool
    public let duration: Double

    struct Step: Sendable, Equatable {
        /// Seconds after departure.
        let start: Double
        let duration: Double
        /// Meters along the path where the step begins.
        let distance: Double
        /// 0 for a pause.
        let speed: Double
    }

    let steps: [Step]

    static let slowZone = 12.0
    static let sharpTurn = 45.0 * Double.pi / 180
    /// No stops this close to either end: nobody halts in their own doorway.
    static let quietEnds = 20.0

    public static func build(from: Place, to: Place, mode: TravelMode, route: [Coordinate]?, seed: UInt64) -> Trip {
        var random = SplitMix64(seed: seed)
        let inner = route ?? []
        let path = Path([from.coordinate] + inner + [to.coordinate])
        let length = path.length
        let cruise = random.value(in: mode.cruise)

        // Slower around sharp corners.
        var slow: [ClosedRange<Double>] = []
        for turn in path.turns() where turn.angle > sharpTurn {
            let zone = max(0, turn.distance - slowZone)...min(length, turn.distance + slowZone)
            if let last = slow.last, last.upperBound >= zone.lowerBound {
                slow[slow.count - 1] = last.lowerBound...max(last.upperBound, zone.upperBound)
            } else {
                slow.append(zone)
            }
        }

        // Traffic lights, crossings, a look at the phone.
        var pauses: [Double: Double] = [:]
        let stops = mode.stops
        var at = stops.every * random.value(in: 0.3...1.3)
        while at < length - quietEnds {
            let seconds = random.value(in: stops.seconds)
            if at > quietEnds { pauses[at] = seconds }
            at += stops.every * random.value(in: 0.4...1.6)
        }

        var cuts = Set<Double>([0, length])
        for zone in slow { cuts.insert(zone.lowerBound); cuts.insert(zone.upperBound) }
        for distance in pauses.keys { cuts.insert(distance) }
        let ordered = cuts.sorted()

        var steps: [Step] = []
        var clock = 0.0
        for index in 0..<max(0, ordered.count - 1) {
            let a = ordered[index], b = ordered[index + 1]
            if let seconds = pauses[a] {
                steps.append(Step(start: clock, duration: seconds, distance: a, speed: 0))
                clock += seconds
            }
            guard b - a > 1e-6 else { continue }
            let middle = (a + b) / 2
            let speed = cruise * (slow.contains { $0.contains(middle) } ? 0.5 : 1)
            let seconds = (b - a) / speed
            steps.append(Step(start: clock, duration: seconds, distance: a, speed: speed))
            clock += seconds
        }
        if steps.isEmpty {
            // Two places at the same spot: still a moment between them.
            steps = [Step(start: 0, duration: 5, distance: 0, speed: 0)]
            clock = 5
        }
        return Trip(fromID: from.id, toID: to.id, mode: mode, path: path, hasRoute: route != nil,
                    duration: clock, steps: steps)
    }

    /// How far along the path and how fast, `elapsed` seconds after departure.
    public func state(at elapsed: Double) -> (distance: Double, speed: Double) {
        let time = min(max(elapsed, 0), duration)
        var low = 0, high = steps.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if steps[mid].start <= time { low = mid } else { high = mid - 1 }
        }
        let step = steps[low]
        let into = min(time - step.start, step.duration)
        return (min(step.distance + step.speed * into, path.length), time >= duration ? 0 : step.speed)
    }
}
