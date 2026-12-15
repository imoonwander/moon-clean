import XCTest
@testable import CleanCore

final class DropApplicationTests: XCTestCase {
    private var root: URL!
    private var scanner: CleanCore.Scanner!
    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/drop-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Applications"), withIntermediateDirectories: true)
        scanner = CleanCore.Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")])
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    private func app(_ name: String = "Example", id: String = "com.example.drop", directory: String = "Applications") throws -> URL {
        let url = root.appendingPathComponent(directory + "/" + name + ".app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleName": name], format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        return url
    }
    func testOneInstalledAppIsInspectedWithoutScanningOtherApps() throws {
        let first = try app(); _ = try app("Other", id: "com.example.other")
        XCTAssertEqual(try scanner.droppedApplication([first]).url, first)
        let report = scanner.application(at: first, cancellation: ScanCancellation())
        XCTAssertEqual(report.applications.map(\.url), [first]); XCTAssertFalse(report.cancelled)
        XCTAssertEqual(report.inspectedLocations, 1)
        let main = try XCTUnwrap(report.items.first { $0.kind == .application })
        try TrashService(home: root, appDirectories: [root.appendingPathComponent("Applications")],
                         store: HistoryStore(directory: root.appendingPathComponent("History"))).validate(main, folderScope: nil)
    }
    func testMultipleFilesEmptyRemoteAndFoldersAreRefused() throws {
        let url = try app()
        XCTAssertThrowsError(try scanner.droppedApplication([]))
        XCTAssertThrowsError(try scanner.droppedApplication([url, url]))
        XCTAssertThrowsError(try scanner.droppedApplication([URL(string: "https://example.com/Example.app")!]))
        XCTAssertThrowsError(try scanner.droppedApplication([root.appendingPathComponent("Applications")]))
    }
    func testOutsideInstalledDirectoryAndNestedAppsAreRefused() throws {
        XCTAssertThrowsError(try scanner.droppedApplication([app(directory: "Downloads")]))
        XCTAssertThrowsError(try scanner.droppedApplication([app(directory: "Applications/Nested")]))
    }
    func testSystemAndBothMoonCleanIdentitiesAreRefused() throws {
        for (index, id) in ["com.apple.Example", "net.moontool.MoonClean", "net.moontool.MoonClean.beta"].enumerated() {
            let url = try app("Protected\(index)", id: id)
            XCTAssertThrowsError(try scanner.droppedApplication([url]))
            XCTAssertTrue(scanner.application(at: url, cancellation: ScanCancellation()).applications.isEmpty)
        }
    }
    func testSymbolicLinkAppIsRefused() throws {
        let target = try app(directory: "Downloads")
        let link = root.appendingPathComponent("Applications/Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try scanner.droppedApplication([link]))
    }
    func testTargetedRelatedDataPreservesProtectedAndCancelledStates() throws {
        let url = try app()
        for path in ["Library/Caches/com.example.drop", "Library/Preferences/com.example.drop.plist"] {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("temporary fixture".utf8).write(to: file)
        }
        let report = scanner.application(at: url, cancellation: ScanCancellation())
        XCTAssertTrue(report.items.contains { $0.kind == .cache && $0.canSelect })
        XCTAssertTrue(report.items.contains { $0.kind == .personal && !$0.canSelect })
        let cancelled = ScanCancellation(); cancelled.cancel()
        let partial = scanner.application(at: url, cancellation: cancelled)
        XCTAssertTrue(partial.cancelled); XCTAssertTrue(partial.applications.isEmpty)
    }
}
