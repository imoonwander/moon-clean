import Darwin
import Foundation

public enum UserCacheRoot {
    public static func current() -> URL? {
        let length = confstr(_CS_DARWIN_USER_CACHE_DIR, nil, 0)
        guard length > 1, length < 16384 else { return nil }
        var buffer = [CChar](repeating: 0, count: length)
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, length) > 0,
              let resolved = realpath(buffer, nil) else { return nil }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }
}

/// References the canonical local receipt, not a persisted executable file list.
public struct UninstalledApplicationContext: Sendable, Equatable {
    public let sessionID: UUID
    public let recordID: UUID
    public init(sessionID: UUID, recordID: UUID) { self.sessionID = sessionID; self.recordID = recordID }
}

public struct LeftoverCleanupReview: Identifiable, Sendable {
    public let id: UUID
    public let context: UninstalledApplicationContext
    public let appName: String
    public let report: ScanReport
    public init(context: UninstalledApplicationContext, identity: ApplicationIdentity, report: ScanReport) {
        id = UUID(); self.context = context; appName = identity.name; self.report = report
    }
}

extension ApplicationIdentity {
    func referringToOriginal(_ original: URL, proofURL: URL) -> ApplicationIdentity {
        let originalName = original.deletingPathExtension().lastPathComponent
        let referenceName = url.deletingPathExtension().lastPathComponent
        let names = dataNames.filter { originalName == referenceName || $0 != referenceName } + [originalName]
        return ApplicationIdentity(infoDigest: infoDigest, isElectron: isElectron, helperBundleIDs: helperBundleIDs, referenceURL: proofURL,
            dataNames: Array(Set(names)), declaredCategory: declaredCategory, systemLastUsed: systemLastUsed,
            url: original, name: name, version: version, bundleID: bundleID)
    }
}

/// Identity proof is stable across Finder/Spotlight xattr updates after a move.
/// Executable cache items still use full, strict FileInspection fingerprints.
public struct ArchivedApplicationProof: Codable, Sendable {
    public let infoDigest: String
    public let bundleID: String
    public let helperBundleIDs: [String]
    public let dataNames: [String]
    public let isElectron: Bool
    init(_ identity: ApplicationIdentity) throws {
        guard let digest = identity.infoDigest else { throw InspectionError.unreadable("应用身份摘要缺失") }
        infoDigest = digest; bundleID = identity.bundleID; helperBundleIDs = identity.helperBundleIDs
        dataNames = identity.dataNames; isElectron = identity.isElectron
    }
    func matches(_ identity: ApplicationIdentity) -> Bool {
        identity.infoDigest == infoDigest && identity.bundleID == bundleID
            && Set(identity.helperBundleIDs) == Set(helperBundleIDs)
            && Set(identity.dataNames) == Set(dataNames) && identity.isElectron == isElectron
    }
}
