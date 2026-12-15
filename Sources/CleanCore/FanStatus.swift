import Foundation
import TemperatureBridge

public struct FanStatus: Sendable {
    public let speeds: [Double?]
    public var count: Int { speeds.count }
    static func decode(type: UInt32, bytes: [UInt8]) -> Double? {
        if type == 0x75693820, bytes.count == 1 { return Double(bytes[0]) }
        if type == 0x66706532, bytes.count == 2 { return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4 }
        return CPUTemperatureReader.decode(type: type, bytes: bytes)
    }
    static func validRPM(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0, value < 30_000 else { return nil }
        return value
    }
}
final class FanStatusReader {
    private var connection: UInt32 = 0
    private var lastAttempt: TimeInterval = -.infinity
    private var lastRead: TimeInterval?
    deinit { MoonSMCClose(connection) }
    func read() -> FanStatus? {
        let now = ProcessInfo.processInfo.systemUptime
        if let lastRead, now < lastRead || now - lastRead > 6 {
            MoonSMCClose(connection); connection = 0; lastAttempt = -.infinity
        }
        lastRead = now
        if connection == 0, now - lastAttempt >= 30 { lastAttempt = now; connection = MoonSMCOpen() }
        guard connection != 0 else { return nil }
        guard let count = number("FNum"), count >= 0, count <= 8, count.rounded() == count else {
            MoonSMCClose(connection); connection = 0; return nil
        }
        return FanStatus(speeds: (0..<Int(count)).map { FanStatus.validRPM(number("F\($0)Ac")) })
    }
    private func number(_ key: String) -> Double? {
        var type: UInt32 = 0, length: UInt32 = 0
        var bytes = [UInt8](repeating: 0, count: 32)
        guard key.withCString({ MoonSMCRead(connection, $0, &type, &bytes, &length) }) != 0 else { return nil }
        return FanStatus.decode(type: type, bytes: Array(bytes.prefix(Int(length))))
    }
}
