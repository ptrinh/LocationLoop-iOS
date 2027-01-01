import Foundation
import LoopCore

enum SettingsKey {
    /// Must match the hostname the pairing file was created with.
    static let hostname = "pairingHostname"
    static let lastPort = "lastPairingPort"
    /// Seconds between sends while the simulated person stays in one place.
    static let stayInterval = "stayInterval"
    /// Meters the reported position wanders while staying; 0 turns it off.
    static let driftMeters = "driftMeters"
    /// A simulated position was sent and not yet cleared; survives the app being ended.
    static let simulated = "locationSimulated"
    /// "autopilot" follows the routine, "manual" holds the spot the owner chose.
    static let pilotMode = "pilotMode"
    static let manualLatitude = "manualLatitude"
    static let manualLongitude = "manualLongitude"
    static let manualPlace = "manualPlace"
    /// The loop was on when the app last ran; it starts again by itself.
    static let wasRunning = "loopWasRunning"
    /// Debug in Setup: measure what the app and its tunnel use.
    static let debug = "debugMode"
    /// With Debug on, the screen does not turn off while the app is in front.
    static let keepScreenOn = "keepScreenOn"
}

enum Defaults {
    static let hostname = "locationloop"

    static func register() {
        UserDefaults.standard.register(defaults: [
            SettingsKey.hostname: hostname,
            SettingsKey.stayInterval: Cadence.defaultStay,
            SettingsKey.driftMeters: Persona.defaultDrift,
        ])
    }

    static var hostnameValue: String {
        let stored = UserDefaults.standard.string(forKey: SettingsKey.hostname)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return stored.isEmpty ? hostname : stored
    }
}
