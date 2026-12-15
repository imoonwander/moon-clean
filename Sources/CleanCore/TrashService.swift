import AppKit
import Foundation

public struct TrashRecord: Identifiable, Codable, Sendable {
    public let id: UUID
    public let originalURL: URL
    public var trashURL: URL?
    public let name: String
    public let bytes: Int64
    public var status: String
    public var detail: String
    public var trashStamp: FileStamp?
    public var trashMeasurement: Measurement?
    public var applicationProof: ArchivedApplicationProof? = nil
}

public struct CleanupSession: Identifiable, Codable, Sendable {
    public let id: UUID
    public let date: Date
    public var records: [TrashRecord]
    public var availableBefore: Int64?
    public var availableAfter: Int64?
    public var leftovers: [LeftoverSnapshot]? = nil
    public var parentUninstallID: UUID? = nil
    public var movedBytes: Int64 { records.filter { $0.status == "已移入废纸篓" }.reduce(0) { $0 + $1.bytes } }
}

public final class HistoryStore: @unchecked Sendable {
    public let directory: URL
    public init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MoonClean/History")
    }
    public func save(_ session: CleanupSession) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileInspection.validateAncestors(directory)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let data = try JSONEncoder().encode(session)
        let file = directory.appendingPathComponent(session.id.uuidString + ".json")
        try data.write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    public func load() throws -> [CleanupSession] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        try FileInspection.validateAncestors(directory)
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .map { try JSONDecoder().decode(CleanupSession.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date > $1.date }
    }
}

public struct CleanupPlan: Sendable {
    public let items: [ScanItem]
    public let createdAt: Date
    public let folderScope: URL?
    public let uninstalledApplication: UninstalledApplicationContext?
    public var bytes: Int64 { items.reduce(0) { $0 + $1.measurement.bytes } }
    public init(items: [ScanItem], folderScope: URL? = nil, createdAt: Date = Date(), uninstalledApplication: UninstalledApplicationContext? = nil) {
        self.items = items; self.folderScope = folderScope; self.createdAt = createdAt; self.uninstalledApplication = uninstalledApplication
    }
}

public final class TrashService: @unchecked Sendable {
    private let home: URL
    private let appDirectories: [URL]
    private let store: HistoryStore
    private let userCacheDirectory: URL?
    private let runningCheck: @Sendable (ScanItem) -> Bool
    private let mover: @Sendable (URL) throws -> URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                appDirectories: [URL]? = nil, store: HistoryStore = HistoryStore(),
                runningCheck: (@Sendable (ScanItem) -> Bool)? = nil,
                mover: (@Sendable (URL) throws -> URL)? = nil, userCacheDirectory: URL? = nil) {
        let directories = appDirectories ?? [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        self.home = home
        self.appDirectories = directories
        self.store = store
        self.userCacheDirectory = userCacheDirectory
        self.runningCheck = runningCheck ?? { item in Self.isRunning(item) }
        self.mover = mover ?? { url in
            try AdministratorTrash.move(url, allowedParents: directories, home: home)
        }
    }

    public func validate(_ item: ScanItem, folderScope: URL?, uninstalledApplication: UninstalledApplicationContext? = nil) throws {
        guard item.canSelect else { throw InspectionError.disallowed(item.url.path) }
        try FileInspection.validateAncestors(item.url)
        let path = item.url.path
        var permitted = false
        switch item.kind {
        case .personal: break
        case .application:
            permitted = appDirectories.contains { item.url.deletingLastPathComponent().standardizedFileURL.path == $0.standardizedFileURL.path }
                && item.url.pathExtension == "app"
                && item.bundleID != nil && item.bundleID?.hasPrefix("com.apple.") == false
                && !isMoonCleanBundle(item.bundleID)
        case .cache, .log:
            let rules = Scanner.cleanupRules.map { home.appendingPathComponent($0.0).path }
                + Scanner.aiRules.filter { $0.2.actionable }.map { home.appendingPathComponent($0.0).path }
            permitted = rules.contains(path)
            if let bundleID = item.bundleID, Scanner.validBundleID(bundleID), let appURL = item.appURL {
                let identity: ApplicationIdentity
                if let context = uninstalledApplication {
                    identity = try verifiedUninstalledIdentity(context)
                    guard appURL.path == identity.url.path, item.appReferenceURL?.path == identity.referenceURL?.path,
                          Set(item.helperBundleIDs ?? []) == Set(identity.helperBundleIDs) else {
                        throw InspectionError.changed("残留清理的应用证明不匹配")
                    }
                } else {
                    guard appDirectories.contains(where: { appURL.deletingLastPathComponent().standardizedFileURL.path == $0.standardizedFileURL.path }) else {
                        throw InspectionError.disallowed("关联应用不在安装范围")
                    }
                    identity = try ApplicationIdentity.read(appURL)
                }
                guard identity.bundleID == bundleID else { throw InspectionError.changed("关联应用身份发生变化") }
                let scanner = Scanner(home: home, applicationsDirectories: appDirectories, userCacheDirectory: userCacheDirectory)
                let catalog = scanner.applicationCatalog(cancellation: ScanCancellation())
                let candidates = scanner.relatedCandidates(for: identity, catalog: catalog)
                permitted = candidates.items.contains {
                    $0.url.path == path && $0.kind == item.kind && $0.restriction == nil && $0.disposition == .cache
                }
            } else if uninstalledApplication != nil { permitted = false }
        case .largeFile:
            if let folderScope {
                try FileInspection.validateAncestors(folderScope)
                // Only files from a chosen non-system folder; never source control or hidden metadata.
                permitted = CleanupPolicy.largeFileRestriction(item.url, scope: folderScope, home: home) == nil
                    && item.stamp.mode & UInt32(S_IFMT) == UInt32(S_IFREG)
            }
        }
        guard permitted else { throw InspectionError.disallowed(path) }
        guard try FileInspection.stamp(item.url) == item.stamp else { throw InspectionError.changed(path) }
        let now = try FileInspection.measure(item.url, cancellation: ScanCancellation())
        guard now.complete, now == item.measurement else { throw InspectionError.changed(path) }
    }

    public func execute(_ plan: CleanupPlan) throws -> CleanupSession {
        guard !plan.items.isEmpty, Date().timeIntervalSince(plan.createdAt) < 900 else {
            throw InspectionError.disallowed("清单为空或已过期，请重新扫描")
        }
        if plan.uninstalledApplication != nil {
            guard plan.folderScope == nil, plan.items.allSatisfy({ $0.kind == .cache || $0.kind == .log }) else {
                throw InspectionError.disallowed("残留清理仅允许重新核对的缓存与日志")
            }
        }
        let paths = plan.items.map { $0.url.path }
        guard Set(paths).count == paths.count,
              !paths.contains(where: { parent in paths.contains { $0 != parent && $0.hasPrefix(parent + "/") } }) else {
            throw InspectionError.disallowed("清单存在重复或父子路径，需重新选择")
        }
        // Related caches must be validated while their identifying bundle still exists.
        let ordered = plan.items.filter { $0.kind != .application } + plan.items.filter { $0.kind == .application }
        var removedIdentities = [ApplicationIdentity]()
        var session = CleanupSession(id: UUID(), date: Date(), records: [], availableBefore: DiskSpace.read(at: home)?.available)
        session.parentUninstallID = plan.uninstalledApplication?.sessionID
        // Persist an intent journal BEFORE attempting any mutation.
        session.records = ordered.map { TrashRecord(id: UUID(), originalURL: $0.url, name: $0.owner + " · " + $0.name,
            bytes: $0.measurement.bytes, status: "待处理", detail: "操作中断时请核对原路径与废纸篓。") }
        try store.save(session)
        for (index, item) in ordered.enumerated() {
            do {
                try validate(item, folderScope: plan.folderScope, uninstalledApplication: plan.uninstalledApplication)
                guard !runningCheck(item) else { throw InspectionError.disallowed("相关应用或命令行任务正在运行：\(item.owner)") }
                guard try FileInspection.stamp(item.url) == item.stamp else { throw InspectionError.changed(item.url.path) }
                let identity = item.kind == .application ? try ApplicationIdentity.read(item.url) : nil
                let proof = try identity.map { try ArchivedApplicationProof($0) }
                let trashURL = try mover(item.url)
                session.records[index].trashURL = trashURL
                session.records[index].status = "已移动，待核实"
                guard !FileManager.default.fileExists(atPath: item.url.path), FileManager.default.fileExists(atPath: trashURL.path) else {
                    throw InspectionError.unreadable("移动结果未能核实，请检查废纸篓")
                }
                session.records[index].status = "已移入废纸篓"
                session.records[index].applicationProof = proof
                if let identity { removedIdentities.append(identity.referringToOriginal(item.url, proofURL: trashURL)) }
                session.records[index].detail = "尚未永久删除，空间可能没有立即释放。"
                session.records[index].trashStamp = try? FileInspection.stamp(trashURL)
                session.records[index].trashMeasurement = try? FileInspection.measure(trashURL, cancellation: ScanCancellation())
            } catch {
                session.records[index].status = session.records[index].trashURL == nil ? "未处理" : "已移动，待核实"
                session.records[index].detail = error.localizedDescription
            }
            // If saving fails, stop instead of performing further unjournaled operations.
            do { try store.save(session) } catch { throw InspectionError.journal(error.localizedDescription) }
        }
        if let context = plan.uninstalledApplication {
            removedIdentities.append(try verifiedUninstalledIdentity(context))
        }
        let scanner = Scanner(home: home, applicationsDirectories: appDirectories, userCacheDirectory: userCacheDirectory)
        session.leftovers = removedIdentities.map { identity in
            let token = ScanCancellation()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 15) { token.cancel() }
            return LeftoverSnapshot(identity: identity, report: scanner.applicationLeftovers(for: identity, cancellation: token))
        }
        session.availableAfter = DiskSpace.read(at: home)?.available
        do { try store.save(session) } catch { throw InspectionError.journal(error.localizedDescription) }
        return session
    }

    private func verifiedUninstalledIdentity(_ context: UninstalledApplicationContext) throws -> ApplicationIdentity {
        guard let session = try store.load().first(where: { $0.id == context.sessionID }),
              let record = session.records.first(where: { $0.id == context.recordID }),
              record.status == "已移入废纸篓", record.originalURL.pathExtension == "app",
              appDirectories.contains(where: { $0.standardizedFileURL.path == record.originalURL.deletingLastPathComponent().standardizedFileURL.path }),
              let url = record.trashURL, let stamp = record.trashStamp, let measurement = record.trashMeasurement, measurement.complete else {
            throw InspectionError.disallowed("没有可验证的应用卸载记录")
        }
        guard !FileManager.default.fileExists(atPath: record.originalURL.path) else {
            throw InspectionError.changed("原位置已重新安装应用，请从应用页重新扫描")
        }
        try FileInspection.validateAncestors(url)
        let current = try FileInspection.stamp(url)
        let identity = try ApplicationIdentity.read(url).referringToOriginal(record.originalURL, proofURL: url)
        if let proof = record.applicationProof {
            guard current.device == stamp.device, current.inode == stamp.inode, current.mode == stamp.mode,
                  proof.matches(identity) else {
                throw InspectionError.changed("废纸篓中的应用身份已变化，无法确认残留归属")
            }
        } else {
            // Legacy receipts have no metadata digest; keep their stricter check.
            guard current == stamp, try FileInspection.measure(url, cancellation: ScanCancellation()) == measurement else {
                throw InspectionError.changed("废纸篓中的应用已变化，无法确认残留归属")
            }
        }
        guard !identity.bundleID.hasPrefix("com.apple."), !isMoonCleanBundle(identity.bundleID) else {
            throw InspectionError.disallowed("系统应用和Moon Clean不允许残留清理")
        }
        return identity
    }

    public func reviewLeftoverCleanup(_ context: UninstalledApplicationContext, cancellation: ScanCancellation = ScanCancellation()) throws -> LeftoverCleanupReview {
        let identity = try verifiedUninstalledIdentity(context)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 15) { cancellation.cancel() }
        let scanner = Scanner(home: home, applicationsDirectories: appDirectories, userCacheDirectory: userCacheDirectory)
        let report = scanner.applicationLeftovers(for: identity, cancellation: cancellation)
        return LeftoverCleanupReview(context: context, identity: identity, report: report)
    }

    public func rescanLeftovers(session: CleanupSession, recordID: UUID) throws -> CleanupSession {
        let context = UninstalledApplicationContext(sessionID: session.id, recordID: recordID)
        let identity = try verifiedUninstalledIdentity(context)
        let review = try reviewLeftoverCleanup(context)
        var updated = try store.load().first(where: { $0.id == session.id }) ?? session
        updated.leftovers = (updated.leftovers ?? []).filter { $0.appURL.path != identity.url.path }
            + [LeftoverSnapshot(identity: identity, report: review.report)]
        try store.save(updated)
        return updated
    }

    public func restore(session: CleanupSession, recordID: UUID) throws -> CleanupSession {
        var updated = session
        guard let index = updated.records.firstIndex(where: { $0.id == recordID }) else { throw InspectionError.disallowed("记录不存在") }
        let record = updated.records[index]
        guard record.status == "已移入废纸篓", let trashURL = record.trashURL, let expected = record.trashStamp,
              let measured = record.trashMeasurement, measured.complete else { throw InspectionError.disallowed("此项无法验证恢复条件") }
        try FileInspection.validateAncestors(trashURL)
        let stamp = try FileInspection.stamp(trashURL)
        guard stamp == expected, try FileInspection.measure(trashURL, cancellation: ScanCancellation()) == measured else {
            throw InspectionError.changed(trashURL.path)
        }
        guard !FileManager.default.fileExists(atPath: record.originalURL.path) else { throw InspectionError.disallowed("原位置已有文件，恢复不会覆盖它") }
        try FileInspection.validateAncestors(record.originalURL.deletingLastPathComponent())
        // Never create missing ancestors or overwrite newly created data.
        try FileManager.default.moveItem(at: trashURL, to: record.originalURL)
        updated.records[index].status = "已恢复"
        updated.records[index].detail = "已移回原位置。"
        do { try store.save(updated) }
        catch { throw InspectionError.journal("文件已移回原位置，但恢复记录未写回。\(error.localizedDescription)") }
        return updated
    }

    private static func isRunning(_ item: ScanItem) -> Bool {
        RunningApplicationGuard.blockingReason(for: [item]) != nil
    }
}
