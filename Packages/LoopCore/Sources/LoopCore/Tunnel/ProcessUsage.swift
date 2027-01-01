import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// What a process has used since it started, as the system counts it. Two readings give the use
/// in between. For measuring the battery cost in debug builds; nothing here is sent anywhere.
public struct ProcessUsage: Codable, Equatable, Sendable {
    /// Seconds of processor time, user and system.
    public var cpu: Double
    /// Times the process woke an idle processor.
    public var wakeups: UInt64
    /// Joules the system bills to the process; 0 where it does not say.
    public var energy: Double

    public init(cpu: Double, wakeups: UInt64, energy: Double) {
        self.cpu = cpu
        self.wakeups = wakeups
        self.energy = energy
    }

    /// The use between `earlier` and this reading. A process that started again counts from zero.
    public func since(_ earlier: ProcessUsage) -> ProcessUsage {
        guard cpu >= earlier.cpu, wakeups >= earlier.wakeups, energy >= earlier.energy else { return self }
        return ProcessUsage(cpu: cpu - earlier.cpu, wakeups: wakeups - earlier.wakeups, energy: energy - earlier.energy)
    }

    public var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public init?(data: Data) {
        guard let value = try? JSONDecoder().decode(ProcessUsage.self, from: data) else { return nil }
        self = value
    }

    #if canImport(Darwin)
    /// This process, now.
    public static func now() -> ProcessUsage {
        var times = rusage()
        getrusage(RUSAGE_SELF, &times)
        let cpu = Double(times.ru_utime.tv_sec) + Double(times.ru_utime.tv_usec) / 1e6
            + Double(times.ru_stime.tv_sec) + Double(times.ru_stime.tv_usec) / 1e6

        var power = task_power_info_v2()
        var count = mach_msg_type_number_t(MemoryLayout<task_power_info_v2>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &power) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO_V2), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return ProcessUsage(cpu: cpu, wakeups: 0, energy: 0) }
        return ProcessUsage(
            cpu: cpu,
            wakeups: power.cpu_energy.task_interrupt_wakeups + power.cpu_energy.task_platform_idle_wakeups,
            energy: Double(power.task_energy) / 1e9)
    }

    /// Seconds of processor time of this process's threads, summed by thread name. Threads that
    /// ended are gone from it, so it shows where the time goes, not all of it.
    public static func threads() -> [String: Double] {
        var list: thread_act_array_t?
        var count = mach_msg_type_number_t(0)
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return [:] }
        defer {
            for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[index]) }
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)),
                          vm_size_t(Int(count) * MemoryLayout<thread_act_t>.stride))
        }
        var result: [String: Double] = [:]
        for index in 0..<Int(count) {
            var info = thread_extended_info()
            var size = mach_msg_type_number_t(MemoryLayout<thread_extended_info>.size / MemoryLayout<natural_t>.size)
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                    thread_info(list[index], thread_flavor_t(THREAD_EXTENDED_INFO), $0, &size)
                }
            }
            guard status == KERN_SUCCESS else { continue }
            let name = withUnsafeBytes(of: &info.pth_name) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
            let key = name.isEmpty ? (index == 0 ? "main" : "unnamed") : name
            result[key, default: 0] += Double(info.pth_user_time + info.pth_system_time) / 1e9
        }
        return result
    }
    #endif
}
