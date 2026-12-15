import XCTest
import CleanCore

final class ReportSnapshotTests: XCTestCase {
    func testDisplayOnlySummary() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("report.json")
        let json = #"{"schema_version":1,"mode":"tools","redacted":true,"summary":{"metrics":[{"label":"AI","value":"4 KB"}]},"items":[{"action":"ignored"}]}"#
        try Data(json.utf8).write(to: file)
        let result = try XCTUnwrap(ReportSnapshot.read(file, mode: "tools"))
        XCTAssertNil(result.omission_count)
        XCTAssertTrue(result.redacted)
        XCTAssertEqual(result.summary.metrics.first?.value, "4 KB")
        XCTAssertNil(ReportSnapshot.read(file, mode: "app"))
        let link = directory.appendingPathComponent("linked.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertNil(ReportSnapshot.read(link, mode: "tools"))
        try Data("{}".utf8).write(to: file)
        XCTAssertNil(ReportSnapshot.read(file, mode: "tools"))
    }
}
