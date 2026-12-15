import AppKit
import Foundation

/// Shared by confirmation and execution. Display-name substrings are not identities.
public enum RunningApplicationGuard {
    struct Application: Sendable {
        let bundleID: String?
        let url: URL?
        let name: String?
    }

    public static func blockingReason(for items: [ScanItem]) -> String? {
        let candidates = items.filter { $0.kind != .largeFile && $0.kind != .personal }
        guard !candidates.isEmpty else { return nil }
        let apps = NSWorkspace.shared.runningApplications.map {
            Application(bundleID: $0.bundleIdentifier, url: $0.bundleURL, name: $0.localizedName)
        }
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "comm="]
        let output = Pipe(); process.standardOutput = output; process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "无法检查运行进程，请稍后重试；尚未移除文件。" }
        let data = output.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        guard process.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else {
            return "无法检查运行进程，请稍后重试；尚未移除文件。"
        }
        let paths = text.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
        for item in candidates {
            if let match = match(item, applications: apps, processPaths: paths) {
                return "请先退出相关应用或任务：\(match)"
            }
        }
        return nil
    }

    static func match(_ item: ScanItem, applications: [Application], processPaths: [String]) -> String? {
        let appURL = item.appURL ?? (item.kind == .application ? item.url : nil)
        let roots = [appURL, item.appReferenceURL].compactMap { $0 }
        let ids = Set(([item.bundleID].compactMap { $0 }) + (item.helperBundleIDs ?? []))
        if let app = applications.first(where: { app in
            if let id = app.bundleID, ids.contains(id) { return true }
            if let running = app.url, roots.contains(where: { $0.standardizedFileURL.path == running.standardizedFileURL.path }) { return true }
            // Rules without installation metadata still use exact names, never substrings.
            return appURL == nil && item.bundleID == nil && app.name?.caseInsensitiveCompare(item.owner) == .orderedSame
        }) { return app.url?.path ?? app.name ?? item.owner }
        if !roots.isEmpty {
            let standardized = Set(roots.map { $0.standardizedFileURL.path })
            let resolved = Set(roots.map { $0.standardizedFileURL.resolvingSymlinksInPath().path })
            return processPaths.first { path in
                guard path.hasPrefix("/") else { return false }
                let url = URL(fileURLWithPath: path).standardizedFileURL
                if standardized.contains(where: { url.path == $0 || url.path.hasPrefix($0 + "/") }) { return true }
                // Bound work by component count, even for unusual process names or root aliases.
                // Resolve each enclosing bundle separately, including nested helpers.
                let parts = url.pathComponents
                for index in parts.indices where parts[index].hasSuffix(".app") {
                    let ancestor = URL(fileURLWithPath: NSString.path(withComponents: Array(parts[...index])))
                    if resolved.contains(ancestor.resolvingSymlinksInPath().path) { return true }
                }
                return false
            }
        }
        let names: Set<String> = item.owner == "Claude Code" ? ["claude", "claude-code"] : [item.owner.lowercased()]
        return processPaths.first { names.contains(URL(fileURLWithPath: $0).lastPathComponent.lowercased()) }
    }
}
