import Foundation
import LoopCore

enum SettingsKey {
    /// Must match the hostname the pairing file was created with.
    static let hostname = "pairingHostname"
    static let lastPort = "lastPairingPort"
    /// Seconds between sends while the simulated person stays in one place.
    static let stayInterval = "stayInterval"
    /// The loop was on when the app last ran; it starts again by itself.
    static let wasRunning = "loopWasRunning"
}

enum Defaults {
    static let hostname = "locationloop"

    static func register() {
        UserDefaults.standard.register(defaults: [
            SettingsKey.hostname: hostname,
            SettingsKey.stayInterval: Cadence.defaultStay,
        ])
    }

    static var hostnameValue: String {
        let stored = UserDefaults.standard.string(forKey: SettingsKey.hostname)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return stored.isEmpty ? hostname : stored
    }
}
