import Foundation

/// Small, fast generator with a well-defined sequence, so a seed gives the same day on every
/// platform and Swift version.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        return Self.finalize(state)
    }

    static func finalize(_ value: UInt64) -> UInt64 {
        var z = value
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// In 0..<1.
    public mutating func unit() -> Double {
        Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }

    public mutating func value(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * unit()
    }

    public mutating func chance(_ probability: Double) -> Bool {
        unit() < probability
    }

    /// Between -1 and 1, more often near 0.
    public mutating func triangular() -> Double {
        unit() - unit()
    }
}

public enum Seed {
    /// One seed from several values; the order matters.
    public static func mix(_ values: UInt64...) -> UInt64 {
        var result: UInt64 = 0x243F_6A88_85A3_08D3
        for value in values {
            result = SplitMix64.finalize(result ^ SplitMix64.finalize(value &+ 0x9E37_79B9_7F4A_7C15))
        }
        return result
    }

    /// Stable across launches, unlike `String.hashValue`.
    public static func text(_ string: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }

    public static func signed(_ value: Int) -> UInt64 { UInt64(bitPattern: Int64(value)) }
}

/// Smooth noise over time: random values at regular knots, eased in between, so it never jumps.
enum SmoothNoise {
    /// Between -1 and 1.
    static func value(seed: UInt64, time: Double, period: Double) -> Double {
        let position = time / period
        let knot = position.rounded(.down)
        let fraction = position - knot
        let a = knotValue(seed, Int64(knot))
        let b = knotValue(seed, Int64(knot) + 1)
        return a + (b - a) * smoothstep(fraction)
    }

    static func smoothstep(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return x * x * (3 - 2 * x)
    }

    private static func knotValue(_ seed: UInt64, _ knot: Int64) -> Double {
        var generator = SplitMix64(seed: Seed.mix(seed, UInt64(bitPattern: knot)))
        return generator.unit() * 2 - 1
    }
}
