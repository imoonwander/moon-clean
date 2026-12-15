import XCTest
@testable import CleanCore

final class CleanCoreTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent("moon-clean-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    @discardableResult private func file(_ path: String, content: String = "test data") throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
        return url
    }
    private func candidate(_ url: URL, kind: ItemKind = .cache) throws -> ScanItem {
        try FileInspection.item(url: url, name: url.lastPathComponent, owner: "fixture", kind: kind,
            explanation: "test fixture", cancellation: ScanCancellation())
    }
    private func service(running: Bool = false) -> TrashService {
        let destination = root.appendingPathComponent("fake-trash")
        return TrashService(home: root, appDirectories: [root.appendingPathComponent("Applications")],
            store: HistoryStore(directory: root.appendingPathComponent("history")), runningCheck: { _ in running },
            mover: { source in
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                let target = destination.appendingPathComponent(UUID().uuidString)
                try FileManager.default.moveItem(at: source, to: target)
                return target
            })
    }

    func testSymlinkRootAndAncestorRejected() throws {
        let target = try file("outside/value")
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target.deletingLastPathComponent())
        XCTAssertThrowsError(try FileInspection.measure(link, cancellation: ScanCancellation()))
        XCTAssertThrowsError(try FileInspection.measure(link.appendingPathComponent("value"), cancellation: ScanCancellation()))
    }

    func testDoesNotFollowNestedSymlink() throws {
        let target = try file("outside/value", content: String(repeating: "a", count: 100_000))
        let inner = try file("cache/one").deletingLastPathComponent()
        let before = try FileInspection.measure(inner, cancellation: ScanCancellation())
        try FileManager.default.createSymbolicLink(at: inner.appendingPathComponent("escape"), withDestinationURL: target)
        let after = try FileInspection.measure(inner, cancellation: ScanCancellation())
        XCTAssertEqual(before.bytes, after.bytes)
        XCTAssertEqual(after.count, before.count)
    }

    func testFrameworkAliasesDoNotSkipRealSiblingPayloads() throws {
        let framework = root.appendingPathComponent("Applications/Sample.app/Contents/Frameworks/Runtime.framework")
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        // Versioned frameworks put aliases beside the real Versions directory.
        try FileManager.default.createSymbolicLink(at: framework.appendingPathComponent("Resources"),
            withDestinationURL: framework.appendingPathComponent("Versions/Current/Resources"))
        try FileManager.default.createDirectory(at: framework.appendingPathComponent("Versions"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: framework.appendingPathComponent("Versions/Current"),
            withDestinationURL: framework.appendingPathComponent("Versions/A"))
        let payload = try file("Applications/Sample.app/Contents/Frameworks/Runtime.framework/Versions/A/Resources/runtime", content: String(repeating: "p", count: 65_536))
        let outside = try file("outside/large", content: String(repeating: "x", count: 1_048_576))
        try FileManager.default.createSymbolicLink(at: framework.appendingPathComponent("External"), withDestinationURL: outside.deletingLastPathComponent())
        let app = root.appendingPathComponent("Applications/Sample.app")
        let measured = try FileInspection.measure(app, cancellation: ScanCancellation())
        XCTAssertTrue(measured.complete)
        XCTAssertEqual(measured.count, 8, "Count real directories/payload, never aliases or their targets twice")
        XCTAssertGreaterThanOrEqual(measured.bytes, 65_536)
        XCTAssertLessThan(measured.bytes, 1_048_576, "External directory alias must not be followed")
        try Data(repeating: 0x42, count: 131_072).write(to: payload)
        let changed = try FileInspection.measure(app, cancellation: ScanCancellation())
        XCTAssertNotEqual(measured.fingerprint, changed.fingerprint)
        XCTAssertGreaterThan(changed.bytes, measured.bytes)
    }

    func testCancelledMeasurementCannotBeSelected() throws {
        let url = try file("cache/one").deletingLastPathComponent()
        let token = ScanCancellation(); token.cancel()
        let value = try FileInspection.item(url: url, name: "cache", owner: "fixture", kind: .cache,
            explanation: "", cancellation: token)
        XCTAssertFalse(value.measurement.complete)
        XCTAssertFalse(value.canSelect)
    }

    func testProtectedContentIsNotActionable() throws {
        let url = try file(".codex/sessions/one")
        let value = try candidate(url.deletingLastPathComponent(), kind: .personal)
        XCTAssertFalse(value.canSelect)
        XCTAssertThrowsError(try service().validate(value, folderScope: nil))
    }

    func testExactRulesRejectSimilarNameAndTraversal() throws {
        let url = try file("Library/Caches/notion.id-other/value").deletingLastPathComponent()
        XCTAssertThrowsError(try service().validate(candidate(url), folderScope: nil))
        XCTAssertFalse(CleanCore.Scanner.validBundleID("../../Documents"))
        XCTAssertFalse(CleanCore.Scanner.validBundleID("com.example/escape"))
        XCTAssertTrue(CleanCore.Scanner.relatedPaths(bundleID: "../escape").isEmpty)
    }

    func testFileChangesInvalidateCandidateEvenWhenSizeUnchanged() throws {
        let url = try file("Library/Caches/notion.id/value", content: "AAAA")
        let value = try candidate(url.deletingLastPathComponent())
        try Data("BBBB".utf8).write(to: url)
        XCTAssertThrowsError(try service().validate(value, folderScope: nil))
    }

    func testReplacedRootRejected() throws {
        let url = try file("Library/Caches/notion.id/value").deletingLastPathComponent()
        let value = try candidate(url)
        try FileManager.default.moveItem(at: url, to: root.appendingPathComponent("old-cache"))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        XCTAssertThrowsError(try service().validate(value, folderScope: nil))
    }

    func testRunningApplicationIsSkipped() throws {
        let url = try file("Library/Caches/notion.id/value").deletingLastPathComponent()
        let session = try service(running: true).execute(CleanupPlan(items: [candidate(url)]))
        XCTAssertEqual(session.records.first?.status, "未处理")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testMoveJournalAndRestoreWithoutOverwrite() throws {
        let url = try file("Library/Caches/notion.id/value").deletingLastPathComponent()
        let service = service()
        let session = try service.execute(CleanupPlan(items: [candidate(url)]))
        let record = try XCTUnwrap(session.records.first)
        XCTAssertEqual(record.status, "已移入废纸篓")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNotNil(record.trashURL)
        let stored = try HistoryStore(directory: root.appendingPathComponent("history")).load()
        XCTAssertEqual(stored.first?.id, session.id)
        let updated = try service.restore(session: session, recordID: record.id)
        XCTAssertEqual(updated.records.first?.status, "已恢复")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testRestoreDoesNotOverwriteNewData() throws {
        let url = try file("Library/Caches/notion.id/value").deletingLastPathComponent()
        let service = service()
        let session = try service.execute(CleanupPlan(items: [candidate(url)]))
        try file("Library/Caches/notion.id/new-data")
        XCTAssertThrowsError(try service.restore(session: session, recordID: session.records[0].id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathComponent("new-data").path))
    }

    func testDuplicateAndExpiredPlansRejected() throws {
        let url = try file("Library/Caches/notion.id/value").deletingLastPathComponent()
        let item = try candidate(url)
        XCTAssertThrowsError(try service().execute(CleanupPlan(items: [item, item])))
        XCTAssertThrowsError(try service().execute(CleanupPlan(items: [item], createdAt: Date(timeIntervalSinceNow: -901))))
    }

    func testJournalFailurePreventsMutation() throws {
        let url = try file("Library/Caches/notion.id/value").deletingLastPathComponent()
        let notDirectory = try file("not-directory")
        let service = TrashService(home: root, store: HistoryStore(directory: notDirectory), runningCheck: { _ in false },
            mover: { _ in XCTFail("must not mutate without a journal"); return url })
        XCTAssertThrowsError(try service.execute(CleanupPlan(items: [candidate(url)])))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testAppIdentityAndProtectedRelatedFiles() throws {
        let info: [String: Any] = ["CFBundleIdentifier": "com.example.fixture", "CFBundleName": "Fixture", "CFBundleShortVersionString": "1.0"]
        let app = root.appendingPathComponent("Applications/Fixture.app/Contents")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        try file("Library/Preferences/com.example.fixture.plist")
        try file("Library/Caches/com.example.fixture/value")
        try file("Library/Caches/com.example.fixture-other/value")
        let report = CleanCore.Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")]).applications(cancellation: ScanCancellation())
        XCTAssertEqual(report.applications.count, 1, report.issues.joined(separator: " | "))
        let first = try XCTUnwrap(report.applications.first)
        XCTAssertEqual(first.items.count, 3)
        XCTAssertEqual(first.items.filter { $0.kind == .personal }.count, 1)
        XCTAssertFalse(report.items.contains { $0.url.path.contains("fixture-other") })
    }

    func testAIDoesNotTreatSessionOrConfigurationAsCache() throws {
        try file(".codex/tmp/cache")
        try file(".codex/sessions/conversation")
        try file(".codex/auth.json", content: "sensitive content must not become a candidate")
        try file(".claude/settings.json")
        let report = CleanCore.Scanner(home: root).cleanup(cancellation: ScanCancellation())
        XCTAssertEqual(report.items.filter { $0.canSelect }.count, 1, report.issues.joined(separator: " | "))
        XCTAssertEqual(report.items.filter { $0.kind == .personal }.count, 2)
        XCTAssertFalse(report.items.contains { $0.url.lastPathComponent == "auth.json" })
    }

    func testLargeFileThresholdAndHiddenExclusion() throws {
        let directory = root.appendingPathComponent("Downloads")
        try file("Downloads/one", content: String(repeating: "x", count: 1000))
        try file("Downloads/.hidden", content: String(repeating: "x", count: 1000))
        try file("Downloads/small", content: "tiny")
        let report = CleanCore.Scanner(home: root).largeFiles(in: directory, cancellation: ScanCancellation(), minimumBytes: 100)
        XCTAssertEqual(report.items.map(\.name), ["one"])
    }

    func testNativeTrashAndRestoreOnlyGeneratedFixture() throws {
        let url = try file("Library/Caches/notion.id/value").deletingLastPathComponent()
        let service = TrashService(home: root, store: HistoryStore(directory: root.appendingPathComponent("history")), runningCheck: { _ in false })
        let session = try service.execute(CleanupPlan(items: [candidate(url)]))
        let record = try XCTUnwrap(session.records.first)
        defer {
            // Only our newly generated test fixture, never an existing user file.
            if let trash = record.trashURL, FileManager.default.fileExists(atPath: trash.path),
               !FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.moveItem(at: trash, to: url) }
        }
        XCTAssertEqual(record.status, "已移入废纸篓", record.detail)
        guard record.status == "已移入废纸篓" else { return }
        let restored = try service.restore(session: session, recordID: record.id)
        XCTAssertEqual(restored.records.first?.status, "已恢复")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathComponent("value").path))
    }

    private func fixtureApp(id: String = "com.example.fixture") throws -> URL {
        let app = root.appendingPathComponent("Applications/Fixture.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundleName": "Fixture", "CFBundleShortVersionString": "1.0"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    func testCleanupDiscoversOnlyExactInstalledAppCachesAndLogs() throws {
        _ = try fixtureApp()
        try file("Library/Caches/com.example.fixture/value")
        try file("Library/Logs/com.example.fixture/value")
        try file("Library/Caches/com.example.fixture-other/value")
        try file("Library/Caches/com.unknown.app/value")
        try file("Library/Application Support/com.example.fixture/personal")
        let scanner = CleanCore.Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")])
        let report = scanner.cleanup(cancellation: ScanCancellation())
        XCTAssertEqual(report.items.count, 2)
        XCTAssertTrue(report.items.allSatisfy { $0.bundleID == "com.example.fixture" && $0.canSelect })
        XCTAssertTrue(report.items.contains { $0.kind == .log })
        for item in report.items { try service().validate(item, folderScope: nil) }
    }

    func testDynamicCacheRevalidatesAssociatedAppIdentity() throws {
        _ = try fixtureApp()
        try file("Library/Caches/com.example.fixture/value")
        let scanner = CleanCore.Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")])
        let item = try XCTUnwrap(scanner.cleanup(cancellation: ScanCancellation()).items.first)
        _ = try fixtureApp(id: "com.example.changed")
        XCTAssertThrowsError(try service().validate(item, folderScope: nil))
    }

    func testStaticAndDiscoveredCandidatesAreDeduplicated() throws {
        _ = try fixtureApp(id: "notion.id")
        try file("Library/Caches/notion.id/value")
        let report = CleanCore.Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")]).cleanup(cancellation: ScanCancellation())
        XCTAssertEqual(report.items.count, 1)
        XCTAssertNotNil(report.items[0].appURL)
    }

    func testBetaBuildCannotBeSelectedOrDiscoveredForCleanup() throws {
        _ = try fixtureApp(id: "net.moontool.MoonClean.beta")
        try file("Library/Caches/net.moontool.MoonClean.beta/value")
        let scanner = CleanCore.Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")])
        let app = try XCTUnwrap(scanner.applications(cancellation: ScanCancellation()).applications.first)
        let main = try XCTUnwrap(app.items.first(where: { $0.kind == .application }))
        XCTAssertFalse(main.canSelect)
        XCTAssertThrowsError(try service().validate(main, folderScope: nil))
        XCTAssertTrue(scanner.cleanup(cancellation: ScanCancellation()).items.isEmpty)
    }

    func testSystemAppCachesAreNotDiscoveredForCleanup() throws {
        _ = try fixtureApp(id: "com.apple.example")
        try file("Library/Caches/com.apple.example/value")
        XCTAssertTrue(CleanCore.Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")]).cleanup(cancellation: ScanCancellation()).items.isEmpty)
    }

    func testMissingRelatedMeasurementMarksApplicationIncomplete() throws {
        _ = try fixtureApp()
        let outside = try file("outside/value").deletingLastPathComponent()
        let related = root.appendingPathComponent("Library/Caches/com.example.fixture")
        try FileManager.default.createDirectory(at: related.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: related, withDestinationURL: outside)
        let report = CleanCore.Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")]).applications(cancellation: ScanCancellation())
        let app = try XCTUnwrap(report.applications.first)
        XCTAssertTrue(app.hasOmissions)
        XCTAssertFalse(app.complete)
        XCTAssertFalse(report.issues.isEmpty)
    }

    func testProgressPublishesPartialResultsAndCanCancel() throws {
        try file(".codex/tmp/one")
        try file(".codex/log/two")
        let token = ScanCancellation()
        let events = EventRecorder()
        let report = CleanCore.Scanner(home: root, applicationsDirectories: []).ai(cancellation: token, progress: { update in
            events.append(update)
            if !update.partialReport.items.isEmpty { token.cancel() }
        })
        XCTAssertTrue(report.cancelled)
        XCTAssertEqual(report.items.count, 1)
        XCTAssertTrue(events.values.contains { !$0.partialReport.items.isEmpty })
        XCTAssertLessThan(report.inspectedLocations, CleanCore.Scanner.aiRules.count)
    }

    func testLongMeasurementReportsDirectoryEntryProgress() throws {
        for number in 0..<520 { try file("cache/\(number)") }
        let counts = CountRecorder()
        _ = try FileInspection.measure(root.appendingPathComponent("cache"), cancellation: ScanCancellation(), entryProgress: { counts.append($0) })
        XCTAssertTrue(counts.values.contains(512))
        XCTAssertEqual(counts.values.last, 521)
    }

    func testSourceAndGitFilesAreProtectedInScanRows() throws {
        try file("Downloads/source.swift", content: String(repeating: "x", count: 500))
        try file("Downloads/project/.git/HEAD")
        try file("Downloads/project/asset.bin", content: String(repeating: "x", count: 500))
        let report = CleanCore.Scanner(home: root).largeFiles(in: root.appendingPathComponent("Downloads"), cancellation: ScanCancellation(), minimumBytes: 100)
        XCTAssertEqual(report.items.count, 2)
        XCTAssertTrue(report.items.allSatisfy { !$0.canSelect && $0.restriction != nil })
        XCTAssertTrue(report.items.contains { $0.restriction?.contains("源码") == true })
        XCTAssertTrue(report.items.contains { $0.restriction?.contains("Git") == true })
    }

    func testPlainUserFilePolicyAllowsOnlyWithinChosenFolder() {
        let home = URL(fileURLWithPath: "/Users/fixture")
        let scope = home.appendingPathComponent("Downloads")
        XCTAssertNil(CleanupPolicy.largeFileRestriction(scope.appendingPathComponent("movie.mov"), scope: scope, home: home))
        XCTAssertNotNil(CleanupPolicy.largeFileRestriction(home.appendingPathComponent("Documents/movie.mov"), scope: scope, home: home))
        XCTAssertNotNil(CleanupPolicy.largeFileRestriction(scope.appendingPathComponent(".hidden"), scope: scope, home: home))
    }

    func testPreferencesPersistAndRejectInvalidThreshold() throws {
        let name = "MoonClean.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = Preferences(defaults: defaults)
        XCTAssertEqual(prefs.minimumBytes, 100_000_000)
        prefs.minimumBytes = 500_000_000; prefs.showAllAITools = true; prefs.applicationSort = .name
        let second = Preferences(defaults: defaults)
        XCTAssertEqual(second.minimumBytes, 500_000_000)
        XCTAssertTrue(second.showAllAITools)
        XCTAssertEqual(second.applicationSort, .name)
        defaults.set(-10, forKey: "largeFileMinimumBytes")
        XCTAssertEqual(second.minimumBytes, 100_000_000)
        XCTAssertEqual(formatBytes(0), "0 B")
    }

    func testPostMoveJournalFailureStopsRemainingMoves() throws {
        let first = try file("Library/Caches/notion.id/value").deletingLastPathComponent()
        let second = try file("Library/Caches/com.figma.Desktop/value").deletingLastPathComponent()
        let destination = root.appendingPathComponent("moved-fixture")
        let history = root.appendingPathComponent("history")
        let moves = CountRecorder()
        let service = TrashService(home: root, store: HistoryStore(directory: history), runningCheck: { _ in false }, mover: { url in
            moves.append(1)
            try FileManager.default.moveItem(at: url, to: destination)
            // Simulate a storage failure after the first successful move, only inside this test's directory.
            try FileManager.default.removeItem(at: history)
            try Data("not a directory".utf8).write(to: history)
            return destination
        })
        XCTAssertThrowsError(try service.execute(CleanupPlan(items: [candidate(first), candidate(second)]))) { error in
            XCTAssertTrue(error.localizedDescription.contains("可能已经移动"))
        }
        XCTAssertEqual(moves.values.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
    }
}

private final class EventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [ScanProgress] = []
    func append(_ value: ScanProgress) { lock.lock(); defer { lock.unlock() }; events.append(value) }
    var values: [ScanProgress] { lock.lock(); defer { lock.unlock() }; return events }
}
private final class CountRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [Int] = []
    func append(_ value: Int) { lock.lock(); defer { lock.unlock() }; counts.append(value) }
    var values: [Int] { lock.lock(); defer { lock.unlock() }; return counts }
}
