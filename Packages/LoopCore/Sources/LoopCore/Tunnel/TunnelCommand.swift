import Foundation

/// Experiment (SPEC §8): asks the tunnel extension to hold the location channel itself, so the
/// app need not stay alive. Sent as a provider message; heartbeats are not JSON and stay apart.
public struct TunnelCommand: Codable, Equatable, Sendable {
    public enum Operation: String, Codable, Sendable {
        /// Can the extension reach this device's pairing service through its own tunnel?
        case probe
        /// Open the channel in the extension and set the position.
        case hold
        case status
        /// Clear the position and close the channel.
        case release
    }

    public var operation: Operation
    public var port: UInt16?
    public var hostname: String?
    public var pairing: Data?
    public var latitude: Double?
    public var longitude: Double?

    public init(
        _ operation: Operation, port: UInt16? = nil, hostname: String? = nil, pairing: Data? = nil,
        latitude: Double? = nil, longitude: Double? = nil
    ) {
        self.operation = operation
        self.port = port
        self.hostname = hostname
        self.pairing = pairing
        self.latitude = latitude
        self.longitude = longitude
    }

    public var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public init?(data: Data) {
        guard data.first == UInt8(ascii: "{"), let value = try? JSONDecoder().decode(Self.self, from: data) else {
            return nil
        }
        self = value
    }
}

/// The extension's answer to a `TunnelCommand`. `lines` never hold coordinates.
public struct TunnelReport: Codable, Equatable, Sendable {
    public var holding: Bool
    public var lines: [String]
    /// The position the extension holds, for the app to compare with what iOS reports.
    public var latitude: Double?
    public var longitude: Double?

    public init(holding: Bool, lines: [String], latitude: Double? = nil, longitude: Double? = nil) {
        self.holding = holding
        self.lines = lines
        self.latitude = latitude
        self.longitude = longitude
    }

    public var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public init?(data: Data) {
        guard let value = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = value
    }
}
