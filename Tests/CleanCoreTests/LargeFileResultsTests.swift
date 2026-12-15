import XCTest
@testable import CleanCore

final class LargeFileResultsTests: XCTestCase {
    func testThresholdAndTypeFiltersDoNotMakeProtectedFilesSelectable() throws {
        let root = URL(fileURLWithPath: "/private/tmp/large-results-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func item(_ name: String, size: Int, restriction: String? = nil) throws -> ScanItem {
            let url = root.appendingPathComponent(name)
            try Data(repeating: 0x41, count: size).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(size))], ofItemAtPath: url.path)
            return try FileInspection.item(url: url, name: name, owner: "test", kind: .largeFile,
                                           explanation: "test", cancellation: ScanCancellation(), restriction: restriction)
        }
        let movie = try item("旅行.mp4", size: 4096)
        let archive = try item("备份.ZIP", size: 8192, restriction: "protected")
        let document = try item("说明.pdf", size: 2048)
        let all = [movie, archive, document]
        XCTAssertEqual(LargeFileResults.filter(all, minimumBytes: 0, query: "", type: .all, sort: .oldest).map(\.id), [document.id, movie.id, archive.id])
        XCTAssertEqual(LargeFileResults.filter(all, minimumBytes: 0, query: "", type: .all, sort: .newest).map(\.id), [archive.id, movie.id, document.id])
        XCTAssertEqual(LargeFileResults.filter(all, minimumBytes: 4096, query: "", type: .all, sort: .size).map(\.id), [archive.id, movie.id])
        XCTAssertEqual(LargeFileResults.filter(all, minimumBytes: 0, query: "旅行", type: .video, sort: .name).map(\.id), [movie.id])
        let protected = LargeFileResults.filter(all, minimumBytes: 0, query: "", type: .archive, sort: .size)
        XCTAssertEqual(protected.count, 1)
        XCTAssertFalse(protected[0].canSelect)
        XCTAssertTrue(LargeFileResults.filter(all, minimumBytes: 9000, query: "", type: .all, sort: .size).isEmpty)
    }
    func testTypesUseExtensionRatherThanReadingContent() {
        XCTAssertTrue(LargeFileType.archive.matches(URL(fileURLWithPath: "/not-present/installer.dmg")))
        XCTAssertTrue(LargeFileType.document.matches(URL(fileURLWithPath: "/not-present/deck.pptx")))
        XCTAssertTrue(LargeFileType.other.matches(URL(fileURLWithPath: "/not-present/no-extension")))
        XCTAssertFalse(LargeFileType.video.matches(URL(fileURLWithPath: "/not-present/music.mp3")))
    }
}
