import XCTest
@testable import CleanCore

final class L10nTests: XCTestCase {
    func testChineseSourceStaysChineseWhenRequested() {
        XCTAssertEqual(L10n.text("概览", language: .zhHans), "概览")
        XCTAssertEqual(L10n.text("已移入废纸篓", language: .zhHans), "已移入废纸篓")
    }

    func testEnglishCoversInterfaceCopyWithoutChangingPathsOrNames() {
        XCTAssertEqual(L10n.text("概览", language: .en), "Overview")
        XCTAssertEqual(L10n.text("已移入废纸篓", language: .en), "Moved to Trash")
        XCTAssertEqual(L10n.text("隐藏文件夹", language: .en), "Hidden Folders")
        XCTAssertEqual(L10n.text("正在扫描 /Users/example/下载/file", language: .en), "Scanning /Users/example/下载/file")
        XCTAssertEqual(L10n.text("正在扫描 /tmp/scope · 已检查 12 个目录项", language: .en), "Scanning /tmp/scope · 12 directory entries checked")
        XCTAssertEqual(L10n.text("选择 WeChat", language: .en), "Select WeChat")
        XCTAssertEqual(L10n.text("WeChat", language: .en), "WeChat")
        XCTAssertEqual(L10n.text("Moved to Trash", language: .en), "Moved to Trash")
        let issues = L10n.englishCoverageIssues()
        XCTAssertTrue(issues.isEmpty, issues.joined(separator: "\n"))
    }
}
