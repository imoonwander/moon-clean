import XCTest
@testable import CleanCore

final class ReportInventoryTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/moon-clean-report-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func report(_ mode: String, target: URL? = nil, redact: Bool = true, top: Int = 3) throws -> Data {
        try ReportInventory.generate(mode: mode, target: target ?? root, home: root, top: top, redact: redact, version: "0.19.0")
    }

    func testFolderPrivacyAndRanking() throws {
        for index in 1...6 {
            try Data(repeating: 1, count: index * 4096).write(to: root.appendingPathComponent("private\(index).secret"))
        }
        let data = try report("folder")
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("private"))
        XCTAssertFalse(text.contains("secret"))
        XCTAssertFalse(text.contains(root.lastPathComponent))
        let decoded = try JSONDecoder().decode(ReportSnapshot.self, from: data)
        XCTAssertEqual(decoded.summary.metrics[1].value, "6")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap(json["items"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 6)
        XCTAssertThrowsError(try report("folder", top: 0))
    }

    func testSkippedLinks() throws {
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        XCTAssertThrowsError(try report("folder", target: alias))
        XCTAssertTrue(String(decoding: try report("folder", redact: false), as: UTF8.self).contains("\"symlinks\":1"))
    }

    func testToolDetailsStayPrivate() throws {
        let folder = root.appendingPathComponent(".codex/sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("sensitive content".utf8).write(to: folder.appendingPathComponent("hidden.jsonl"))
        let raw = String(decoding: try report("tools", redact: false), as: UTF8.self)
        XCTAssertTrue(raw.contains("hidden.jsonl"))
        XCTAssertFalse(raw.contains("sensitive content"))
        let redacted = String(decoding: try report("tools"), as: UTF8.self)
        for token in ["hidden", "sessions", "jsonl", "Codex", ".codex"] { XCTAssertFalse(redacted.contains(token)) }
    }

    func testAppAndApplicationsUseSameIdentity() throws {
        let app = root.appendingPathComponent("Secret.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": "org.example.secret", "CFBundleShortVersionString": "1.2.3"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        for mode in ["app", "applications"] {
            let target = mode == "app" ? app : root!
            let raw = String(decoding: try report(mode, target: target, redact: false), as: UTF8.self)
            XCTAssertTrue(raw.contains("org.example.secret"))
            let safe = String(decoding: try report(mode, target: target), as: UTF8.self)
            XCTAssertFalse(safe.lowercased().contains("secret"))
        }
        XCTAssertThrowsError(try report("app"))
    }
}
