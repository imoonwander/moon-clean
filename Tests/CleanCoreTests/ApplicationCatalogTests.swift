import XCTest
@testable import CleanCore

final class ApplicationCatalogTests: XCTestCase {
    func testDeclaredCategoriesAndGameSubcategoriesMapWithoutNameGuessing() {
        XCTAssertEqual(ApplicationCategory(declared: "public.app-category.productivity"), .office)
        XCTAssertEqual(ApplicationCategory(declared: "public.app-category.developer-tools"), .development)
        XCTAssertEqual(ApplicationCategory(declared: "public.app-category.role-playing-games"), .games)
        XCTAssertEqual(ApplicationCategory(declared: "public.app-category.education"), .other)
        XCTAssertEqual(ApplicationCategory(declared: "not-a-category-games"), .unknown)
        XCTAssertEqual(ApplicationCategory(declared: "public.app-category.invented-games"), .unknown)
        XCTAssertEqual(ApplicationCategory(declared: "public.app-category.invented"), .unknown)
        XCTAssertEqual(ApplicationCategory(declared: nil), .unknown)
    }
    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: "/private/tmp/catalog-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Applications"), withIntermediateDirectories: true)
        return root
    }
    private func app(_ name: String, category: String?, root: URL) throws -> URL {
        let url = root.appendingPathComponent("Applications/" + name + ".app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        var info = ["CFBundleIdentifier": "com.example." + name, "CFBundleName": name]
        info["LSApplicationCategoryType"] = category
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appendingPathComponent("Contents/Info.plist"))
        return url
    }
    func testCatalogReadsDeclarationAndDoesNotTraverseBundleOrRelatedFolders() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let url = try app("Editor", category: "public.app-category.developer-tools", root: root)
        try FileManager.default.createSymbolicLink(at: url.appendingPathComponent("Contents/Unrelated"), withDestinationURL: root.appendingPathComponent("missing"))
        let scanner = Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")])
        let catalog = scanner.applicationCatalog(cancellation: ScanCancellation())
        XCTAssertEqual(catalog.applications.count, 1); XCTAssertTrue(catalog.issues.isEmpty)
        XCTAssertEqual(catalog.applications.first?.category, .development)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }
    func testEveryCatalogEntryBelongsToExactlyOneCategoryIncludingUnknown() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        _ = try app("NamedDeveloperTool", category: nil, root: root)
        _ = try app("Editor", category: "public.app-category.productivity", root: root)
        let catalog = Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")]).applicationCatalog(cancellation: ScanCancellation())
        let counts = Dictionary(grouping: catalog.applications, by: \.category).mapValues(\.count)
        XCTAssertEqual(counts.values.reduce(0, +), catalog.applications.count)
        XCTAssertEqual(counts[.unknown], 1); XCTAssertNil(counts[.development])
    }
    func testCancelledCatalogIsExplicitRatherThanCompleteEmptyInventory() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        _ = try app("Example", category: nil, root: root)
        let token = ScanCancellation(); token.cancel()
        let catalog = Scanner(home: root, applicationsDirectories: [root.appendingPathComponent("Applications")]).applicationCatalog(cancellation: token)
        XCTAssertTrue(catalog.cancelled); XCTAssertTrue(catalog.applications.isEmpty)
    }
}
