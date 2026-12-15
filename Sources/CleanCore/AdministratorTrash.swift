import Foundation

public struct TrashMoveError: LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Moves a root-owned app bundle to the user's Trash after one administrator password prompt.
/// Caches, logs and ordinary files never use this path.
public enum AdministratorTrash {
    public static func requiresAdministrator(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return info.st_uid == 0
    }

    public static func move(_ url: URL, allowedParents: [URL], home: URL,
                            owner: ((URL) -> uid_t)? = nil,
                            ordinary: ((URL) throws -> URL)? = nil,
                            runner: ((String) throws -> Void)? = nil) throws -> URL {
        let ownerID = owner?(url) ?? currentOwner(url)
        guard ownerID == 0 else { return try (ordinary ?? ordinaryTrash)(url) }
        guard isDirectApp(url, allowedParents: allowedParents) else {
            throw TrashMoveError("这个应用不能通过管理员授权移动。")
        }
        let identity = try bundleIdentity(url)
        guard !identity.hasPrefix("com.apple."), !isMoonCleanBundle(identity) else {
            throw TrashMoveError("这个应用不能通过管理员授权移动。")
        }
        let trash = home.appendingPathComponent(".Trash")
        if !FileManager.default.fileExists(atPath: trash.path) {
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        }
        try FileInspection.validateAncestors(trash)
        let destination = uniqueDestination(for: url, in: trash)
        let command = shellCommand(source: url, destination: destination, uid: getuid(), gid: getgid())
        do {
            try (runner ?? runAdministratorScript)(command)
        } catch let error as TrashMoveError {
            throw error
        } catch {
            throw TrashMoveError("管理员授权失败，应用未移动。")
        }
        var sourceInfo = stat()
        var destinationInfo = stat()
        guard lstat(url.path, &sourceInfo) != 0, lstat(destination.path, &destinationInfo) == 0,
              destinationInfo.st_mode & S_IFMT != S_IFLNK,
              destination.deletingLastPathComponent().standardizedFileURL.path == trash.standardizedFileURL.path else {
            throw TrashMoveError("管理员授权失败，应用未移动。")
        }
        return destination
    }

    static func shellQuote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func shellCommand(source: URL, destination: URL, uid: uid_t, gid: gid_t) -> String {
        let owner = "\(uid):\(gid)"
        precondition(owner.allSatisfy { $0.isNumber || $0 == ":" })
        let src = shellQuote(source.path)
        let dest = shellQuote(destination.path)
        return "if [ -L \(src) ] || [ ! -d \(src) ]; then exit 3; fi; if [ -e \(dest) ] || [ -L \(dest) ]; then exit 4; fi; /bin/mv -- \(src) \(dest) && /usr/sbin/chown -R \(owner) \(dest)"
    }

    private static func currentOwner(_ url: URL) -> uid_t {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return uid_t.max }
        return info.st_uid
    }

    private static func isDirectApp(_ url: URL, allowedParents: [URL]) -> Bool {
        guard url.pathExtension == "app", !url.path.contains("\n"), !url.path.contains("\0") else { return false }
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { return false }
        let parent = url.deletingLastPathComponent().standardizedFileURL.path
        return allowedParents.contains { $0.standardizedFileURL.path == parent }
    }

    private static func bundleIdentity(_ url: URL) throws -> String {
        let info = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: info),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let identifier = plist["CFBundleIdentifier"] as? String, Scanner.validBundleID(identifier) else {
            throw TrashMoveError("应用身份未知，未请求管理员授权。")
        }
        return identifier
    }

    private static func uniqueDestination(for source: URL, in trash: URL) -> URL {
        let direct = trash.appendingPathComponent(source.lastPathComponent)
        if !FileManager.default.fileExists(atPath: direct.path) { return direct }
        let stem = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        for number in 2...100 {
            let name = ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)"
            let candidate = trash.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return trash.appendingPathComponent(UUID().uuidString + ".app")
    }

    private static func ordinaryTrash(_ url: URL) throws -> URL {
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        guard let result else { throw InspectionError.unreadable("废纸篓未返回目标位置") }
        return result as URL
    }

    private static func runAdministratorScript(_ command: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        let script = """
        on run argv
          do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges
        end run
        """
        process.arguments = ["-e", script, command, tr("Moon Clean 需要开机密码，才能把这个应用移入废纸篓。")]
        let errorPipe = Pipe()
        process.standardOutput = Pipe()
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus != 0 else { return }
        let errorText = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if errorText.contains("-128") || errorText.localizedCaseInsensitiveContains("User canceled") {
            throw TrashMoveError("已取消管理员授权，应用未移动。")
        }
        throw TrashMoveError("管理员授权失败，应用未移动。")
    }
}
