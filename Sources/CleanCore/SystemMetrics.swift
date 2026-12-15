import Darwin
import Foundation
import IOKit.ps

/// Cumulative kernel ticks. Percentage is computed between samples, never from uptime totals.
public struct CPUTicks: Sendable {
    public let user: UInt32
    public let system: UInt32
    public let idle: UInt32
    public let nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user; self.system = system; self.idle = idle; self.nice = nice
    }

    public func usage(since previous: CPUTicks) -> Double? {
        let active = UInt64(user &- previous.user) + UInt64(system &- previous.system) + UInt64(nice &- previous.nice)
        let total = active + UInt64(idle &- previous.idle)
        guard total > 0 else { return nil }
        return Double(active) / Double(total)
    }
}

public struct BatteryStatus: Sendable {
    public let fraction: Double
    public let charging: Bool
    public let pluggedIn: Bool
}

public struct SystemSnapshot: Sendable {
    public let cpu: Double?
    public let cpuTemperature: CPUTemperature?
    public let network: NetworkStatus?
    public let fans: FanStatus?
    public let memoryPressure: MemoryPressure?
    public let activeMemory: UInt64?
    public let totalMemory: UInt64
    public let disk: DiskSpace?
    public let battery: BatteryStatus?
    public let uptime: TimeInterval
    public let sampledAt: Date
}

public final class SystemMetricsReader {
    private let temperatureReader = CPUTemperatureReader()
    private let networkReader = NetworkStatusReader()
    private let fanReader = FanStatusReader()
    private var previousTicks: CPUTicks?
    private var previousUptime: TimeInterval?
    public init() {}

    public func read() -> SystemSnapshot {
        let ticks = Self.cpuTicks()
        let uptime = ProcessInfo.processInfo.systemUptime
        let continuous = previousUptime.map { uptime >= $0 && uptime - $0 <= 6 } ?? false
        let cpu = continuous ? ticks.flatMap { current in previousTicks.flatMap { current.usage(since: $0) } } : nil
        previousTicks = ticks
        previousUptime = uptime
        return SystemSnapshot(cpu: cpu, cpuTemperature: temperatureReader.read(), network: networkReader.read(), fans: fanReader.read(), memoryPressure: Self.pressure(), activeMemory: Self.activeMemory(), totalMemory: ProcessInfo.processInfo.physicalMemory,
                              disk: DiskSpace.read(), battery: Self.battery(), uptime: ProcessInfo.processInfo.systemUptime, sampledAt: Date())
    }

    private static func pressure() -> MemoryPressure? {
        var level: UInt32 = 0
        var size = MemoryLayout<UInt32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0,
              size == MemoryLayout<UInt32>.size else { return nil }
        return MemoryPressure(systemValue: level)
    }

    private static func cpuTicks() -> CPUTicks? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPUTicks(user: info.cpu_ticks.0, system: info.cpu_ticks.1, idle: info.cpu_ticks.2, nice: info.cpu_ticks.3)
    }

    private static func activeMemory() -> UInt64? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        return (UInt64(info.active_count) + UInt64(info.wire_count) + UInt64(info.compressor_page_count)) * UInt64(pageSize)
    }

    private static func battery() -> BatteryStatus? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            return BatteryStatus(fraction: min(1, max(0, Double(current) / Double(maximum))),
                                 charging: description[kIOPSIsChargingKey] as? Bool ?? false,
                                 pluggedIn: description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }
}

/// Values returned by the read-only kernel sysctl are dispatch pressure flags (1/2/4).
public enum MemoryPressure: Sendable {
    case normal, warning, critical
    public init?(systemValue: UInt32) {
        switch systemValue {
        case 1: self = .normal
        case 2: self = .warning
        case 4: self = .critical
        default: return nil
        }
    }
}

public struct MetricSample: Sendable {
    public let time: Date
    public let cpu: Double?
    public let memory: Double?
    public init(time: Date, cpu: Double?, memory: Double?) {
        self.time = time; self.cpu = cpu; self.memory = memory
    }
}

public struct MetricHistory: Sendable {
    public private(set) var samples: [MetricSample] = []
    public init() {}
    public mutating func append(_ sample: MetricSample) {
        // A changed system clock starts a new history rather than drawing backwards.
        if let last = samples.last, sample.time <= last.time { samples.removeAll() }
        samples.append(sample)
        samples.removeAll { sample.time.timeIntervalSince($0.time) > 60 }
        if samples.count > 32 { samples.removeFirst(samples.count - 32) }
    }
}
