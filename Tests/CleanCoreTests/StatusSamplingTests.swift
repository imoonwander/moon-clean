import XCTest
@testable import CleanCore

final class StatusSamplingTests: XCTestCase {
    func testKernelPressureFlagsAndUnknownValues() {
        XCTAssertEqual(MemoryPressure(systemValue: 1), .normal)
        XCTAssertEqual(MemoryPressure(systemValue: 2), .warning)
        XCTAssertEqual(MemoryPressure(systemValue: 4), .critical)
        XCTAssertNil(MemoryPressure(systemValue: 0))
        XCTAssertNil(MemoryPressure(systemValue: 3))
    }
    func testProcessCPUAllowsMultipleCores() throws {
        let before = ProcessCPUCounter(identity: 7, nanoseconds: 1_000_000_000, sampledAt: 1_000_000_000)
        let after = ProcessCPUCounter(identity: 7, nanoseconds: 5_000_000_000, sampledAt: 3_000_000_000)
        XCTAssertEqual(try XCTUnwrap(after.percent(since: before)), 200, accuracy: 0.001)
    }
    func testProcessReuseCounterResetAndLongGapAreUnknown() {
        let first = ProcessCPUCounter(identity: 1, nanoseconds: 100, sampledAt: 1)
        XCTAssertNil(ProcessCPUCounter(identity: 2, nanoseconds: 200, sampledAt: 2).percent(since: first))
        XCTAssertNil(ProcessCPUCounter(identity: 1, nanoseconds: 99, sampledAt: 2).percent(since: first))
        XCTAssertNil(ProcessCPUCounter(identity: 1, nanoseconds: 200, sampledAt: 20_000_000_000).percent(since: first))
    }
    func testZeroCPUIsMeasuredRatherThanMissing() {
        let first = ProcessCPUCounter(identity: 1, nanoseconds: 100, sampledAt: 1)
        XCTAssertEqual(ProcessCPUCounter(identity: 1, nanoseconds: 100, sampledAt: 10).percent(since: first), 0)
    }
    func testNearestApplicationOwnsNestedHelpers() {
        let parents: [Int32: Int32] = [9: 8, 8: 7, 7: 6, 6: 1]
        XCTAssertEqual(ApplicationUsageSampler.owner(of: 9, parents: parents, roots: [8: "nested", 6: "outer"]), "nested")
        XCTAssertEqual(ApplicationUsageSampler.owner(of: 7, parents: parents, roots: [6: "outer"]), "outer")
    }
    func testUnownedAndCyclicProcessParentsStayUnknown() {
        XCTAssertNil(ApplicationUsageSampler.owner(of: 9, parents: [9: 8, 8: 9], roots: [6: "app"]))
        XCTAssertNil(ApplicationUsageSampler.owner(of: 9, parents: [:], roots: [:]))
    }
    func testSortKeepsUnavailableBelowMeasuredZero() {
        func row(_ name: String, memory: UInt64?, cpu: Double?) -> ApplicationUsage {
            ApplicationUsage(app: RunningAppIdentity(id: name, name: name, url: URL(fileURLWithPath: "/" + name), pids: []), memory: memory, cpu: cpu)
        }
        let rows = [row("unknown", memory: nil, cpu: nil), row("idle", memory: 0, cpu: 0), row("active", memory: 10, cpu: 200)]
        XCTAssertEqual(ApplicationUsageSort.memory.sorted(rows).map(\.id), ["active", "idle", "unknown"])
        XCTAssertEqual(ApplicationUsageSort.cpu.sorted(rows).map(\.id), ["active", "idle", "unknown"])
    }
    func testHistoryPrunesOldSamplesAndPreservesMissingValues() {
        var history = MetricHistory()
        let start = Date(timeIntervalSince1970: 100)
        for second in stride(from: 0, through: 120, by: 2) {
            history.append(MetricSample(time: start.addingTimeInterval(Double(second)), cpu: nil, memory: 0.5))
        }
        XCTAssertEqual(history.samples.count, 31)
        XCTAssertEqual(history.samples.first?.time, start.addingTimeInterval(60))
        XCTAssertNil(history.samples.last?.cpu)
    }
    func testHistoryResetsWhenClockMovesBackwards() {
        var history = MetricHistory()
        history.append(MetricSample(time: Date(timeIntervalSince1970: 10), cpu: 0.5, memory: nil))
        history.append(MetricSample(time: Date(timeIntervalSince1970: 9), cpu: nil, memory: nil))
        XCTAssertEqual(history.samples.count, 1)
        XCTAssertNil(history.samples.first?.memory)
    }
}
