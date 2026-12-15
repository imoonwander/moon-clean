import Darwin
import Foundation
import TemperatureBridge

public struct CPUTemperature: Sendable {
    public let celsius: Double
    public let sensorCount: Int
    public let expectedSensorCount: Int
    public let sampledAt: Date
    public var partial: Bool { sensorCount < expectedSensorCount }

    static func aggregate(_ readings: [Double], expected: Int, at date: Date = Date()) -> Self? {
        // Some mapped probes on this hardware return near-zero values. Treat low
        // readings as unavailable rather than letting them depress the CPU mean.
        let valid = readings.filter { $0.isFinite && $0 >= 10 && $0 < 150 }
        guard !valid.isEmpty else { return nil }
        return Self(celsius: valid.reduce(0, +) / Double(valid.count), sensorCount: valid.count,
                    expectedSensorCount: expected, sampledAt: date)
    }
}

/// Serial, read-only SMC access. Only documented-by-observation CPU mappings are used;
/// unfamiliar chips and failed reads remain unavailable. No battery/proximity substitution.
final class CPUTemperatureReader {
    private var connection: UInt32 = 0
    private var lastAttempt: TimeInterval = -.infinity
    private var lastRead: TimeInterval?
    private let keys: [String]
    init() { keys = Self.sensorKeys(chip: Self.chipName()) }
    deinit { MoonSMCClose(connection) }

    func read() -> CPUTemperature? {
        guard !keys.isEmpty else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        // Reopen after sampling gaps/wake; never retain an earlier temperature as current.
        if let lastRead, now < lastRead || now - lastRead > 6 {
            MoonSMCClose(connection); connection = 0; lastAttempt = -.infinity
        }
        lastRead = now
        if connection == 0 {
            guard now - lastAttempt >= 30 else { return nil }
            lastAttempt = now
            connection = MoonSMCOpen()
        }
        guard connection != 0 else { return nil }
        let values = keys.compactMap { key -> Double? in
            var type: UInt32 = 0, length: UInt32 = 0
            var bytes = [UInt8](repeating: 0, count: 32)
            let success = key.withCString { MoonSMCRead(connection, $0, &type, &bytes, &length) }
            guard success != 0 else { return nil }
            return Self.decode(type: type, bytes: Array(bytes.prefix(Int(length))))
        }
        guard let temperature = CPUTemperature.aggregate(values, expected: keys.count) else {
            MoonSMCClose(connection); connection = 0
            return nil
        }
        return temperature
    }

    static func decode(type: UInt32, bytes: [UInt8]) -> Double? {
        switch (type, bytes.count) {
        case (0x666c7420, 4): // flt : little-endian IEEE 754 on supported Macs
            let bits = bytes.enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << ($1.offset * 8) }
            return Double(Float(bitPattern: bits))
        case (0x73703738, 2): // sp78: signed big-endian fixed point
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        default: return nil
        }
    }

    static func sensorKeys(chip: String) -> [String] {
        switch chip {
        case "Apple M1", "Apple M1 Pro", "Apple M1 Max", "Apple M1 Ultra":
            return ["Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b"]
        case "Apple M2", "Apple M2 Pro", "Apple M2 Max", "Apple M2 Ultra":
            return ["Tp1h", "Tp1t", "Tp1p", "Tp1l", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j"]
        case "Apple M3", "Apple M3 Pro", "Apple M3 Max", "Apple M3 Ultra":
            return ["Te05", "Te0L", "Te0P", "Te0S", "Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E", "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E"]
        case "Apple M4", "Apple M4 Pro", "Apple M4 Max":
            return ["Te05", "Te0S", "Te09", "Te0H", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"]
        default: return []
        }
    }
    private static func chipName() -> String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else { return "" }
        return String(cString: buffer)
    }
}
