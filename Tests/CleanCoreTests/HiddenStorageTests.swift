import XCTest
@testable import CleanCore

final class HiddenStorageTests: XCTestCase {
    func testAggregatesSmallFilesAndDrillsIntoHiddenChildrenWithoutFollowingLinks() throws {
        let home = URL(fileURLWithPath: "/private/tmp/hidden-storage-" + UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        for relative in [".tools/.nested/a", ".tools/.nested/b", "Visible/file", ".Trash/keep"] {
            let url = home.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: 8192).write(to: url)
        }
        try Data("secret".utf8).write(to: home.appendingPathComponent(".credential"))
        try fm.createSymbolicLink(at: home.appendingPathComponent(".escape"), withDestinationURL: home.appendingPathComponent("Visible"))
        let scanner = Scanner(home: home)
        let overview = scanner.hiddenStorage(in: home, cancellation: ScanCancellation())
        XCTAssertEqual(overview.items.map(\.name), [".tools"])
        XCTAssertTrue(overview.items.allSatisfy { !$0.canSelect })
        let measured = try FileInspection.measure(home.appendingPathComponent(".tools"), cancellation: ScanCancellation())
        XCTAssertEqual(overview.items.first?.measurement.bytes, measured.bytes)
        XCTAssertEqual(LargeFileResults.filter(overview.items, minimumBytes: 8192, query: "", type: .all, sort: .size).count, 1)
        let nested = scanner.hiddenStorage(in: home.appendingPathComponent(".tools"), cancellation: ScanCancellation())
        XCTAssertEqual(nested.items.map(\.name), [".nested"])
        let files = scanner.hiddenStorage(in: home.appendingPathComponent(".tools/.nested"), cancellation: ScanCancellation())
        XCTAssertEqual(files.items.count, 2)
        XCTAssertTrue(files.items.allSatisfy { !$0.canSelect })
        XCTAssertTrue(scanner.hiddenStorage(in: home.appendingPathComponent("Visible"), cancellation: ScanCancellation()).items.isEmpty)
        let token = ScanCancellation(); token.cancel()
        let cancelled = scanner.hiddenStorage(in: home, cancellation: token)
        XCTAssertTrue(cancelled.cancelled)
        XCTAssertTrue(cancelled.items.isEmpty)
    }
}
