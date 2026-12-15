import Foundation

public struct CategoryStorage: Codable, Sendable {
    public let category: String
    public let apps: Int
    public let measuredApps: Int
    public let bytes: Int64
    public let complete: Bool
    public init(category: String, apps: Int, measuredApps: Int, bytes: Int64, complete: Bool) {
        self.category = category; self.apps = apps; self.measuredApps = measuredApps; self.bytes = bytes; self.complete = complete
    }
}
/// Aggregate-only review snapshot. Never contains actionable paths or file identities.
public struct StorageDashboard: Codable, Sendable {
    public let version: Int
    public let scannedAt: Date
    public let categories: [CategoryStorage]
    public let cacheBytes: Int64
    public let cacheCount: Int
    public let cacheComplete: Bool
    public let protectedBytes: Int64
    public let protectedComplete: Bool
    public let olderApps: Int
    public let olderAppBytes: Int64
    public let unknownUse: Int
    public let issues: Int
    public let cancelled: Bool
    public var bodyBytes: Int64 { categories.reduce(0) { $0 + $1.bytes } }
    public var measuredApps: Int { categories.reduce(0) { $0 + $1.measuredApps } }
    public var appCount: Int { categories.reduce(0) { $0 + $1.apps } }
    public var complete: Bool { !cancelled && categories.allSatisfy(\.complete) }

    public init(catalog: ApplicationCatalog, applications: ScanReport, cleanup: ScanReport,
                lastUsed: [String: Date], at date: Date = Date()) {
        version = 1; scannedAt = date
        cancelled = applications.cancelled || cleanup.cancelled || catalog.cancelled
        categories = ApplicationCategory.allCases.map { category in
            let identities = catalog.applications.filter { $0.category == category }
            let entries = applications.applications.filter { $0.category == category }
            let bodies = entries.flatMap(\.items).filter { $0.kind == .application }
            return CategoryStorage(category: category.rawValue, apps: identities.count,
                                   measuredApps: bodies.count, bytes: bodies.reduce(0) { $0 + $1.measurement.bytes },
                                   complete: !applications.cancelled && bodies.count == identities.count && bodies.allSatisfy { $0.measurement.complete })
        }
        // A shared preference/support path must not be counted once per installation.
        var seen = Set<String>()
        let personal = applications.items.filter { $0.kind == .personal && seen.insert($0.id).inserted }
        protectedBytes = personal.reduce(0) { $0 + $1.measurement.bytes }
        protectedComplete = !applications.cancelled && applications.issues.isEmpty && personal.allSatisfy { $0.measurement.complete }
        let caches = cleanup.items.filter { ($0.kind == .cache || $0.kind == .log) && $0.canSelect }
        cacheBytes = caches.reduce(0) { $0 + $1.measurement.bytes }; cacheCount = caches.count
        cacheComplete = !cleanup.cancelled && cleanup.issues.isEmpty && caches.allSatisfy { $0.measurement.complete }
        let old = catalog.applications.filter {
            lastUsed[$0.url.path].map { $0 <= date && date.timeIntervalSince($0) >= 90 * 86_400 } ?? false
        }
        olderApps = old.count
        let oldURLs = Set(old.map { $0.url.path })
        olderAppBytes = applications.applications.filter { oldURLs.contains($0.id) }.flatMap(\.items).filter { $0.kind == .application }.reduce(0) { $0 + $1.measurement.bytes }
        unknownUse = catalog.applications.filter { lastUsed[$0.url.path] == nil }.count
        issues = applications.issues.count + cleanup.issues.count + catalog.issues.count
    }
}

public struct DashboardStore {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }
    private var file: URL { directory.appendingPathComponent("storage-v1.json") }
    public func load() throws -> StorageDashboard? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        try FileInspection.validateAncestors(file)
        let value = try JSONDecoder().decode(StorageDashboard.self, from: Data(contentsOf: file))
        guard value.version == 1 else { throw InspectionError.unreadable("看板快照版本不支持") }
        return value
    }
    public func invalidate() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileInspection.validateAncestors(file)
        try FileManager.default.removeItem(at: file)
    }
    public func save(_ value: StorageDashboard) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileInspection.validateAncestors(directory)
        if FileManager.default.fileExists(atPath: file.path) { try FileInspection.validateAncestors(file) }
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
