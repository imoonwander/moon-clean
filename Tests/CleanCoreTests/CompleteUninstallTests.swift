import XCTest
@testable import CleanCore

final class CompleteUninstallTests: XCTestCase {
    private var root: URL!
    private var scanner: CleanCore.Scanner!
    private var history: HistoryStore!
    private var systemCache: URL { root.appendingPathComponent("UserCaches") }
    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/full-uninstall-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Applications"), withIntermediateDirectories: true)
        scanner = CleanCore.Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")], userCacheDirectory: systemCache)
        history = HistoryStore(directory: root.appendingPathComponent("history"))
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    private func app(_ name: String = "Fixture", id: String = "net.fixture.media") throws -> URL {
        let url = root.appendingPathComponent("Applications/" + name + ".app")
        let helper = url.appendingPathComponent("Contents/Frameworks/Fixture Helper.app/Contents")
        try FileManager.default.createDirectory(at: helper, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework"), withIntermediateDirectories: true)
        for (file, bundleID, title) in [(url.appendingPathComponent("Contents/Info.plist"), id, name), (helper.appendingPathComponent("Info.plist"), id + ".helper", "Fixture Helper")] {
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundleID, "CFBundleName": title], format: .xml, options: 0).write(to: file)
        }
        return url
    }
    @discardableResult private func data(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096).write(to: url)
        return url
    }
    private func service(realTrash: Bool = false) -> TrashService {
        if realTrash { return TrashService(home: root, appDirectories: scanner.applicationsDirectories, store: history, runningCheck: { _ in false }, userCacheDirectory: systemCache) }
        let destination = root.appendingPathComponent("fixture-trash")
        return TrashService(home: root, appDirectories: scanner.applicationsDirectories, store: history, runningCheck: { _ in false }, mover: { source in
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let target = destination.appendingPathComponent(UUID().uuidString + (source.pathExtension == "app" ? ".app" : ""))
            try FileManager.default.moveItem(at: source, to: target); return target
        }, userCacheDirectory: systemCache)
    }
    private func uninstallBundleOnly(_ url: URL, service: TrashService? = nil) throws -> (CleanupSession, UninstalledApplicationContext) {
        let main = try XCTUnwrap(scanner.application(at: url, cancellation: ScanCancellation()).items.first { $0.kind == .application })
        let session = try (service ?? self.service()).execute(CleanupPlan(items: [main]))
        XCTAssertEqual(session.records.first?.status, "已移入废纸篓")
        return (session, UninstalledApplicationContext(sessionID: session.id, recordID: try XCTUnwrap(session.records.first?.id)))
    }
    func testExactSystemCachesAndVerifiedHelperDiscoveredWithoutProd() throws {
        let url = try app(); _ = try app("Fixture Production", id: "net.fixture.media.prod")
        let mainCache = try data("UserCaches/net.fixture.media/a")
        let helperCache = try data("UserCaches/net.fixture.media.helper/a")
        let prod = try data("UserCaches/net.fixture.media.prod.helper/important")
        try data("UserCaches/net.fixture.media.helper.evil/data")
        let report = scanner.application(at: url, cancellation: ScanCancellation())
        let eligible = report.items.filter(\.canSelect).map(\.url.path)
        XCTAssertTrue(eligible.contains(mainCache.deletingLastPathComponent().path))
        XCTAssertTrue(eligible.contains(helperCache.deletingLastPathComponent().path))
        XCTAssertFalse(report.items.contains { $0.url.path.contains(".prod") || $0.url.path.contains(".evil") })
        let session = try service().execute(CleanupPlan(items: report.items.filter(\.canSelect)))
        XCTAssertEqual(session.records.count, 3)
        XCTAssertTrue(session.records.allSatisfy { $0.status == "已移入废纸篓" })
        XCTAssertTrue(FileManager.default.fileExists(atPath: prod.path))
    }
    func testDawnCachesIncludedButLocalStorageProtected() throws {
        let url = try app()
        try data("Library/Application Support/Fixture/DawnGraphiteCache/a")
        try data("Library/Application Support/Fixture/DawnWebGPUCache/a")
        let db = try data("Library/Application Support/Fixture/Local Storage/user.db")
        let report = scanner.application(at: url, cancellation: ScanCancellation())
        XCTAssertEqual(report.items.filter { $0.canSelect && $0.url.lastPathComponent.hasPrefix("Dawn") }.count, 2)
        XCTAssertFalse(report.items.contains { $0.url.lastPathComponent == "Local Storage" && $0.canSelect })
        let session = try service().execute(CleanupPlan(items: report.items.filter(\.canSelect)))
        XCTAssertEqual(session.records.count, 3)
        XCTAssertTrue(session.records.allSatisfy { $0.status == "已移入废纸篓" })
        XCTAssertTrue(FileManager.default.fileExists(atPath: db.path))
    }
    func testPostUninstallReviewIsFreshThenExecutesAndVerifiesResidue() throws {
        let url = try app()
        let cache = try data("UserCaches/net.fixture.media.helper/a")
        let (original, context) = try uninstallBundleOnly(url)
        let review = try service().reviewLeftoverCleanup(context)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
        let plan = CleanupPlan(items: review.report.items.filter(\.canSelect), uninstalledApplication: context)
        XCTAssertEqual(plan.items.count, 1)
        let session = try service().execute(plan)
        XCTAssertEqual(session.parentUninstallID, original.id)
        XCTAssertEqual(session.records.first?.status, "已移入废纸篓")
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(session.records.first?.trashURL?.path)))
        XCTAssertFalse(session.leftovers?.first?.items.contains { $0.path.hasSuffix("net.fixture.media.helper") } ?? true)
    }
    func testCacheChangedAfterReviewDoesNotMove() throws {
        let url = try app(); let cache = try data("UserCaches/net.fixture.media/a")
        let (_, context) = try uninstallBundleOnly(url)
        let review = try service().reviewLeftoverCleanup(context)
        try Data("changed after review".utf8).write(to: cache)
        let session = try service().execute(CleanupPlan(items: review.report.items.filter(\.canSelect), uninstalledApplication: context))
        XCTAssertEqual(session.records.first?.status, "未处理")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
    }
    func testArchivedBundleChangedOrRemovedBlocksReview() throws {
        let url = try app(); let (session, context) = try uninstallBundleOnly(url)
        let proof = try XCTUnwrap(session.records.first?.trashURL)
        try Data("changed identity".utf8).write(to: proof.appendingPathComponent("Contents/Info.plist"))
        XCTAssertThrowsError(try service().reviewLeftoverCleanup(context))
        try FileManager.default.removeItem(at: proof)
        XCTAssertThrowsError(try service().reviewLeftoverCleanup(context))
    }
    func testReinstallOrSameIDCopyInvalidatesResidualActions() throws {
        let url = try app(); let cache = try data("UserCaches/net.fixture.media/a")
        let (_, context) = try uninstallBundleOnly(url)
        let review = try service().reviewLeftoverCleanup(context)
        _ = try app("Another Copy")
        let session = try service().execute(CleanupPlan(items: review.report.items.filter(\.canSelect), uninstalledApplication: context))
        XCTAssertEqual(session.records.first?.status, "未处理")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
        _ = try app()
        XCTAssertThrowsError(try service().reviewLeftoverCleanup(context))
    }
    func testMissingOrForgedReceiptIsRejected() throws {
        XCTAssertThrowsError(try service().reviewLeftoverCleanup(.init(sessionID: UUID(), recordID: UUID())))
        let url = try app(); let (_, context) = try uninstallBundleOnly(url)
        let protected = try data("Library/Application Support/Fixture/Local Storage/user.db")
        let item = try FileInspection.item(url: protected, name: "forged cache", owner: "Fixture", kind: .cache,
            explanation: "fixture", bundleID: "net.fixture.media", appURL: url, cancellation: ScanCancellation())
        XCTAssertThrowsError(try service().validate(item, folderScope: nil, uninstalledApplication: context))
    }
    func testHelperProcessAndArchivedBundleProcessAreBlocked() throws {
        let url = try app(); try data("UserCaches/net.fixture.media.helper/a")
        let (_, context) = try uninstallBundleOnly(url)
        let item = try XCTUnwrap(service().reviewLeftoverCleanup(context).report.items.first { $0.canSelect })
        XCTAssertNotNil(RunningApplicationGuard.match(item, applications: [.init(bundleID: "net.fixture.media.helper", url: nil, name: "Helper")], processPaths: []))
        XCTAssertNotNil(RunningApplicationGuard.match(item, applications: [], processPaths: [try XCTUnwrap(item.appReferenceURL?.path) + "/Contents/MacOS/Fixture"]))
        XCTAssertNil(RunningApplicationGuard.match(item, applications: [.init(bundleID: "net.fixture.media.prod.helper", url: nil, name: "Helper")], processPaths: []))
    }
    func testCancelledReviewCannotBeUsedAsImplicitExecution() throws {
        let url = try app(); let (_, context) = try uninstallBundleOnly(url)
        let token = ScanCancellation(); token.cancel()
        XCTAssertTrue(try service().reviewLeftoverCleanup(context, cancellation: token).report.cancelled)
    }
    func testProductionSupportCachesRemainLockedIncludingDawn() throws {
        let url = try app()
        _ = try app("Fixture Production", id: "net.fixture.media.prod")
        try data("Library/Application Support/Fixture Production/DawnGraphiteCache/important")
        let report = scanner.application(at: url, cancellation: ScanCancellation())
        XCTAssertFalse(report.items.contains { $0.url.path.contains("Fixture Production") && $0.canSelect })
    }
    func testRealTrashResidualBackendAfterMetadataDelay() throws {
        let cache = try data("UserCaches/net.fixture.media.helper/a")
        let url = try app("MoonClean Residual QA " + UUID().uuidString)
        let service = service(realTrash: true)
        var sessions = [CleanupSession]()
        defer {
            for original in sessions.reversed() {
                var session = original
                for record in session.records where record.status == "已移入废纸篓" {
                    if let updated = try? service.restore(session: session, recordID: record.id) { session = updated }
                    else if record.originalURL.path.hasPrefix(root.path + "/"), let source = record.trashURL,
                            let expected = record.trashStamp, let current = try? FileInspection.stamp(source),
                            current.inode == expected.inode && current.device == expected.device,
                            !FileManager.default.fileExists(atPath: record.originalURL.path) {
                        try? FileManager.default.moveItem(at: source, to: record.originalURL)
                    }
                }
            }
        }
        let (original, context) = try uninstallBundleOnly(url, service: service)
        sessions.append(original)
        Thread.sleep(forTimeInterval: 0.6)
        let review = try service.reviewLeftoverCleanup(context)
        let cleaned = try service.execute(CleanupPlan(items: review.report.items.filter(\.canSelect), uninstalledApplication: context))
        sessions.append(cleaned)
        XCTAssertEqual(cleaned.records.count, 1)
        XCTAssertEqual(cleaned.records.first?.status, "已移入废纸篓")
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(cleaned.records.first?.trashURL?.path)))
    }
    func testRealTrashBackendMovesOnlyFreshFixtureThenRestores() throws {
        // Production filesystem mutation is exercised only on this new fixture.
        let cache = try data("UserCaches/net.fixture.media/a")
        let url = try app("MoonClean QA " + UUID().uuidString)
        let report = scanner.application(at: url, cancellation: ScanCancellation())
        let service = service(realTrash: true)
        var session = try service.execute(CleanupPlan(items: report.items.filter(\.canSelect)))
        // Restore every moved fixture even if an assertion below fails.
        defer {
            for record in session.records where record.status == "已移入废纸篓" {
                if let restored = try? service.restore(session: session, recordID: record.id) { session = restored }
            }
        }
        XCTAssertEqual(session.records.count, 2)
        XCTAssertTrue(session.records.allSatisfy { $0.status == "已移入废纸篓" }, session.records.map(\.detail).joined(separator: "; "))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        for record in session.records {
            XCTAssertNotNil(record.trashURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: record.trashURL!.path))
        }
        for record in session.records { session = try service.restore(session: session, recordID: record.id) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }
}
