import Darwin
import Foundation

public struct RunningAppIdentity: Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public let pids: [Int32]
    public init(id: String, name: String, url: URL, pids: [Int32]) {
        self.id = id; self.name = name; self.url = url; self.pids = pids
    }
}

public struct ProcessCPUCounter: Sendable {
    public let identity: UInt64
    public let nanoseconds: UInt64
    public let sampledAt: UInt64
    public init(identity: UInt64, nanoseconds: UInt64, sampledAt: UInt64) {
        self.identity = identity; self.nanoseconds = nanoseconds; self.sampledAt = sampledAt
    }
    /// One fully used CPU core is 100%. PID reuse and long sampling gaps are unknown.
    public func percent(since previous: Self) -> Double? {
        guard identity == previous.identity, nanoseconds >= previous.nanoseconds,
              sampledAt > previous.sampledAt else { return nil }
        let elapsed = sampledAt - previous.sampledAt
        guard elapsed <= 15_000_000_000 else { return nil }
        return Double(nanoseconds - previous.nanoseconds) / Double(elapsed) * 100
    }
}

public struct ApplicationUsage: Identifiable, Sendable {
    public let app: RunningAppIdentity
    public var id: String { app.id }
    public var memory: UInt64?
    public var cpu: Double?
    public var memoryIncomplete = false
    public var cpuIncomplete = false
}

public struct ApplicationUsageSnapshot: Sendable {
    public let apps: [ApplicationUsage]
    public let omissions: Int
    public let sampledAt: Date
}

public enum ApplicationUsageSort: Sendable {
    case memory, cpu
    public func sorted(_ apps: [ApplicationUsage]) -> [ApplicationUsage] {
        apps.sorted {
            let a = self == .memory ? $0.memory.map(Double.init) : $0.cpu
            let b = self == .memory ? $1.memory.map(Double.init) : $1.cpu
            if a == b { return $0.id < $1.id }
            guard let a else { return false }
            guard let b else { return true }
            return a > b
        }
    }
}

/// Serial sampling, never run on the UI actor. Does not inspect command lines or process contents.
public actor ApplicationUsageSampler {
    private var previous: [Int32: ProcessCPUCounter] = [:]
    public init() {}

    public func read(apps: [RunningAppIdentity]) -> ApplicationUsageSnapshot? {
        let capacity = Int(proc_listallpids(nil, 0)) + 128
        guard capacity > 128 else { previous.removeAll(); return nil }
        var pids = [Int32](repeating: 0, count: capacity)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { previous.removeAll(); return nil }
        let listed = Array(pids.prefix(min(Int(count), capacity))).filter { $0 > 0 }
        var parents: [Int32: Int32] = [:]
        var omissions = max(0, Int(count) - capacity)
        for pid in listed {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size {
                if info.pbi_uid == geteuid() { parents[pid] = Int32(info.pbi_ppid) }
            } else { omissions += 1 }
        }
        let roots = apps.reduce(into: [Int32: String]()) { result, app in
            for pid in app.pids { result[pid] = app.id }
        }
        var result = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, ApplicationUsage(app: $0)) })
        var current: [Int32: ProcessCPUCounter] = [:]
        for pid in listed {
            guard let owner = Self.owner(of: pid, parents: parents, roots: roots), var row = result[owner] else { continue }
            var info = rusage_info_v2()
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            guard status == 0 else {
                row.memoryIncomplete = true; row.cpuIncomplete = true
                result[owner] = row; omissions += 1; continue
            }
            let counter = ProcessCPUCounter(identity: info.ri_proc_start_abstime,
                                            nanoseconds: info.ri_user_time &+ info.ri_system_time,
                                            sampledAt: DispatchTime.now().uptimeNanoseconds)
            current[pid] = counter
            row.memory = (row.memory ?? 0) + info.ri_phys_footprint
            if let old = previous[pid], let cpu = counter.percent(since: old) {
                row.cpu = (row.cpu ?? 0) + cpu
            } else { row.cpuIncomplete = true }
            result[owner] = row
        }
        // A missing app root cannot silently produce a complete app total.
        for app in apps where app.pids.contains(where: { current[$0] == nil }) {
            result[app.id]?.memoryIncomplete = true
            result[app.id]?.cpuIncomplete = true
        }
        previous = current
        return ApplicationUsageSnapshot(apps: Array(result.values), omissions: omissions, sampledAt: Date())
    }

    // The nearest known application owns its descendants; never charge a nested app twice.
    static func owner(of pid: Int32, parents: [Int32: Int32], roots: [Int32: String]) -> String? {
        var cursor = pid
        var seen = Set<Int32>()
        while cursor > 1, seen.insert(cursor).inserted {
            if let root = roots[cursor] { return root }
            guard let parent = parents[cursor] else { return nil }
            cursor = parent
        }
        return nil
    }
}
