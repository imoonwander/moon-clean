import Foundation
import CryptoKit

public struct ApplicationIdentity: Sendable {
    public var infoDigest: String? = nil
    public var isElectron: Bool = false
    public var helperBundleIDs: [String] = []
    public var referenceURL: URL? = nil
    public var dataNames: [String] = []
    public var declaredCategory: String? = nil
    public var systemLastUsed: Date? = nil
    public var category: ApplicationCategory { ApplicationCategory(declared: declaredCategory) }
    public let url: URL
    public let name: String
    public let version: String
    public let bundleID: String

    public static func read(_ url: URL) throws -> ApplicationIdentity {
        try FileInspection.validateAncestors(url)
        let info = url.appendingPathComponent("Contents/Info.plist")
        try FileInspection.validateAncestors(info)
        let data = try Data(contentsOf: info)
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String, Scanner.validBundleID(bundleID) else {
            throw InspectionError.disallowed("应用身份未知：\(url.lastPathComponent)")
        }
        let lastUsed = (NSMetadataItem(url: url)?.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date).flatMap { $0 <= Date() ? $0 : nil }
        let names = [plist["CFBundleName"] as? String, plist["CFBundleDisplayName"] as? String,
                     plist["CFBundleExecutable"] as? String, url.deletingPathExtension().lastPathComponent]
            .compactMap { $0 }.filter { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") }
        var helperIDs = Set<String>()
        let frameworks = url.appendingPathComponent("Contents/Frameworks")
        if FileManager.default.fileExists(atPath: frameworks.path) {
            try FileInspection.validateAncestors(frameworks)
            for helper in try FileManager.default.contentsOfDirectory(at: frameworks, includingPropertiesForKeys: nil) where helper.pathExtension == "app" {
                let helperInfo = helper.appendingPathComponent("Contents/Info.plist")
                try FileInspection.validateAncestors(helperInfo)
                let meta = try PropertyListSerialization.propertyList(from: Data(contentsOf: helperInfo), format: nil) as? [String: Any]
                if let id = meta?["CFBundleIdentifier"] as? String, Scanner.validBundleID(id), id.hasPrefix(bundleID + ".") {
                    helperIDs.insert(id)
                }
            }
        }
        return ApplicationIdentity(infoDigest: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), isElectron: FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path), helperBundleIDs: helperIDs.sorted(), dataNames: Array(Set(names)), declaredCategory: plist["LSApplicationCategoryType"] as? String, systemLastUsed: lastUsed, url: url,
            name: (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent,
            version: (plist["CFBundleShortVersionString"] as? String) ?? "未知", bundleID: bundleID)
    }
}
