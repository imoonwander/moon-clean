import XCTest
@testable import CleanCore

final class RunningApplicationGuardTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent("moon-running-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    private func item(owner: String = "Example", kind: ItemKind = .application, identified: Bool = true) throws -> ScanItem {
        let app = root.appendingPathComponent("Applications/Example.app")
        let url = kind == .application ? app : root.appendingPathComponent("cache")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: url.appendingPathComponent("data"))
        if kind == .application {
            try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.app", "CFBundleName": "Example"], format: .xml, options: 0)
                .write(to: url.appendingPathComponent("Contents/Info.plist"))
        }
        return try FileInspection.item(url: url, name: "fixture", owner: owner, kind: kind, explanation: "fixture",
            bundleID: identified ? "com.example.app" : nil, appURL: identified ? app : nil, cancellation: ScanCancellation())
    }
    func testUnusualProcessPathsAndAliasedBundle() throws {
        let candidate = try item()
        let link = root.appendingPathComponent("Alias.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: candidate.url)
        let paths = ["/", "//", "/../", "/usr/bin/../bin/example", "/..", "/./"]
        XCTAssertNil(RunningApplicationGuard.match(candidate, applications: [], processPaths: paths))
        XCTAssertNotNil(RunningApplicationGuard.match(candidate, applications: [],
            processPaths: paths + [link.path + "/Contents/MacOS/helper"]))
    }
    func testSimilarProductionNameAndIdentifierDoNotBlock() throws {
        let candidate = try item()
        let prod = root.appendingPathComponent("Applications/Example Production.app")
        XCTAssertNil(RunningApplicationGuard.match(candidate, applications: [
            .init(bundleID: "com.example.app.prod", url: prod, name: "Example Production")
        ], processPaths: [prod.path + "/Contents/MacOS/Example Production", prod.path + "/Contents/Frameworks/Example Helper.app/Contents/MacOS/Example Helper"]))
    }
    func testExactIdentityOrPathBlocksRegardlessOfDisplayName() throws {
        let candidate = try item()
        XCTAssertNotNil(RunningApplicationGuard.match(candidate, applications: [
            .init(bundleID: candidate.bundleID, url: root.appendingPathComponent("renamed.app"), name: "Renamed")
        ], processPaths: []))
        XCTAssertNotNil(RunningApplicationGuard.match(candidate, applications: [
            .init(bundleID: nil, url: candidate.appURL, name: "Renamed")
        ], processPaths: []))
    }
    func testBackgroundHelperInsideTargetBlocksAndSiblingDoesNot() throws {
        let candidate = try item()
        XCTAssertNotNil(RunningApplicationGuard.match(candidate, applications: [], processPaths: [candidate.url.path + "/Contents/Frameworks/Worker.app/Contents/MacOS/Worker"]))
        XCTAssertNil(RunningApplicationGuard.match(candidate, applications: [], processPaths: [candidate.url.path + " Other/Contents/MacOS/Example"]))
    }
    func testRelatedCacheUsesSameApplicationIdentity() throws {
        let candidate = try item(kind: .cache)
        XCTAssertNotNil(RunningApplicationGuard.match(candidate, applications: [], processPaths: [candidate.appURL!.path + "/Contents/MacOS/Example"]))
    }
    func testCommandRulesUseExactExecutableName() throws {
        let candidate = try item(owner: "Claude Code", kind: .log, identified: false)
        XCTAssertNotNil(RunningApplicationGuard.match(candidate, applications: [], processPaths: ["/usr/local/bin/claude"]))
        XCTAssertNil(RunningApplicationGuard.match(candidate, applications: [], processPaths: ["/usr/local/bin/claude-tools"]))
    }
    func testExecutionMovesFixtureWithSimilarProductionAppRunning() throws {
        let candidate = try item()
        let service = TrashService(home: root, appDirectories: [root.appendingPathComponent("Applications")],
            store: HistoryStore(directory: root.appendingPathComponent("history")),
            runningCheck: { item in
                RunningApplicationGuard.match(item, applications: [
                    .init(bundleID: "com.example.app.prod", url: nil, name: "Example Production")
                ], processPaths: ["/Applications/Example Production.app/Contents/MacOS/Example Production"]) != nil
            }, mover: { url in
                let destination = url.deletingLastPathComponent().appendingPathComponent("fixture-trash")
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            })
        let session = try service.execute(CleanupPlan(items: [candidate]))
        XCTAssertEqual(session.records.first?.status, "已移入废纸篓")
        XCTAssertFalse(FileManager.default.fileExists(atPath: candidate.url.path))
    }
}
