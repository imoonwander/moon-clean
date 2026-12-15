import Darwin
import AppKit
import Foundation

public enum DataDisposition: String, Codable, Sendable, CaseIterable {
    case cache, retained, otherVersion, unverified
    public var label: String {
        switch self {
        case .cache: "可清缓存"
        case .retained: "保留数据"
        case .otherVersion: "其他版本的数据 · 保留"
        case .unverified: "归属待确认 · 保留"
        }
    }
}

struct RelatedCandidate {
    let url: URL
    let kind: ItemKind
    let name: String
    let explanation: String
    let restriction: String?
    let disposition: DataDisposition
}

extension Scanner {
    /// Name hints only discover review candidates. Only exact metadata names can
    /// authorize the bounded Electron cache layout; all other data stays locked.
    func relatedCandidates(for target: ApplicationIdentity, catalog: ApplicationCatalog) -> (items: [RelatedCandidate], issues: [String]) {
        let peers = catalog.applications.filter { $0.url.standardizedFileURL.path != target.url.standardizedFileURL.path }
        let sameID = peers.filter { $0.bundleID == target.bundleID }
        let running = NSWorkspace.shared.runningApplications
        var items = Self.relatedPaths(bundleID: target.bundleID).map { path, kind, explanation in
            RelatedCandidate(url: home.appendingPathComponent(path), kind: kind, name: kind.label,
                explanation: explanation, restriction: sameID.isEmpty ? nil : "相同应用标识仍有其他安装，关联数据保留。",
                disposition: !sameID.isEmpty ? .otherVersion : (kind.actionable ? .cache : .retained))
        }
        if let cacheRoot = userCacheDirectory {
            for id in [target.bundleID] + target.helperBundleIDs {
                let conflicts = peers.filter { $0.bundleID == id || $0.helperBundleIDs.contains(id) || $0.bundleID == target.bundleID }
                let reason = conflicts.isEmpty ? nil : "其他已安装版本也声明此缓存标识，保留。"
                items.append(RelatedCandidate(url: cacheRoot.appendingPathComponent(id), kind: .cache, name: "系统缓存 · " + id,
                    explanation: "当前用户系统缓存目录中的精确应用/包内 helper 标识；退出对应进程后可重建。",
                    restriction: reason, disposition: reason == nil ? .cache : .otherVersion))
            }
        }
        var issues = [String]()
        let base = home.appendingPathComponent("Library/Application Support")
        guard candidateExists(base, issues: &issues) else { return (items, issues) }
        do {
            try FileInspection.validateAncestors(base)
            let children = try FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)
            let family = Self.familyTokens(target.bundleID)
            for url in children {
                let name = Self.tokens(url.lastPathComponent)
                let strong = target.dataNames.contains { Self.tokens($0) == name }
                let exactHint = Self.tokens(target.bundleID.split(separator: ".").dropFirst().joined(separator: " ")) == name
                let familyHint = !family.isEmpty && (name == Array(family.prefix(1)) || name.starts(with: family))
                guard strong || exactHint || familyHint else { continue }
                let owners = peers.filter { peer in
                    peer.dataNames.contains { Self.tokens($0) == name }
                    || Self.tokens(peer.bundleID.split(separator: ".").dropFirst().joined(separator: " ")) == name
                }
                let familyPeers = peers.filter { Self.familyTokens($0.bundleID) == family }
                // A base-name directory can be shared by editions even when each
                // edition declares a different display name. Never assume exclusivity.
                let possiblyShared = !familyPeers.isEmpty && (name == family || name == Array(family.prefix(1)))
                let conflicting = !owners.isEmpty || !sameID.isEmpty || possiblyShared
                let uncertain = !strong || !catalog.issues.isEmpty || catalog.cancelled
                let disposition: DataDisposition = (!owners.isEmpty || !sameID.isEmpty) ? .otherVersion : ((uncertain || possiblyShared) ? .unverified : .retained)
                let protectedOwners = !owners.isEmpty ? owners : (!sameID.isEmpty ? sameID : familyPeers)
                let reason = conflicting ? (possiblyShared && owners.isEmpty ? "同系列版本可能共用，保留：" : "其他已安装版本关联：") + protectedOwners.map { peer in
                    peer.name + (running.contains { $0.bundleIdentifier == peer.bundleID || $0.bundleURL?.standardizedFileURL.path == peer.url.standardizedFileURL.path } ? "（运行中）" : "（已安装）")
                }.joined(separator: "、")
                    : (uncertain ? "名称线索不足以确认独占归属，保留并等待核对。" : "应用支持数据可能包含登录状态、数据库与工作内容，始终保留。")
                items.append(RelatedCandidate(url: url, kind: .personal, name: url.lastPathComponent,
                    explanation: reason, restriction: reason, disposition: disposition))
                let electron = target.isElectron
                if electron {
                    for cache in ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache"] {
                        let child = url.appendingPathComponent(cache)
                        let allowed = !conflicting && !uncertain
                        items.append(RelatedCandidate(url: child, kind: .cache, name: url.lastPathComponent + " / " + cache,
                            explanation: allowed ? "Electron 可重建缓存；清理后可能需要重新下载或编译。支持数据根目录不删除。" : reason,
                            restriction: allowed ? nil : reason, disposition: allowed ? .cache : disposition))
                    }
                }
            }
        } catch { issues.append(error.localizedDescription) }
        var seen = Set<String>()
        items = items.filter { seen.insert($0.url.path).inserted }
        return (items, issues)
    }

    func candidateExists(_ url: URL, issues: inout [String]) -> Bool {
        var info = stat()
        if lstat(url.path, &info) == 0 { return true }
        let code = errno
        if code != ENOENT && code != ENOTDIR {
            issues.append("无法检查路径：" + url.path + " · " + String(cString: strerror(code)))
        }
        return false
    }

    static func tokens(_ value: String) -> [String] {
        value.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    static func familyTokens(_ id: String) -> [String] {
        var values = tokens(id).dropFirst().map { $0 }
        let variants: Set<String> = ["prod", "production", "beta", "dev", "development", "test", "debug", "nightly", "preview", "stable"]
        while let last = values.last, variants.contains(last) { values.removeLast() }
        return values
    }

    /// Read-only reinspection remains possible after the selected bundle is gone.
    public func applicationLeftovers(for identity: ApplicationIdentity, cancellation: ScanCancellation) -> ScanReport {
        var report = ScanReport()
        let inventory = applicationCatalog(cancellation: cancellation)
        let candidates = relatedCandidates(for: identity, catalog: inventory)
        report.issues = inventory.issues + candidates.issues
        for candidate in candidates.items {
            if cancellation.isCancelled { break }
            guard candidateExists(candidate.url, issues: &report.issues) else { continue }
            do {
                report.items.append(try FileInspection.item(url: candidate.url, name: candidate.name, owner: identity.name,
                    kind: candidate.kind, explanation: candidate.explanation, bundleID: identity.bundleID, appURL: identity.url,
                    cancellation: cancellation, restriction: candidate.restriction, disposition: candidate.disposition, appReferenceURL: identity.referenceURL, helperBundleIDs: identity.helperBundleIDs))
            } catch { report.issues.append(error.localizedDescription) }
            report.inspectedLocations += 1
        }
        report.cancelled = cancellation.isCancelled
        return report
    }
}

/// Metadata-only history; these rows never reconstruct an executable cleanup plan.
public struct LeftoverSnapshot: Codable, Sendable, Identifiable {
    public let id: UUID
    public let appName: String
    public let appURL: URL
    public let scannedAt: Date
    public let items: [Entry]
    public let issues: [String]
    public let cancelled: Bool
    public struct Entry: Codable, Sendable {
        public let path: String
        public let bytes: Int64
        public let complete: Bool
        public let disposition: DataDisposition
        public let detail: String
    }
    public init(identity: ApplicationIdentity, report: ScanReport) {
        id = UUID(); appName = identity.name; appURL = identity.url; scannedAt = report.scannedAt
        items = report.items.map { Entry(path: $0.url.path, bytes: $0.measurement.bytes, complete: $0.measurement.complete,
            disposition: $0.disposition ?? ($0.kind.actionable ? .cache : .retained), detail: $0.restriction ?? $0.explanation) }
        issues = report.issues; cancelled = report.cancelled
    }
}

/// Parent totals include nested caches; never add those rows a second time.
public func uniqueItemBytes(_ items: [ScanItem]) -> Int64 {
    let paths = Set(items.map { $0.url.path })
    var seen = Set<String>()
    return items.reduce(0) { result, item in
        guard seen.insert(item.url.path).inserted,
              !paths.contains(where: { item.url.path.hasPrefix($0 + "/") }) else { return result }
        return result + item.measurement.bytes
    }
}
