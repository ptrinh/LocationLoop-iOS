import Foundation
import LoopCore
import UIKit

/// While Debug is on in Setup: writes what the app and its tunnel used, and the battery level, to
/// `energy.csv` in LocationLoop's folder in Files. A line is taken when the loop has just sent, so
/// measuring adds no wakeup of its own. No coordinates.
@MainActor
final class EnergyLog {
    static let shared = EnergyLog()

    /// The tunnel extension's last reading, from its answer to a heartbeat.
    var tunnel: ProcessUsage?

    static var isOn: Bool { UserDefaults.standard.bool(forKey: SettingsKey.debug) }

    static let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("energy.csv")
    private static let header =
        "time,uptime,event,screen,moving,battery,charging,lowPower,appCPU,appWakeups,appJoules,tunnelCPU,tunnelWakeups,tunnelJoules,threads\n"
    /// Seconds between lines while nothing changes.
    private static let gap = 300.0

    private var lastWrite = -Double.infinity
    private var lastThreads: [String: Double] = [:]
    private var lastKey = ""

    /// The file starts over beyond this size: about a month of staying.
    private static let maxSize = 1_000_000

    private init() {}

    static var hasFile: Bool { FileManager.default.fileExists(atPath: url.path) }

    static func delete() {
        try? FileManager.default.removeItem(at: url)
    }

    /// `event`: what happened, e.g. "sent" or "loop on". A change of screen or movement writes at once.
    func sample(_ event: String, moving: Bool = false) {
        guard Self.isOn else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let uptime = ProcessInfo.processInfo.systemUptime
        let screen: String
        switch UIApplication.shared.applicationState {
        case .active: screen = "front"
        case .inactive: screen = "inactive"
        default: screen = UIApplication.shared.isProtectedDataAvailable ? "background" : "locked"
        }
        let device = UIDevice.current
        let charging = device.batteryState == .charging || device.batteryState == .full
        let key = "\(event)|\(screen)|\(moving)|\(charging)"
        guard key != lastKey || uptime - lastWrite >= Self.gap else { return }
        lastKey = key
        lastWrite = uptime

        let app = ProcessUsage.now()
        // Where the processor time went since the last line: the five busiest thread names.
        let threads = ProcessUsage.threads()
        let busiest = threads
            .map { (name: $0.key, used: $0.value - (lastThreads[$0.key] ?? 0)) }
            .filter { $0.used >= 0.001 }
            .sorted { $0.used > $1.used }
            .prefix(5)
            .map { "\($0.name.replacingOccurrences(of: ",", with: " "))=\(String(format: "%.3f", $0.used))" }
            .joined(separator: ";")
        lastThreads = threads
        let fields: [String] = [
            ISO8601DateFormatter().string(from: Date()),
            String(format: "%.0f", uptime),
            event, screen, moving ? "1" : "0",
            String(format: "%.0f", device.batteryLevel * 100),
            charging ? "1" : "0",
            ProcessInfo.processInfo.isLowPowerModeEnabled ? "1" : "0",
            String(format: "%.3f", app.cpu), String(app.wakeups), String(format: "%.3f", app.energy),
            tunnel.map { String(format: "%.3f", $0.cpu) } ?? "",
            tunnel.map { String($0.wakeups) } ?? "",
            tunnel.map { String(format: "%.3f", $0.energy) } ?? "",
            busiest,
        ]
        append(fields.joined(separator: ",") + "\n")
    }

    private func append(_ line: String) {
        let url = Self.url
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
        let current = (try? String(contentsOf: url, encoding: .utf8))?.hasPrefix(Self.header) ?? false
        if !current || (size ?? 0) > Self.maxSize {
            try? Data(Self.header.utf8).write(to: url)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(line.utf8))
    }
}
