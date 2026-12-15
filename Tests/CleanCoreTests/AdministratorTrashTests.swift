import XCTest
@testable import CleanCore

final class AdministratorTrashTests: XCTestCase {
    private var root: URL!
    private var apps: URL { root.appendingPathComponent("Applications") }
    private var trash: URL { root.appendingPathComponent(".Trash") }

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/private/tmp/admin-trash-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func app(name: String = "Fixture", id: String = "net.fixture.media") throws -> URL {
        let url = apps.appendingPathComponent(name + ".app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleName": name], format: .xml, options: 0)
        try plist.write(to: url.appendingPathComponent("Contents/Info.plist"))
        return url
    }

    func testRootOwnedAppPromptsOnceAndLandsInTrash() throws {
        let source = try app()
        var commands: [String] = []
        let moved = try AdministratorTrash.move(source, allowedParents: [apps], home: root, owner: { _ in 0 }, ordinary: { _ in
            XCTFail("ordinary trash should not be used")
            return source
        }, runner: { command in
            commands.append(command)
            let destination = self.trash.appendingPathComponent("Fixture.app")
            try FileManager.default.moveItem(at: source, to: destination)
        })
        XCTAssertEqual(commands.count, 1)
        XCTAssertTrue(commands[0].contains("/bin/mv -- "))
        XCTAssertTrue(commands[0].contains("/usr/sbin/chown -R "))
        XCTAssertFalse(commands[0].contains("rm "))
        XCTAssertEqual(moved.standardizedFileURL.path, trash.appendingPathComponent("Fixture.app").standardizedFileURL.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testUserOwnedFileDoesNotRequestAdministrator() throws {
        let source = try app()
        let moved = try AdministratorTrash.move(source, allowedParents: [apps], home: root, owner: { _ in getuid() }, ordinary: { url in
            let destination = self.trash.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }, runner: { _ in XCTFail("administrator prompt is not used for a user-owned app") })
        XCTAssertTrue(moved.path.hasSuffix("Fixture.app"))
    }

    func testCacheAndOutsideAppDoNotElevate() throws {
        let cache = root.appendingPathComponent("Library/Caches/net.fixture.media")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        XCTAssertThrowsError(try AdministratorTrash.move(cache, allowedParents: [apps], home: root, owner: { _ in 0 }, runner: { _ in
            XCTFail("cache must not be elevated")
        }))
        let outside = root.appendingPathComponent("Elsewhere/Other.app")
        try FileManager.default.createDirectory(at: outside.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "net.fixture.other"], format: .xml, options: 0)
        try plist.write(to: outside.appendingPathComponent("Contents/Info.plist"))
        XCTAssertThrowsError(try AdministratorTrash.move(outside, allowedParents: [apps], home: root, owner: { _ in 0 }, runner: { _ in
            XCTFail("apps outside the allowed directory must not be elevated")
        }))
    }

    func testProtectedIdentitiesDoNotElevate() throws {
        for identifier in ["com.apple.Safari", "net.moontool.MoonClean"] {
            let source = try app(name: identifier.replacingOccurrences(of: ".", with: "-"), id: identifier)
            XCTAssertThrowsError(try AdministratorTrash.move(source, allowedParents: [apps], home: root, owner: { _ in 0 }, runner: { _ in
                XCTFail("protected app must not be elevated")
            }))
            try FileManager.default.removeItem(at: source)
        }
    }

    func testCancellationLeavesTheAppInPlace() throws {
        let source = try app()
        XCTAssertThrowsError(try AdministratorTrash.move(source, allowedParents: [apps], home: root, owner: { _ in 0 }, runner: { _ in
            throw TrashMoveError("已取消管理员授权，应用未移动。")
        })) { error in
            XCTAssertEqual((error as? TrashMoveError)?.message, "已取消管理员授权，应用未移动。")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testExistingTrashNameGetsASuffix() throws {
        let source = try app()
        try FileManager.default.createDirectory(at: trash.appendingPathComponent("Fixture.app"), withIntermediateDirectories: true)
        let moved = try AdministratorTrash.move(source, allowedParents: [apps], home: root, owner: { _ in 0 }, runner: { _ in
            try FileManager.default.moveItem(at: source, to: self.trash.appendingPathComponent("Fixture 2.app"))
        })
        XCTAssertEqual(moved.lastPathComponent, "Fixture 2.app")
    }

    func testShellQuoteDoesNotExecuteSubstitutions() throws {
        let path = "/Applications/O'Hare $(touch /tmp/moonclean-quote-should-not-exist).app"
        let quoted = AdministratorTrash.shellQuote(path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "printf %s \(quoted)"]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(text, path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: "/tmp/moonclean-quote-should-not-exist"))
    }
}
