import XCTest
@testable import CleanCore

final class SystemMetricsTests: XCTestCase {
    func testCPUUsesSampleDeltaIncludingSystemAndNice() throws {
        let before = CPUTicks(user: 1000, system: 2000, idle: 8000, nice: 10)
        let after = CPUTicks(user: 1020, system: 2020, idle: 8050, nice: 20)
        XCTAssertEqual(try XCTUnwrap(after.usage(since: before)), 0.5, accuracy: 0.0001)
    }

    func testUnchangedTicksAreUnknownRatherThanIdle() {
        let ticks = CPUTicks(user: 1, system: 2, idle: 3, nice: 4)
        XCTAssertNil(ticks.usage(since: ticks))
    }

    func testCPUCounterRolloverKeepsCorrectDelta() throws {
        let before = CPUTicks(user: UInt32.max - 4, system: 10, idle: UInt32.max - 4, nice: 0)
        let after = CPUTicks(user: 5, system: 10, idle: 5, nice: 0)
        XCTAssertEqual(try XCTUnwrap(after.usage(since: before)), 0.5, accuracy: 0.0001)
    }
}
