import Darwin
import Foundation
import SystemConfiguration
import TemperatureBridge

public struct NetworkCounter: Sendable {
    public let id: String
    public let received: UInt64
    public let sent: UInt64
}
public struct NetworkRates: Sendable {
    public let download: Double
    public let upload: Double
}
public struct NetworkStatus: Sendable {
    public let interfaces: [String]
    public let rates: NetworkRates?
    public let countersAvailable: Bool
    public let tunnel: Bool
}

/// No first-sample zero, no carry-over across sleep, interface changes or counter resets.
struct NetworkRateSampler {
    private var previous: [NetworkCounter]?
    private var previousTime: TimeInterval?
    mutating func read(_ counters: [NetworkCounter]?, at time: TimeInterval) -> NetworkRates? {
        defer { previous = counters; previousTime = time }
        guard let counters, !counters.isEmpty, let previous, let previousTime,
              time > previousTime, time - previousTime <= 6,
              Set(counters.map(\.id)) == Set(previous.map(\.id)),
              counters.count == Set(counters.map(\.id)).count,
              previous.count == Set(previous.map(\.id)).count else { return nil }
        let old = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
        var download = 0.0, upload = 0.0
        for counter in counters {
            guard let prior = old[counter.id], counter.received >= prior.received, counter.sent >= prior.sent else { return nil }
            download += Double(counter.received - prior.received)
            upload += Double(counter.sent - prior.sent)
        }
        let elapsed = time - previousTime
        return NetworkRates(download: download / elapsed, upload: upload / elapsed)
    }
}

final class NetworkStatusReader {
    private var sampler = NetworkRateSampler()
    func read() -> NetworkStatus? {
        let now = ProcessInfo.processInfo.systemUptime
        guard let inventory = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else {
            _ = sampler.read(nil, at: now); return nil
        }
        // Require a live physical interface with an assigned IPv4/IPv6 address.
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0 else { _ = sampler.read(nil, at: now); return nil }
        defer { freeifaddrs(addresses) }
        var active = Set<String>()
        var current = addresses
        while let pointer = current {
            let entry = pointer.pointee
            if let address = entry.ifa_addr, [Int32(AF_INET), Int32(AF_INET6)].contains(Int32(address.pointee.sa_family)),
               entry.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING), entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0 {
                active.insert(String(cString: entry.ifa_name))
            }
            current = entry.ifa_next
        }
        var counters: [NetworkCounter] = [], labels: [String] = [], seen = Set<String>()
        var complete = true
        for interface in inventory {
            guard let name = SCNetworkInterfaceGetBSDName(interface) as String?, active.contains(name), name.hasPrefix("en"),
                  let type = SCNetworkInterfaceGetInterfaceType(interface) as String?,
                  (type == kSCNetworkInterfaceTypeIEEE80211 as String || type == kSCNetworkInterfaceTypeEthernet as String),
                  seen.insert(name).inserted else { continue }
            labels.append(type == kSCNetworkInterfaceTypeIEEE80211 as String ? "Wi-Fi" : "以太网")
            var index: UInt32 = 0, received: UInt64 = 0, sent: UInt64 = 0
            if name.withCString({ MoonNetworkRead($0, &index, &received, &sent) }) != 0 {
                counters.append(NetworkCounter(id: "\(name):\(index)", received: received, sent: sent))
            } else { complete = false }
        }
        // Tunnel presence is a system-interface observation, not a claim about a VPN provider or Internet reachability.
        let tunnel = active.contains { $0.hasPrefix("utun") || $0.hasPrefix("ppp") || $0.hasPrefix("ipsec") }
        return NetworkStatus(interfaces: Array(Set(labels)).sorted(), rates: sampler.read(complete ? counters : nil, at: now),
                             countersAvailable: complete, tunnel: tunnel)
    }
}
