import Foundation

public enum ItemKind: String, Codable, Sendable {
    case cache, log, application, personal, largeFile
    public var actionable: Bool { self != .personal }
    public var label: String {
        switch self {
        case .cache: "缓存"
        case .log: "日志"
        case .application: "主程序"
        case .personal: "个人数据 · 保留"
        case .largeFile: "文件 · 自行判断"
        }
    }
}

public struct FileStamp: Codable, Equatable, Sendable {
    public let device: UInt64
    public let inode: UInt64
    public let mode: UInt32
    public let size: Int64
    public let modified: Int64
    public let modifiedNanos: Int64
    public let changed: Int64
    public let changedNanos: Int64
}

public struct Measurement: Codable, Equatable, Sendable {
    public var bytes: Int64
    public var count: Int
    public var fingerprint: UInt64
    public var complete: Bool
}

public struct ScanItem: Identifiable, Codable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let owner: String
    public let kind: ItemKind
    public let explanation: String
    public let stamp: FileStamp
    public let measurement: Measurement
    public let bundleID: String?
    public let appURL: URL?
    public let restriction: String?
    public var disposition: DataDisposition? = nil
    public var appReferenceURL: URL? = nil
    public var helperBundleIDs: [String]? = nil
    public var sizeLabel: String {
        (measurement.complete ? "" : "至少 ") + formatBytes(measurement.bytes)
    }
    public var canSelect: Bool {
        if restriction != nil || disposition == .retained || disposition == .otherVersion || disposition == .unverified { return false }
        if kind == .application, bundleID?.hasPrefix("com.apple.") == true || isMoonCleanBundle(bundleID) { return false }
        return kind.actionable && measurement.complete
    }
}

public struct ApplicationEntry: Identifiable, Sendable {
    public var declaredCategory: String? = nil
    public var category: ApplicationCategory { ApplicationCategory(declared: declaredCategory) }
    public var systemLastUsed: Date? = nil
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let version: String
    public let bundleID: String
    public let items: [ScanItem]
    public let hasOmissions: Bool
    public var bytes: Int64 { uniqueItemBytes(items.filter { $0.disposition != .otherVersion }) }
    public var complete: Bool { !hasOmissions && items.allSatisfy { $0.measurement.complete } }
}

public struct ScanReport: Sendable {
    public init() {}
    public var items: [ScanItem] = []
    public var applications: [ApplicationEntry] = []
    public var issues: [String] = []
    public var cancelled = false
    public var scannedAt = Date()
    public var inspectedLocations = 0
    public var bytes: Int64 { uniqueItemBytes(items) }
}

public struct ScanProgress: Sendable {
    public let current: String
    public let completed: Int
    public let total: Int?
    public let entriesChecked: Int
    public let partialReport: ScanReport
    public init(current: String, completed: Int, total: Int?, entriesChecked: Int = 0, partialReport: ScanReport) {
        self.current = current; self.completed = completed; self.total = total
        self.entriesChecked = entriesChecked; self.partialReport = partialReport
    }
}

public typealias ScanProgressHandler = @Sendable (ScanProgress) -> Void

public struct DiskSpace: Sendable {
    public let total: Int64
    public let available: Int64
    public static func read(at url: URL = FileManager.default.homeDirectoryForCurrentUser) -> DiskSpace? {
        guard let values = try? FileManager.default.attributesOfFileSystem(forPath: url.path),
              let total = values[.systemSize] as? NSNumber,
              let available = values[.systemFreeSize] as? NSNumber else { return nil }
        return DiskSpace(total: total.int64Value, available: available.int64Value)
    }
}

public func formatBytes(_ bytes: Int64) -> String {
    if bytes == 0 { return "0 B" }
    return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

public final class ScanCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    public init() {}
    public func cancel() { lock.lock(); stopped = true; lock.unlock() }
    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }; return stopped
    }
}

public func isMoonCleanBundle(_ identifier: String?) -> Bool {
    identifier == "net.moontool.MoonClean" || identifier == "net.moontool.MoonClean.beta"
}
