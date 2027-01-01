import CoreLocation
import Foundation
import LoopCore
import UIKit

/// Keeps the simulated person's position on the device: connects, sends in the rhythm the
/// person moves in, and reconnects when iOS or the network ends the connection.
@MainActor
final class LoopSession: ObservableObject {
    enum State: Equatable {
        case idle
        case connecting(String)
        case running
        /// Not connected right now; the real location is visible until the next attempt works.
        case reconnecting(String)
        /// Stopped; the owner has to do something first.
        case failed(String)

        var isOn: Bool {
            switch self {
            case .idle, .failed: return false
            default: return true
            }
        }
    }

    struct LogLine: Identifiable {
        let id: Int
        let time: Date
        let text: String
    }

    @Published private(set) var state: State = .idle
    /// The position last sent to the device.
    @Published private(set) var fix: Fix?
    @Published private(set) var lastSent: Date?
    /// The simulated position when the loop last went off. iOS can go on reporting it for a while.
    @Published private(set) var leftBehind: Coordinate?
    @Published private(set) var log: [LogLine] = []
    /// Another VPN is selected in Settings; switching back needs the owner's tap.
    @Published private(set) var needsTakeover = false
    @Published private(set) var locationDenied = false
    /// The loop is off but the device may still report a simulated position.
    @Published private(set) var staleSimulation = UserDefaults.standard.bool(forKey: SettingsKey.simulated)

    private var link = DeviceLink()
    private let tunnel = LoopbackTunnel()
    private let keepAlive = KeepAlive()
    private var guide: Guide?
    private var task: Task<Void, Never>?
    private var sleeper: Task<Void, Never>?
    /// Counts starts and stops, so work begun before the last one steps aside.
    private var generation = 0
    private var failures = 0
    private var logCount = 0

    private static let fallbackSendGap = 3.0

    init() {
        tunnel.log = { [weak self] line in self?.write(line) }
        tunnel.onDrop = { [weak self] removed in self?.tunnelDropped(removed: removed) }
        keepAlive.onStatus = { [weak self] line in self?.write(line) }
        keepAlive.onDeniedChange = { [weak self] denied in self?.locationDenied = denied }
        keepAlive.onFix = { [weak self] location in
            self?.check(systemFix: location.coordinate, accuracy: location.horizontalAccuracy)
        }
    }

    // MARK: - Control

    /// `byOwner`: a tap, which also agrees to add the VPN configuration or to switch back to it.
    func start(_ guide: Guide, byOwner: Bool) {
        guard !state.isOn else { return update(guide) }
        self.guide = guide
        generation += 1
        failures = 0
        needsTakeover = false
        leftBehind = nil
        staleSimulation = false
        UserDefaults.standard.set(true, forKey: SettingsKey.wasRunning)
        Notifier.disarmGone()
        if byOwner {
            tunnel.allowCreate = true
            tunnel.allowTakeover = true
            Notifier.askOnce()
        }
        keepAlive.start()
        state = .connecting("Connecting")
        write("loop on")
        EnergyLog.shared.sample("loop on")
        let started = generation
        task = Task { [weak self] in await self?.run(started) }
    }

    func stop() async {
        guard state != .idle else { return }
        generation += 1
        task?.cancel()
        sleeper?.cancel()
        task = nil
        UserDefaults.standard.set(false, forKey: SettingsKey.wasRunning)
        keepAlive.stop()
        Notifier.clear()
        Notifier.disarmGone()
        state = .idle
        EnergyLog.shared.sample("loop off")
        leftBehind = fix?.coordinate
        fix = nil
        needsTakeover = false
        // Only an open channel can clear; with it closed, clear() has nothing to send.
        if !link.isStuck, link.isOpen, (try? await link.clear()) != nil {
            markSimulated(false)
            await tunnel.stop()
            write("loop off, real location restored")
        } else if UserDefaults.standard.bool(forKey: SettingsKey.simulated) {
            write("loop off, connecting once more to restore the real location")
            restoreRealLocation()
        } else {
            await link.close()
            await tunnel.stop()
            write("loop off")
        }
    }

    /// Connects only to clear a simulated position left behind, for example after the app was
    /// ended while the loop was on.
    func restoreRealLocation() {
        guard !state.isOn else { return }
        generation += 1
        let started = generation
        state = .connecting("Restoring the real location")
        task = Task { [weak self] in await self?.restore(started) }
    }

    private func restore(_ started: Int) async {
        do {
            renewLinkIfStuck()
            if !link.isOpen { try await reopen(started) }
            try await link.clear()
            guard started == generation else { return }
            markSimulated(false)
            write("real location restored")
            state = .idle
        } catch is CancellationError {
            return
        } catch {
            guard started == generation else { return }
            write("restore failed: \(error.localizedDescription)")
            staleSimulation = true
            state = .failed("Could not restore the real location. Join Wi-Fi and try again in Setup, or restart the iPhone.")
        }
        await link.close()
        await tunnel.stop()
    }

    private func markSimulated(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: SettingsKey.simulated)
        staleSimulation = value && !state.isOn
    }

    /// The routine changed: the next send uses it. A routine that is invalid for a moment
    /// while it is being edited changes nothing; the loop goes on with the last valid one.
    func update(_ guide: Guide?) {
        guard let guide else { return }
        self.guide = guide
        sleeper?.cancel()
    }

    /// The owner agreed to switch back from another VPN.
    func takeOver() {
        tunnel.allowTakeover = true
        tunnel.allowCreate = true
        needsTakeover = false
        failures = 0
        sleeper?.cancel()
    }

    /// The app came to the front: try now instead of waiting out a retry delay.
    func becameActive() {
        if case .reconnecting = state { sleeper?.cancel() }
    }

    // MARK: - Loop

    private func run(_ started: Int) async {
        while !Task.isCancelled, started == generation {
            guard let guide, let fix = guide.fix(at: Date()) else {
                return halt("The routine has no home.", started)
            }
            do {
                try await send(fix.coordinate, started)
                guard started == generation else { return }
                tunnel.beat()
                UserDefaults.standard.set(true, forKey: SettingsKey.simulated)
                if failures > 0 { write("reconnected") }
                failures = 0
                Notifier.clear()
                self.fix = fix
                lastSent = Date()
                state = .running
                EnergyLog.shared.sample("sent", moving: fix.isMoving)
                let stay = UserDefaults.standard.double(forKey: SettingsKey.stayInterval)
                let wait = Cadence.interval(for: fix, stay: stay)
                Notifier.armGone(coveringPause: wait.seconds + wait.tolerance)
                await pause(wait.seconds, tolerance: wait.tolerance)
            } catch is CancellationError {
                return
            } catch {
                guard started == generation else { return }
                failures += 1
                let failure = Failure(error)
                write("\(failure.log), attempt \(failures)")
                if failure.isFinal { return halt(failure.message, started) }
                needsTakeover = failure.needsTakeover
                state = .reconnecting(failure.message)
                EnergyLog.shared.sample("failed")
                // A single miss is often a network change; the owner is told once it lasts.
                if failures == 3 { Notifier.realLocationVisible(reason: failure.message) }
                let delay = failure.needsTakeover ? 60 : Cadence.retryDelay(failures: failures)
                // Still alive, only not connected: that has its own notification.
                Notifier.armGone(coveringPause: delay * 4 / 3)
                await pause(delay, tolerance: delay / 3)
            }
        }
    }

    /// Ends the loop because trying again cannot help.
    private func halt(_ message: String, _ started: Int) {
        guard started == generation else { return }
        generation += 1
        UserDefaults.standard.set(false, forKey: SettingsKey.wasRunning)
        keepAlive.stop()
        Notifier.disarmGone()
        fix = nil
        state = .failed(message)
        staleSimulation = UserDefaults.standard.bool(forKey: SettingsKey.simulated)
        write("stopped: \(message)")
        if UIApplication.shared.applicationState != .active { Notifier.realLocationVisible(reason: message) }
        let old = link
        link = DeviceLink()
        Task {
            await old.close()
            await tunnel.stop()
        }
    }

    /// Sleeps until the time is up, the routine changed, or iOS reset the location.
    private func pause(_ seconds: Double, tolerance: Double) async {
        let nap = Task {
            // A wide tolerance lets iOS bundle this wakeup with others.
            _ = try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(tolerance))
        }
        sleeper = nap
        await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
        if sleeper == nap { sleeper = nil }
    }

    // MARK: - Device

    private func send(_ coordinate: Coordinate, _ started: Int) async throws {
        renewLinkIfStuck()
        if !link.isOpen { try await reopen(started) }
        do {
            try await link.set(latitude: coordinate.latitude, longitude: coordinate.longitude)
        } catch let error where !(error is CancellationError) {
            try ensureCurrent(started)
            write("send failed: \(error.localizedDescription)")
            renewLinkIfStuck()
            try await reopen(started)
            try await link.set(latitude: coordinate.latitude, longitude: coordinate.longitude)
        }
    }

    private func ensureCurrent(_ started: Int) throws {
        guard started == generation else { throw CancellationError() }
    }

    private func renewLinkIfStuck() {
        guard link.isStuck else { return }
        write("device link stuck, replacing it")
        link.release()
        link = DeviceLink()
    }

    // A tunnel survives a switch to cellular but cannot be rebuilt without Wi-Fi.
    private func reopen(_ started: Int) async throws {
        try ensureCurrent(started)
        if link.hasTunnel {
            do {
                try await link.openLocation()
                try ensureCurrent(started)
                write("location channel reopened")
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                write("reopen failed: \(error.localizedDescription)")
                renewLinkIfStuck()
            }
        }
        if fix == nil { state = .connecting("Connecting") }
        try await openTunnel(started)
        try await ensureDDI(started)
        try await link.openLocation()
        try ensureCurrent(started)
        write("location service ready")
    }

    /// Last known or default port first, Bonjour only when that fails.
    private func openTunnel(_ started: Int) async throws {
        if PairingStore.adoptNow() {
            PairingStore.clearRejection()
            UserDefaults.standard.removeObject(forKey: SettingsKey.lastPort)
            write("pairing file taken from Documents")
        }
        let pairing = try PairingStore.load()
        try await tunnel.start()
        try ensureCurrent(started)

        let hostname = Defaults.hostnameValue
        let stored = UserDefaults.standard.integer(forKey: SettingsKey.lastPort)
        let first = (1...65535).contains(stored) ? UInt16(stored) : PortResolver.fallbackPort
        var lastError: Error = DeviceError(.tunnel, "No port to try")
        var rejected = false

        func attempt(_ port: UInt16) async throws -> Bool {
            try ensureCurrent(started)
            do {
                try await link.openTunnel(
                    LinkConfig(host: TunnelAddress.peer, port: port, hostname: hostname, pairing: pairing))
                try ensureCurrent(started)
                UserDefaults.standard.set(Int(port), forKey: SettingsKey.lastPort)
                write("tunnel up on port \(port)")
                return true
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try ensureCurrent(started)
                write(error.localizedDescription)
                if let device = error as? DeviceError,
                   TunnelFailure.classify(code: device.code, subCode: device.subCode, message: device.message) == .rejected {
                    rejected = true
                }
                renewLinkIfStuck()
                lastError = error
                return false
            }
        }

        if try await attempt(first) { return }
        let resolver = PortResolver()
        let services = await resolver.browse()
        try ensureCurrent(started)
        // Names and addresses of other devices on the network stay out of the log.
        for service in services { write("bonjour port \(service.port) \(service.isLocal ? "local" : "remote")") }
        if resolver.searchRefused {
            write("bonjour: search refused, Local Network access may be off")
        } else if !services.contains(where: \.isLocal) {
            write("no local pairing service: join any Wi-Fi to connect")
        }
        for port in PairingPorts.candidates(services) where port != first {
            if try await attempt(port) { return }
        }
        if rejected {
            throw DeviceError(.pairingRefused, "The device refused the pairing file")
        }
        if resolver.searchRefused {
            throw DeviceError(.localNetwork, "Local Network access is off")
        }
        throw lastError
    }

    private func ensureDDI(_ started: Int) async throws {
        let mounted = try await link.isDDIMounted()
        try ensureCurrent(started)
        if mounted { return }
        // iOS refuses the image while Developer Mode is off, with an error that does not say why.
        let developerMode = try? await link.developerMode()
        try ensureCurrent(started)
        if developerMode == .some(false) { throw DeviceError(.developerModeOff, "Developer Mode is off") }

        let method = DDIMethod.current
        write("Developer Disk Image not mounted, installing (\(method.rawValue))")
        if !DDIStore.isDownloaded(method) { state = .connecting("Downloading Developer Disk Image") }
        let folder = try await DDIStore.prepare(method) { [weak self] line in self?.write(line) }
        try ensureCurrent(started)
        state = .connecting("Installing Developer Disk Image")
        try await link.mountDDI(from: folder, method: method)
        try ensureCurrent(started)
        write("Developer Disk Image installed")
    }

    private func tunnelDropped(removed: Bool) {
        guard state.isOn else { return }
        write(removed ? "VPN configuration removed" : "local tunnel stopped")
        // Told at once; taken back if the next attempt connects again.
        if UIApplication.shared.applicationState != .active {
            Notifier.realLocationVisible(reason: removed
                ? "the VPN configuration was removed."
                : "the VPN was turned off or another VPN took over.")
        }
        // The connection inside the tunnel is gone with it.
        link.release()
        link = DeviceLink()
        sleeper?.cancel()
    }

    /// iOS can drop the simulation on its own, e.g. when another device of the same Apple Account
    /// shares its location. A system fix far from what was sent means that happened.
    private func check(systemFix: CLLocationCoordinate2D, accuracy: CLLocationAccuracy) {
        guard state == .running, let fix, let lastSent else { return }
        let distance = Coordinate(systemFix).distance(to: fix.coordinate)
        guard distance - max(0, accuracy) > Cadence.jumpThreshold(for: fix) else { return }
        // A reset that keeps coming back must not turn into a send loop.
        guard Date().timeIntervalSince(lastSent) >= Self.fallbackSendGap else { return }
        write("location reset by iOS, sending again")
        sleeper?.cancel()
    }

    // MARK: - Experiment

    /// Experiment (SPEC §8), started with the launch argument `-tunnelExperiment hold|check|release`:
    /// the tunnel extension holds the position, and the app does not run its loop or stay alive.
    /// What happened goes to the log and to experiment.txt in Documents, without coordinates.
    func experiment(_ mode: String, guide: Guide?) {
        generation += 1
        task?.cancel()
        task = Task { [weak self] in await self?.runExperiment(mode, guide) }
    }

    static let experimentFile = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("experiment.txt")

    private func runExperiment(_ mode: String, _ guide: Guide?) async {
        var text = ""
        func note(_ line: String) {
            write("experiment: \(line)")
            text += "\(ISO8601DateFormatter().string(from: Date())) \(line)\n"
        }
        func take(_ report: TunnelReport?, _ step: String) {
            guard let report else { return note("\(step): no answer from the extension") }
            note("\(step): extension \(report.holding ? "holds the position" : "holds nothing")")
            report.lines.forEach { text += "    \($0)\n" }
        }
        defer {
            let old = (try? String(contentsOf: Self.experimentFile, encoding: .utf8)) ?? ""
            try? (old + text).write(to: Self.experimentFile, atomically: true, encoding: .utf8)
        }
        note("\(mode) begins")
        do {
            let wasUp = await tunnel.isUp()
            note("tunnel was \(wasUp ? "up" : "down") when the app started")
            try await tunnel.start()
            switch mode {
            case "hold":
                guard let position = guide?.fix(at: Date())?.coordinate else { return note("no position to hold") }
                let stored = UserDefaults.standard.integer(forKey: SettingsKey.lastPort)
                let port = (1...65535).contains(stored) ? UInt16(stored) : PortResolver.fallbackPort
                take(await tunnel.ask(TunnelCommand(
                    .hold, port: port, hostname: Defaults.hostnameValue, pairing: try PairingStore.load(),
                    latitude: position.latitude, longitude: position.longitude)), "hold")
                UserDefaults.standard.set(true, forKey: SettingsKey.simulated)
            case "release":
                take(await tunnel.ask(TunnelCommand(.release)), "release")
                UserDefaults.standard.set(false, forKey: SettingsKey.simulated)
                await tunnel.stop()
            default:
                let report = await tunnel.ask(TunnelCommand(.status))
                take(report, "status")
                note(await systemLocationNote(heldAt: report))
            }
        } catch {
            note("failed: \(error.localizedDescription)")
        }
    }

    /// What iOS reports to the app now, compared with what the extension holds.
    private func systemLocationNote(heldAt report: TunnelReport?) async -> String {
        let watcher = SystemLocation()
        watcher.watch(true)
        defer { watcher.watch(false) }
        for _ in 0..<20 where watcher.coordinate == nil { try? await Task.sleep(for: .milliseconds(500)) }
        // A real fix would follow the first one within seconds.
        try? await Task.sleep(for: .seconds(5))
        guard let seen = watcher.coordinate else { return "system location: none within 15 s" }
        let real = watcher.lastReal == nil ? "no real fix seen" : "a REAL fix was seen"
        guard let latitude = report?.latitude, let longitude = report?.longitude else {
            return "system location: \(real); nothing held to compare with"
        }
        let far = Coordinate(seen).distance(to: Coordinate(latitude: latitude, longitude: longitude)) > 200
        return "system location: \(real), \(far ? "FARTHER than 200 m from" : "within 200 m of") the held position"
    }

    // The log never holds coordinates: neither the simulated nor the real ones.
    private func write(_ text: String) {
        logCount += 1
        log.append(LogLine(id: logCount, time: Date(), text: text))
        if log.count > 300 { log.removeFirst(log.count - 300) }
    }

    func clearLog() { log.removeAll() }
}

/// A device error in words for the owner, and whether trying again can help.
struct Failure {
    let message: String
    let log: String
    let isFinal: Bool
    let needsTakeover: Bool

    init(_ error: Error) {
        guard let device = error as? DeviceError else {
            message = error.localizedDescription
            log = error.localizedDescription
            isFinal = false
            needsTakeover = false
            return
        }
        log = device.message
        var final = false
        var takeover = false
        switch device.kind {
        case .pairingMissing:
            message = "No pairing file. Create one with tools/make-pairing.sh and import it in Setup."
            final = true
        case .pairingInvalid, .pairingLockdown:
            message = "The pairing file cannot be used. Create a new one with tools/make-pairing.sh."
            final = true
        case .pairingRefused:
            message = "This iPhone refused the pairing file, as it does after an iOS update. Create a new one."
            final = true
        case .developerModeOff:
            message = "Developer Mode is off. Turn it on in Settings ▸ Privacy & Security."
            final = true
        case .storage:
            message = "The iPhone is out of storage."
            final = true
        case .otherVPN, .vpnNotice:
            message = "Another VPN is selected. Tap Resume to switch back to LocationLoop."
            takeover = true
        case .localNetwork:
            message = "Local Network access is off. Allow it in Settings ▸ LocationLoop."
        case .localTunnel:
            message = "The local tunnel did not start."
        case .tunnel:
            message = "No connection to this iPhone's developer services. Wi-Fi must be joined to connect."
        case .ddiDownload, .ddiConsent:
            message = "The Developer Disk Image could not be downloaded."
        case .ddiInstall, .ddiQuery:
            message = "The Developer Disk Image could not be installed. A new iOS version may need a newer image."
        case .locationService, .setLocation, .clearLocation, .notConnected, .other:
            message = "The location service did not answer."
        }
        isFinal = final
        needsTakeover = takeover
    }
}
