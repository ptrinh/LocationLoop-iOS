import CoreLocation
import Darwin
import Foundation
import LoopCore
import os

/// Experiment (SPEC §8): the extension, not the app, holds the location channel, so the app can be
/// suspended. Reached only through `TunnelCommand`; nothing here runs in normal use.
actor TunnelExperiment {
    /// Read by the heartbeat watchdog, which must not end a tunnel that holds the position.
    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set(_ new: Bool) { lock.withLock { value = new } }
    }

    nonisolated let holding = Flag()

    private var link = DeviceLink()
    private var held: Coordinate?
    private var lines: [String] = []
    private var resender: Task<Void, Never>?
    private var resends = 0
    private var failedResends = 0
    private var lastResend: Date?
    private let began = ProcessUsage.now()
    private let beganAt = ProcessInfo.processInfo.systemUptime

    private static let resendInterval = 120.0
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    func handle(_ command: TunnelCommand) async -> TunnelReport {
        switch command.operation {
        case .probe: probe(port: command.port ?? PairingPorts.fallback)
        case .hold: await hold(command)
        case .status: await status()
        case .release: await release()
        }
        return TunnelReport(
            holding: held != nil, lines: Array(lines.suffix(60)), latitude: held?.latitude, longitude: held?.longitude)
    }

    /// The tunnel is going away: the channel inside it is gone with it.
    func tunnelStopped() {
        resender?.cancel()
        resender = nil
        held = nil
        holding.set(false)
        link.release()
        link = DeviceLink()
    }

    // MARK: - Steps

    /// Which way, if any, a socket of this process reaches the pairing service.
    @discardableResult
    private func probe(port: UInt16) -> (plain: Bool, scoped: Bool) {
        let index = Self.tunnelInterface()
        note("tunnel interface \(index == 0 ? "not found" : "found")")
        TunnelScope.interface = 0
        let plain = Self.connectTest(port: port, interface: 0)
        note("connect, not bound: \(plain.text)")
        guard index != 0 else { return (plain.ok, false) }
        let scoped = Self.connectTest(port: port, interface: index)
        note("connect, bound to the tunnel interface: \(scoped.text)")
        return (plain.ok, scoped.ok)
    }

    private func hold(_ command: TunnelCommand) async {
        guard let latitude = command.latitude, let longitude = command.longitude else {
            return note("hold: no position given")
        }
        let position = Coordinate(latitude: latitude, longitude: longitude)
        do {
            if !link.isOpen {
                guard let pairing = command.pairing, let hostname = command.hostname, let port = command.port else {
                    return note("hold: pairing, hostname or port missing")
                }
                let reach = probe(port: port)
                guard reach.plain || reach.scoped else { return note("hold: the pairing service is out of reach") }
                // Not bound when that works: then nothing has to step into idevice's sockets.
                TunnelScope.interface = reach.plain ? 0 : Self.tunnelInterface()
                var clock = ProcessInfo.processInfo.systemUptime
                try await link.openTunnel(
                    LinkConfig(host: TunnelAddress.peer, port: port, hostname: hostname, pairing: pairing))
                note("tunnel up after \(Self.seconds(since: clock)) (\(reach.plain ? "not bound" : "bound"))")
                clock = ProcessInfo.processInfo.systemUptime
                note("Developer Disk Image \(try await link.isDDIMounted() ? "mounted" : "NOT mounted")")
                try await link.openLocation()
                note("location channel open after \(Self.seconds(since: clock))")
            }
            try await link.set(latitude: latitude, longitude: longitude)
            held = position
            holding.set(true)
            note("position set; \(Self.memory())")
            startResending()
        } catch {
            note("hold failed: \(error.localizedDescription)")
            if link.isStuck {
                link.release()
                link = DeviceLink()
            }
        }
    }

    private func status() async {
        let used = ProcessUsage.now().since(began)
        let time = ProcessInfo.processInfo.systemUptime - beganAt
        note(String(
            format: "status: %@, channel %@, up %.0f s, cpu %.2f s, %.2f wakeups/s, %@",
            held == nil ? "not holding" : "holding", link.isOpen ? "open" : "closed", time, used.cpu,
            time > 0 ? Double(used.wakeups) / time : 0, Self.memory()))
        if let lastResend {
            note("resent \(resends) times, \(failedResends) failed, last \(Int(Date().timeIntervalSince(lastResend))) s ago")
        }
        note(await systemLocation())
    }

    private func release() async {
        resender?.cancel()
        resender = nil
        held = nil
        holding.set(false)
        if link.isOpen {
            do {
                try await link.clear()
                note("position cleared, channel closed")
            } catch {
                note("clear failed: \(error.localizedDescription)")
            }
        } else {
            await link.close()
            note("nothing held")
        }
    }

    // What the app's loop does while its person stays: send again, which also shows a dead channel.
    private func startResending() {
        guard resender == nil else { return }
        resender = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(
                    for: .seconds(Self.resendInterval), tolerance: .seconds(Self.resendInterval / 3))
                guard !Task.isCancelled else { return }
                await self?.resend()
            }
        }
    }

    private func resend() async {
        guard let held else { return }
        do {
            try await link.set(latitude: held.latitude, longitude: held.longitude)
            resends += 1
            note("resent, \(resends) so far; \(Self.memory())")
            note(await systemLocation())
        } catch {
            failedResends += 1
            note("resend failed: \(error.localizedDescription)")
        }
        lastResend = Date()
    }

    /// What iOS reports to this extension, if it reports anything to an extension at all.
    private func systemLocation() async -> String {
        let held = held
        let fix = await LocationCheck.shared.fix(within: 10)
        return await MainActor.run {
            let permission = CLLocationManager().authorizationStatus.rawValue
            guard let fix else { return "system location here: none (permission \(permission))" }
            let simulated = fix.sourceInformation.map { $0.isSimulatedBySoftware ? "simulated" : "not simulated" }
                ?? "source unknown"
            let age = Int(Date().timeIntervalSince(fix.timestamp))
            var text = "system location here: \(simulated), \(age) s old"
            if let held {
                let far = Coordinate(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude)
                    .distance(to: held) > 200
                text += far ? ", farther than 200 m from the held position" : ", within 200 m of the held position"
            }
            return text
        }
    }

    // MARK: - Helpers

    /// Readable from a Mac while the phone is locked and the app asleep.
    private static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("experiment.txt")

    private func note(_ text: String) {
        let line = "\(Self.clock.string(from: Date())) \(text)"
        lines.append(line)
        if lines.count > 200 { lines.removeFirst(lines.count - 200) }
        let old = (try? String(contentsOf: Self.file, encoding: .utf8)) ?? ""
        try? (String(old.suffix(40_000)) + line + "\n").write(to: Self.file, atomically: true, encoding: .utf8)
    }

    private static func seconds(since start: TimeInterval) -> String {
        String(format: "%.1f s", ProcessInfo.processInfo.systemUptime - start)
    }

    /// Memory in use and what is left before iOS ends the extension.
    private static func memory() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let used = result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
        let left = Double(os_proc_available_memory()) / 1_048_576
        return String(format: "memory %.1f MB used, %.1f MB left", used, left)
    }

    /// Index of the interface that carries the tunnel's own address, 0 if there is none.
    private static func tunnelInterface() -> UInt32 {
        guard let name = RouteProbe.interfaceAddresses().first(where: { $0.address == TunnelAddress.device })?.name
        else { return 0 }
        return if_nametoindex(name)
    }

    /// A TCP connection to the pairing service, closed at once. Says how it went, never an address.
    private static func connectTest(port: UInt16, interface: UInt32) -> (ok: Bool, text: String) {
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return (false, "no socket (errno \(errno))") }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        if interface != 0 {
            var index = interface
            if setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size)) != 0 {
                return (false, "binding refused (errno \(errno))")
            }
        }
        var remote = sockaddr_in()
        remote.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        remote.sin_family = sa_family_t(AF_INET)
        remote.sin_port = port.bigEndian
        guard inet_pton(AF_INET, TunnelAddress.peer, &remote.sin_addr) == 1 else { return (false, "bad address") }
        let start = ProcessInfo.processInfo.systemUptime
        let begun = withUnsafePointer(to: &remote) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if begun != 0, errno != EINPROGRESS { return (false, "refused at once (errno \(errno))") }
        var waiting = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&waiting, 1, 3000) == 1 else { return (false, "no answer within 3 s") }
        var failure: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &failure, &length)
        guard failure == 0 else { return (false, "failed (errno \(failure))") }

        var local = sockaddr_in()
        var localLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &localLength) }
        }
        let from = LoopbackRoute.text(networkOrder: local.sin_addr.s_addr) == TunnelAddress.device
            ? "from the tunnel address" : "from another address"
        return (true, "connected after \(seconds(since: start)), \(from)")
    }
}

/// One coarse fix, if iOS gives an extension any.
@MainActor
private final class LocationCheck: NSObject, CLLocationManagerDelegate {
    static let shared = LocationCheck()
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation?, Never>?

    func fix(within seconds: Double) async -> CLLocation? {
        guard waiting == nil else { return nil }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        return await withCheckedContinuation { continuation in
            waiting = continuation
            manager.requestLocation()
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                self.finish(nil)
            }
        }
    }

    private func finish(_ fix: CLLocation?) {
        waiting?.resume(returning: fix)
        waiting = nil
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in self.finish(last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}

/// Sockets of a tunnel provider do not use its own tunnel unless they are bound to its interface.
/// idevice opens its sockets itself, so the binding happens where it connects: see `connect` below.
enum TunnelScope {
    /// Interface to bind connections to the peer to; 0 leaves them alone.
    static var interface: UInt32 = 0
    static let peer = inet_addr(TunnelAddress.peer)
}

private typealias ConnectCall = @convention(c) (Int32, UnsafePointer<sockaddr>?, socklen_t) -> Int32

// RTLD_NEXT: the system's connect, which the function below stands in front of.
private let systemConnect = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -1), "connect"), to: ConnectCall.self)

/// Takes the place of `connect` for everything linked into the extension, idevice included.
/// Only a connection to the tunnel's peer is touched, and only while the experiment asks for it.
@_cdecl("connect")
public func tunnelScopedConnect(_ fd: Int32, _ address: UnsafePointer<sockaddr>?, _ length: socklen_t) -> Int32 {
    let interface = TunnelScope.interface
    if interface != 0, let address, address.pointee.sa_family == sa_family_t(AF_INET) {
        let target = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
        if target == TunnelScope.peer {
            var index = interface
            setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size))
        }
    }
    return systemConnect(fd, address, length)
}
