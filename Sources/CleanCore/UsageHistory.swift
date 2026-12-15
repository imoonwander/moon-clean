import Foundation
import Darwin

public struct UsageApp: Codable, Sendable, Equatable {
    public let bundleID: String
    public let path: String
    public var id: String { bundleID + "|" + path }
    public init(bundleID: String, url: URL) { self.bundleID = bundleID; path = url.standardizedFileURL.path }
}

public struct UsageDay: Codable, Sendable {
    public var activations = 0
    public var launches = 0
    public var seconds: TimeInterval = 0
}

public struct UsageRecord: Codable, Sendable {
    public let app: UsageApp
    public var lastObserved: Date?
    public var days: [String: UsageDay] = [:]
}

public struct UsageArchive: Codable, Sendable {
    public var version = 1
    public var startedAt: Date?
    public var records: [String: UsageRecord] = [:]
    public init() {}
    public func summary(for app: UsageApp, at now: Date) -> UsageDay? {
        guard let record = records[app.id] else { return nil }
        let today = Int(floor(now.timeIntervalSince1970 / 86_400))
        return record.days.reduce(into: UsageDay()) { total, item in
            guard let day = Int(item.key), day >= today - 29, day <= today else { return }
            total.activations += item.value.activations
            total.launches += item.value.launches
            total.seconds += item.value.seconds
        }
    }
}

/// Aggregates only observed intervals; restarting never fills an unobserved gap.
public struct UsageLedger: Sendable {
    public private(set) var archive: UsageArchive
    private var front: UsageApp?
    private var previousDate: Date?
    private var previousUptime: TimeInterval?
    private var previousEligible = false
    public init(archive: UsageArchive = UsageArchive()) { self.archive = archive }

    public mutating func start(at date: Date) {
        if archive.startedAt == nil { archive.startedAt = date }
    }
    public mutating func activate(_ app: UsageApp?, at date: Date, uptime: TimeInterval, eligible: Bool, count: Bool) {
        tick(at: date, uptime: uptime, eligible: eligible)
        let changed = app != front
        front = app
        if let app, eligible {
            var record = archive.records[app.id] ?? UsageRecord(app: app)
            record.lastObserved = date
            if changed && count {
                let key = dayKey(date)
                record.days[key, default: UsageDay()].activations += 1
            }
            archive.records[app.id] = record
        }
    }
    public mutating func launch(_ app: UsageApp, at date: Date) {
        var record = archive.records[app.id] ?? UsageRecord(app: app)
        record.days[dayKey(date), default: UsageDay()].launches += 1
        archive.records[app.id] = record
    }
    public mutating func tick(at date: Date, uptime: TimeInterval, eligible: Bool) {
        defer { previousDate = date; previousUptime = uptime; previousEligible = eligible }
        guard let front, eligible, previousEligible, let before = previousDate, let previousUptime else { return }
        let delta = uptime - previousUptime
        let wall = date.timeIntervalSince(before)
        guard delta > 0, delta <= 15, abs(wall - delta) < 2 else { return }
        var record = archive.records[front.id] ?? UsageRecord(app: front)
        record.lastObserved = date
        // Split a short observed interval across UTC day boundaries.
        var cursor = before
        while cursor < date {
            let day = floor(cursor.timeIntervalSince1970 / 86_400)
            let end = min(date, Date(timeIntervalSince1970: (day + 1) * 86_400))
            record.days[dayKey(cursor), default: UsageDay()].seconds += end.timeIntervalSince(cursor)
            cursor = end
        }
        archive.records[front.id] = record
        prune(at: date)
    }
    public mutating func pause(at date: Date, uptime: TimeInterval) {
        tick(at: date, uptime: uptime, eligible: false)
        front = nil
    }
    private func dayKey(_ date: Date) -> String { String(Int(floor(date.timeIntervalSince1970 / 86_400))) }
    private mutating func prune(at date: Date) {
        let earliest = Int(floor(date.timeIntervalSince1970 / 86_400)) - 29
        for key in Array(archive.records.keys) {
            guard var record = archive.records[key] else { continue }
            record.days = record.days.filter { Int($0.key).map { $0 >= earliest } ?? false }
            archive.records[key] = record
        }
    }
}

public final class UsageStore {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }
    public func load() throws -> UsageArchive {
        let file = directory.appendingPathComponent("usage-v1.json")
        try validateExistingAncestors(file)
        var info = stat()
        if lstat(file.path, &info) != 0 {
            if errno == ENOENT { return UsageArchive() }
            throw InspectionError.unreadable(file.path)
        }
        try FileInspection.validateAncestors(file)
        let archive = try JSONDecoder().decode(UsageArchive.self, from: Data(contentsOf: file))
        guard archive.version == 1 else { throw InspectionError.unreadable("不支持的使用记录版本") }
        for (key, record) in archive.records {
            guard key == record.app.id, !record.app.bundleID.isEmpty, record.app.path.hasPrefix("/"),
                  record.lastObserved?.timeIntervalSince1970.isFinite != false,
                  record.days.allSatisfy({ Int($0.key) != nil && $0.value.activations >= 0 && $0.value.activations < 1_000_000_000 && $0.value.launches >= 0 && $0.value.launches < 1_000_000_000 && $0.value.seconds.isFinite && $0.value.seconds >= 0 && $0.value.seconds < 1_000_000_000 }) else {
                throw InspectionError.unreadable("使用记录内容无效")
            }
        }
        return archive
    }
    private func validateExistingAncestors(_ url: URL) throws {
        var current = url
        while current.path != "/" {
            var info = stat()
            if lstat(current.path, &info) == 0 {
                if info.st_mode & S_IFMT == S_IFLNK { throw InspectionError.symbolicLink(current.path) }
            } else if errno != ENOENT { throw InspectionError.unreadable(current.path) }
            current.deleteLastPathComponent()
        }
    }
    public func save(_ archive: UsageArchive) throws {
        let fm = FileManager.default
        try validateExistingAncestors(directory)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let file = directory.appendingPathComponent("usage-v1.json")
        try validateExistingAncestors(file)
        try JSONEncoder().encode(archive).write(to: file, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
