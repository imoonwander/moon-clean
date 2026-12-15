import XCTest
@testable import CleanCore

final class StorageDashboardTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/dashboard-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    private func reports() throws -> (ApplicationCatalog, ScanReport, ScanReport) {
        for (name, category) in [("Office", "public.app-category.productivity"), ("Developer", "public.app-category.developer-tools")] {
            let contents = root.appendingPathComponent("Applications/\(name).app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info = ["CFBundleName": name, "CFBundleIdentifier": "com.example.shared", "LSApplicationCategoryType": category]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            try Data(repeating: 0x41, count: 16_384).write(to: contents.appendingPathComponent("payload"))
        }
        let preferences = root.appendingPathComponent("Library/Preferences")
        try FileManager.default.createDirectory(at: preferences, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 4096).write(to: preferences.appendingPathComponent("com.example.shared.plist"))
        let scanner = Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")])
        return (scanner.applicationCatalog(cancellation: ScanCancellation()), scanner.applications(cancellation: ScanCancellation()), scanner.cleanup(cancellation: ScanCancellation()))
    }
    func testBodyPartitionProtectedDedupAndUnknownUsage() throws {
        let (catalog, apps, cleanup) = try reports()
        let date = Date()
        let snapshot = StorageDashboard(catalog: catalog, applications: apps, cleanup: cleanup,
            lastUsed: [apps.applications[0].id: date.addingTimeInterval(-91 * 86_400)], at: date)
        XCTAssertTrue(snapshot.complete)
        XCTAssertEqual(snapshot.appCount, 2)
        XCTAssertEqual(snapshot.measuredApps, 2)
        XCTAssertEqual(snapshot.bodyBytes, apps.items.filter { $0.kind == .application }.reduce(0) { $0 + $1.measurement.bytes })
        XCTAssertEqual(snapshot.protectedBytes, apps.items.first { $0.kind == .personal }!.measurement.bytes)
        XCTAssertEqual(snapshot.olderApps, 1)
        XCTAssertEqual(snapshot.unknownUse, 1)
        XCTAssertEqual(snapshot.categories.filter { $0.apps > 0 }.count, 2)
    }
    func testMissingAndCancelledMeasurementsRemainPartial() throws {
        let (catalog, applications, cleanup) = try reports()
        var apps = applications
        apps.applications.removeLast(); apps.items = apps.applications.flatMap(\.items); apps.cancelled = true
        let snapshot = StorageDashboard(catalog: catalog, applications: apps, cleanup: cleanup, lastUsed: [:])
        XCTAssertFalse(snapshot.complete)
        XCTAssertTrue(snapshot.cancelled)
        XCTAssertEqual(snapshot.unknownUse, 2)
        XCTAssertEqual(snapshot.categories.first { $0.apps > 0 && $0.measuredApps == 0 }?.complete, false)
    }
    func testAggregateStoreRoundTripPermissionsInvalidationAndCorruptPreservation() throws {
        let (catalog, apps, cleanup) = try reports()
        let store = DashboardStore(directory: root.appendingPathComponent("Overview"))
        XCTAssertNil(try store.load())
        let snapshot = StorageDashboard(catalog: catalog, applications: apps, cleanup: cleanup, lastUsed: [:])
        try store.save(snapshot)
        XCTAssertEqual(try store.load()?.bodyBytes, snapshot.bodyBytes)
        let file = store.directory.appendingPathComponent("storage-v1.json")
        let data = try Data(contentsOf: file)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(root.path))
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as! NSNumber
        XCTAssertEqual(permissions.intValue & 0o777, 0o600)
        let corrupt = Data("invalid".utf8); try corrupt.write(to: file)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
        try store.invalidate(); XCTAssertNil(try store.load())
    }
}
