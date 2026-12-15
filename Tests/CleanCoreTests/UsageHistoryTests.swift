import XCTest
@testable import CleanCore

final class UsageHistoryTests: XCTestCase {
    private let a = UsageApp(bundleID: "example.a", url: URL(fileURLWithPath: "/Applications/A.app"))
    private let b = UsageApp(bundleID: "example.b", url: URL(fileURLWithPath: "/Applications/B.app"))
    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 100_000 + seconds) }

    func testInitialForegroundDoesNotInventAnActivationOrLaunch() throws {
        var ledger = UsageLedger(); ledger.start(at: date(0))
        ledger.activate(a, at: date(0), uptime: 0, eligible: true, count: false)
        ledger.tick(at: date(5), uptime: 5, eligible: true)
        let value = try XCTUnwrap(ledger.archive.summary(for: a, at: date(5)))
        XCTAssertEqual(value.activations, 0); XCTAssertEqual(value.launches, 0)
        XCTAssertEqual(value.seconds, 5, accuracy: 0.001)
    }
    func testForegroundSwitchAndLaunchHaveSeparateCounts() throws {
        var ledger = UsageLedger()
        ledger.activate(a, at: date(0), uptime: 0, eligible: true, count: true)
        ledger.activate(a, at: date(2), uptime: 2, eligible: true, count: true)
        ledger.launch(a, at: date(3))
        ledger.activate(b, at: date(5), uptime: 5, eligible: true, count: true)
        ledger.tick(at: date(10), uptime: 10, eligible: true)
        let first = try XCTUnwrap(ledger.archive.summary(for: a, at: date(10)))
        let second = try XCTUnwrap(ledger.archive.summary(for: b, at: date(10)))
        XCTAssertEqual(first.activations, 1); XCTAssertEqual(first.launches, 1)
        XCTAssertEqual(first.seconds, 5, accuracy: 0.001)
        XCTAssertEqual(second.activations, 1); XCTAssertEqual(second.launches, 0)
        XCTAssertEqual(second.seconds, 5, accuracy: 0.001)
    }
    func testIdleAndFirstUncertainResumeIntervalAreExcluded() throws {
        var ledger = UsageLedger()
        ledger.activate(a, at: date(0), uptime: 0, eligible: true, count: true)
        for (second, eligible) in [(5, true), (10, false), (15, false), (20, true), (25, true)] {
            ledger.tick(at: date(Double(second)), uptime: Double(second), eligible: eligible)
        }
        XCTAssertEqual(try XCTUnwrap(ledger.archive.summary(for: a, at: date(25))).seconds, 10, accuracy: 0.001)
    }
    func testPauseAndResumeDoNotCountSleepOrNewActivation() throws {
        var ledger = UsageLedger()
        ledger.activate(a, at: date(0), uptime: 0, eligible: true, count: true)
        ledger.tick(at: date(5), uptime: 5, eligible: true)
        ledger.pause(at: date(6), uptime: 6)
        ledger.activate(a, at: date(1000), uptime: 1000, eligible: true, count: false)
        ledger.tick(at: date(1005), uptime: 1005, eligible: true)
        let value = try XCTUnwrap(ledger.archive.summary(for: a, at: date(1005)))
        XCTAssertEqual(value.seconds, 10, accuracy: 0.001); XCTAssertEqual(value.activations, 1)
    }
    func testRestartDoesNotFillTheUnobservedGap() throws {
        var ledger = UsageLedger()
        ledger.activate(a, at: date(0), uptime: 0, eligible: true, count: false)
        ledger.tick(at: date(5), uptime: 5, eligible: true)
        var restarted = UsageLedger(archive: ledger.archive)
        restarted.activate(a, at: date(1000), uptime: 0, eligible: true, count: false)
        restarted.tick(at: date(1005), uptime: 5, eligible: true)
        XCTAssertEqual(try XCTUnwrap(restarted.archive.summary(for: a, at: date(1005))).seconds, 10, accuracy: 0.001)
    }
    func testLongGapAndClockJumpAreNotDuration() throws {
        var ledger = UsageLedger()
        ledger.activate(a, at: date(0), uptime: 0, eligible: true, count: false)
        ledger.tick(at: date(100), uptime: 100, eligible: true)
        ledger.tick(at: date(-100), uptime: 105, eligible: true)
        ledger.tick(at: date(-95), uptime: 110, eligible: true)
        XCTAssertEqual(try XCTUnwrap(ledger.archive.summary(for: a, at: date(0))).seconds, 5, accuracy: 0.001)
    }
    func testObservedIntervalSplitsAcrossMidnight() throws {
        var ledger = UsageLedger()
        let start = Date(timeIntervalSince1970: 86_398)
        ledger.activate(a, at: start, uptime: 0, eligible: true, count: false)
        ledger.tick(at: start.addingTimeInterval(5), uptime: 5, eligible: true)
        let record = try XCTUnwrap(ledger.archive.records[a.id])
        XCTAssertEqual(record.days["0"]?.seconds, 2)
        XCTAssertEqual(record.days["1"]?.seconds, 3)
    }
    func testUnobservedIsNotZeroAndSameBundleDifferentPathsStaySeparate() {
        var ledger = UsageLedger()
        let clone = UsageApp(bundleID: a.bundleID, url: URL(fileURLWithPath: "/Applications/A2.app"))
        ledger.activate(a, at: date(0), uptime: 0, eligible: true, count: true)
        XCTAssertNotNil(ledger.archive.summary(for: a, at: date(0)))
        XCTAssertNil(ledger.archive.summary(for: clone, at: date(0)))
    }
    func testOldDailyCountersArePrunedButLastObservationRemains() throws {
        var ledger = UsageLedger()
        ledger.activate(a, at: date(0), uptime: 0, eligible: true, count: true)
        let later = 40.0 * 86_400
        ledger.activate(b, at: date(later), uptime: later, eligible: true, count: true)
        ledger.tick(at: date(later + 5), uptime: later + 5, eligible: true)
        XCTAssertEqual(ledger.archive.records[a.id]?.lastObserved, date(0))
        XCTAssertTrue(try XCTUnwrap(ledger.archive.records[a.id]).days.isEmpty)
    }
    func testStoreRoundTripAndPrivatePermissions() throws {
        let root = URL(fileURLWithPath: "/private/tmp/usage-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = UsageStore(directory: root.appendingPathComponent("nested/Usage"))
        var ledger = UsageLedger(); ledger.start(at: date(0))
        ledger.activate(a, at: date(0), uptime: 0, eligible: true, count: true)
        try store.save(ledger.archive)
        XCTAssertEqual(try store.load().summary(for: a, at: date(0))?.activations, 1)
        let mode = try FileManager.default.attributesOfItem(atPath: store.directory.appendingPathComponent("usage-v1.json").path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
    }
    func testCorruptAndUnsupportedArchivesArePreserved() throws {
        let root = URL(fileURLWithPath: "/private/tmp/usage-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("usage-v1.json")
        let corrupt = Data("broken".utf8); try corrupt.write(to: file)
        XCTAssertThrowsError(try UsageStore(directory: root).load())
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
        var future = UsageArchive(); future.version = 2
        try JSONEncoder().encode(future).write(to: file)
        XCTAssertThrowsError(try UsageStore(directory: root).load())
    }
    func testStoreRefusesSymlinkEvenWhenTargetIsMissing() throws {
        let root = URL(fileURLWithPath: "/private/tmp/usage-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let link = root.appendingPathComponent("Usage")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("missing"))
        XCTAssertThrowsError(try UsageStore(directory: link).load())
        XCTAssertThrowsError(try UsageStore(directory: link).save(UsageArchive()))
    }
}
