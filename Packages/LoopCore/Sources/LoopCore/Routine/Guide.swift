import Foundation

/// A position the owner chose by hand. The reported point stays there, with the same receiver
/// noise as a stay in the routine, until the owner chooses another.
public struct ManualSpot: Sendable, Equatable {
    public var coordinate: Coordinate
    /// Set when the spot is one of the routine's places.
    public var placeID: String?
    public var seed: UInt64
    public var driftMeters: Double

    public init(coordinate: Coordinate, placeID: String? = nil, seed: UInt64, driftMeters: Double = 0) {
        self.coordinate = coordinate
        self.placeID = placeID
        self.seed = seed
        self.driftMeters = min(max(driftMeters, Persona.driftRange.lowerBound), Persona.driftRange.upperBound)
    }

    public func fix(at date: Date) -> Fix {
        let absolute = date.timeIntervalSince1970
        let jitterKey = Seed.mix(seed, 30)
        let driftKey = Seed.mix(seed, 31)
        let jitter = Persona.stayJitter
        let drift = driftMeters * 0.5.squareRoot()
        let north = SmoothNoise.value(seed: jitterKey, time: absolute, period: jitter.period) * jitter.meters
            + SmoothNoise.value(seed: driftKey, time: absolute, period: Persona.driftPeriod) * drift
        let east = SmoothNoise.value(seed: jitterKey ^ 0xA5A5, time: absolute, period: jitter.period) * jitter.meters
            + SmoothNoise.value(seed: driftKey ^ 0xA5A5, time: absolute, period: Persona.driftPeriod) * drift
        return Fix(coordinate: coordinate.offset(north: north, east: east), isMoving: false, speed: 0,
                   mode: nil, placeID: placeID, destinationID: nil, untilChange: .infinity)
    }
}

/// What decides the position: the routine, or the owner.
public enum Guide: Sendable {
    case autopilot(Persona)
    case manual(ManualSpot)

    public func fix(at date: Date) -> Fix? {
        switch self {
        case .autopilot(let persona): return persona.fix(at: date)
        case .manual(let spot): return spot.fix(at: date)
        }
    }
}
