import XCTest
@testable import CleanCore

final class ApplicationDataTests: XCTestCase {
    private var root: URL!
    private var scanner: CleanCore.Scanner!
    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/data-tests-" + UUID().uuidString)
        scanner = CleanCore.Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")])
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Applications"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    private func app(_ file: String = "Example", name: String = "Example Media", id: String = "net.example.media") throws -> URL {
        let url = root.appendingPathComponent("Applications/" + file + ".app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleName": name], format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        return url
    }
    @discardableResult private func data(_ path: String) throws -> URL {
        let url = root.appendingPathComponent("Library/" + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096).write(to: url)
        return url
    }
    private func report(_ app: URL) -> ScanReport { scanner.application(at: app, cancellation: ScanCancellation()) }
    func testExactMetadataRootRetainedAndElectronCacheBounded() throws {
        let url = try app()
        try data("Application Support/Example Media/Cache/a")
        try data("Application Support/Example Media/Local Storage/user.db")
        try data("Application Support/Example Media/blob_storage/user")
        let report = report(url)
        XCTAssertTrue(report.issues.isEmpty)
        let cache = try XCTUnwrap(report.items.first { $0.url.lastPathComponent == "Cache" })
        XCTAssertTrue(cache.canSelect); XCTAssertEqual(cache.disposition, .cache)
        var protected = cache
        protected.disposition = .otherVersion
        XCTAssertFalse(protected.canSelect)
        protected.disposition = .unverified
        XCTAssertFalse(protected.canSelect)
        let support = try XCTUnwrap(report.items.first { $0.url.lastPathComponent == "Example Media" })
        XCTAssertFalse(support.canSelect); XCTAssertEqual(support.disposition, .retained)
        XCTAssertFalse(report.items.contains { $0.url.lastPathComponent == "blob_storage" && $0.canSelect })
        try TrashService(home: root, appDirectories: scanner.applicationsDirectories).validate(cache, folderScope: nil)
        XCTAssertEqual(report.applications.first?.bytes, report.items.filter { $0.url.lastPathComponent != "Cache" }.reduce(0) { $0 + $1.measurement.bytes })
    }
    func testDerivedEnglishNameIsReviewOnly() throws {
        let url = try app(name: "示例工具")
        try data("Application Support/Example Media/Cache/a")
        let rows = report(url).items.filter { $0.url.path.contains("Application Support/Example Media") }
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { !$0.canSelect && $0.disposition == .unverified })
    }
    func testOtherVersionDataNeverSelectable() throws {
        let url = try app()
        _ = try app("Example Production", name: "Example Media Prod", id: "net.example.media.prod")
        let production = try data("Application Support/Example Media Prod/Cache/important")
        let rows = report(url).items.filter { $0.url.path.contains("Example Media Prod") }
        XCTAssertFalse(rows.isEmpty)
        XCTAssertTrue(rows.allSatisfy { !$0.canSelect && $0.disposition == .otherVersion })
        XCTAssertTrue(FileManager.default.fileExists(atPath: production.path))
    }
    func testSharedNameCacheLocksAndRevalidatesWhenPeerInstalledAfterScan() throws {
        let url = try app()
        try data("Application Support/Example Media/Cache/a")
        let candidate = try XCTUnwrap(report(url).items.first { $0.url.lastPathComponent == "Cache" })
        _ = try app("Example Beta", id: "net.example.media.beta")
        XCTAssertThrowsError(try TrashService(home: root, appDirectories: scanner.applicationsDirectories).validate(candidate, folderScope: nil))
        XCTAssertTrue(report(url).items.filter { $0.url.lastPathComponent == "Cache" }.allSatisfy { !$0.canSelect })
    }
    func testSameBundleIDCopiesProtectFixedCaches() throws {
        let url = try app()
        _ = try app("Example Copy")
        try data("Caches/net.example.media/data")
        let candidate = try XCTUnwrap(report(url).items.first { $0.kind == .cache })
        XCTAssertFalse(candidate.canSelect); XCTAssertEqual(candidate.disposition, .otherVersion)
    }
    func testSimilarUnrelatedNameIsNotDiscovered() throws {
        let url = try app()
        try data("Application Support/Example Mediaevil/Cache/a")
        XCTAssertFalse(report(url).items.contains { $0.url.path.contains("Mediaevil") })
    }
    func testSymlinkCacheCannotBeSelected() throws {
        let url = try app()
        let outside = try data("elsewhere/data")
        let parent = root.appendingPathComponent("Library/Application Support/Example Media")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: parent.appendingPathComponent("Cache"), withDestinationURL: outside.deletingLastPathComponent())
        XCTAssertFalse(report(url).items.contains { $0.url.lastPathComponent == "Cache" && $0.canSelect })
        XCTAssertFalse(report(url).issues.isEmpty)
    }
    func testUninstallExecutesCacheBeforeBundleAndPersistsReadOnlyRescan() throws {
        let url = try app()
        try data("Application Support/Example Media/Cache/a")
        let personal = try data("Application Support/Example Media/Local Storage/user.db")
        _ = try app("Example Production", name: "Example Media Prod", id: "net.other.media.prod")
        let production = try data("Application Support/Example Media Prod/Cache/production")
        let plan = CleanupPlan(items: report(url).items.filter(\.canSelect))
        let store = HistoryStore(directory: root.appendingPathComponent("history"))
        let destination = root.appendingPathComponent("fixture-trash")
        let service = TrashService(home: root, appDirectories: scanner.applicationsDirectories, store: store, runningCheck: { _ in false }, mover: { source in
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let target = destination.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: source, to: target); return target
        })
        let session = try service.execute(plan)
        XCTAssertEqual(session.records.count, 2)
        XCTAssertTrue(session.records.first?.originalURL.path.hasSuffix("/Cache") == true)
        XCTAssertTrue(session.records.allSatisfy { $0.status == "已移入废纸篓" })
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: personal.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: production.path))
        let review = try XCTUnwrap(session.leftovers?.first)
        XCTAssertTrue(review.items.contains { $0.disposition == .retained })
        XCTAssertTrue(review.items.contains { $0.disposition == .otherVersion })
        XCTAssertEqual(try store.load().first?.leftovers?.first?.id, review.id)
        let mainRecord = try XCTUnwrap(session.records.first { $0.originalURL == url })
        let rescanned = try service.rescanLeftovers(session: session, recordID: mainRecord.id)
        XCTAssertEqual(rescanned.leftovers?.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: personal.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: production.path))
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as? [String: Any])
        legacy.removeValue(forKey: "leftovers")
        XCTAssertNil(try JSONDecoder().decode(CleanupSession.self, from: JSONSerialization.data(withJSONObject: legacy)).leftovers)

    }
    func testIncompleteCatalogLocksNewCacheActions() throws {
        let url = try app()
        try data("Application Support/Example Media/Cache/a")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Applications/Unreadable.app"), withIntermediateDirectories: true)
        let report = report(url)
        XCTAssertFalse(report.issues.isEmpty)
        XCTAssertTrue(report.items.filter { $0.kind == .cache }.allSatisfy { !$0.canSelect })
    }
    func testBaseDirectoryWithSameFamilyEditionsRemainsLocked() throws {
        let url = try app()
        _ = try app("Example Production", name: "Example Media Prod", id: "net.example.media.prod")
        try data("Application Support/Example Media/Cache/a")
        let rows = report(url).items.filter { $0.url.path.contains("Application Support/Example Media/") }
        XCTAssertFalse(rows.isEmpty)
        XCTAssertTrue(rows.allSatisfy { !$0.canSelect && $0.disposition == .unverified })
    }
    func testCancelledLeftoverScanRemainsPartial() throws {
        let identity = try ApplicationIdentity.read(app())
        let token = ScanCancellation(); token.cancel()
        XCTAssertTrue(scanner.applicationLeftovers(for: identity, cancellation: token).cancelled)
    }
}
