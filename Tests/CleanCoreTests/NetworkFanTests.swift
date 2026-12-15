import XCTest
@testable import CleanCore

final class NetworkFanTests: XCTestCase {
    private func counter(_ name: String, _ received: UInt64, _ sent: UInt64) -> NetworkCounter {
        NetworkCounter(id: name, received: received, sent: sent)
    }
    private func counter(_ received: UInt64, _ sent: UInt64) -> NetworkCounter { counter("en0:1", received, sent) }
    func testActualElapsedRateAndIdleZeroAreDistinctFromFirstSample() {
        var sampler = NetworkRateSampler()
        XCTAssertNil(sampler.read([counter(100, 200)], at: 1))
        let reading = sampler.read([counter(300, 250)], at: 3)!
        XCTAssertEqual(reading.download, 100)
        XCTAssertEqual(reading.upload, 25)
        XCTAssertEqual(sampler.read([counter(300, 250)], at: 5)?.download, 0)
    }
    func testWakeSwitchResetFailureAndDuplicatesDoNotSpikeOrBecomeZero() {
        var sampler = NetworkRateSampler()
        _ = sampler.read([counter(100, 100)], at: 1)
        XCTAssertNil(sampler.read([counter(10_000_000, 20_000)], at: 20))
        XCTAssertNil(sampler.read([counter("en0:2", 10_000_000, 20_000)], at: 22))
        XCTAssertNil(sampler.read([counter("en0:2", 1, 1)], at: 24))
        XCTAssertNil(sampler.read(nil, at: 26))
        XCTAssertNil(sampler.read([counter("en0:2", 200, 200)], at: 28))
        XCTAssertNil(sampler.read([counter("en0:2", 300, 300)], at: 28))
        XCTAssertNil(sampler.read([], at: 30))
        XCTAssertNil(sampler.read([counter(100, 100), counter(200, 200)], at: 32))
        XCTAssertNil(sampler.read([counter(300, 300)], at: 34))
    }
    func testMultipleInterfacesAnd64BitCounters() {
        var sampler = NetworkRateSampler()
        let base = UInt64(UInt32.max) + 100
        _ = sampler.read([counter("en0:1", base, base), counter("en1:2", base, base)], at: 1)
        let value = sampler.read([counter("en1:2", base + 200, base + 50), counter("en0:1", base + 400, base + 150)], at: 3)!
        XCTAssertEqual(value.download, 300)
        XCTAssertEqual(value.upload, 100)
    }
    func testRealFanWireFormatsAndUnknownTypes() {
        XCTAssertEqual(FanStatus.decode(type: 0x75693820, bytes: [2]), 2)
        XCTAssertEqual(FanStatus.decode(type: 0x66706532, bytes: [0x24, 0x40]), 2320)
        XCTAssertEqual(FanStatus.decode(type: 0x666c7420, bytes: [0, 0, 0x11, 0x45]), 2320)
        XCTAssertNil(FanStatus.decode(type: 0x66706532, bytes: [0]))
        XCTAssertNil(FanStatus.decode(type: 0, bytes: [2]))
    }
    func testStoppedFanIsValidAndFailedSensorRemainsUnknown() {
        XCTAssertEqual(FanStatus.validRPM(0), 0)
        XCTAssertEqual(FanStatus.validRPM(2502.4), 2502.4)
        XCTAssertNil(FanStatus.validRPM(nil))
        XCTAssertNil(FanStatus.validRPM(.nan))
        XCTAssertNil(FanStatus.validRPM(-1))
        XCTAssertNil(FanStatus.validRPM(30_000))
    }
}
