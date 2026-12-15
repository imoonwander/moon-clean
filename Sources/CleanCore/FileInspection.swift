import Darwin
import Foundation

public enum InspectionError: Error, LocalizedError {
    case unreadable(String), symbolicLink(String), changed(String), disallowed(String), journal(String)
    public var errorDescription: String? {
        switch self {
        case .unreadable(let path): "无法完整读取：\(path)"
        case .symbolicLink(let path): "跳过符号链接路径：\(path)"
        case .changed(let path): "扫描后内容发生变化，请重新扫描：\(path)"
        case .disallowed(let path): "不在允许处理的范围：\(path)"
        case .journal(let detail): "操作记录写入失败，部分文件可能已经移动。请先核对原位置与废纸篓，再重新扫描。\(detail)"
        }
    }
}

public enum FileInspection {
    public static func stamp(_ url: URL) throws -> FileStamp {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw InspectionError.unreadable(url.path) }
        guard info.st_mode & S_IFMT != S_IFLNK else { throw InspectionError.symbolicLink(url.path) }
        return FileStamp(device: UInt64(info.st_dev), inode: UInt64(info.st_ino), mode: UInt32(info.st_mode),
                         size: info.st_size, modified: Int64(info.st_mtimespec.tv_sec),
                         modifiedNanos: Int64(info.st_mtimespec.tv_nsec), changed: Int64(info.st_ctimespec.tv_sec),
                         changedNanos: Int64(info.st_ctimespec.tv_nsec))
    }

    /// Reject symlinks in ancestors too: an exact-looking cache path must not escape to another location.
    public static func validateAncestors(_ url: URL) throws {
        var current = url
        while current.path != "/" {
            _ = try stamp(current)
            current.deleteLastPathComponent()
        }
    }

    public static func measure(_ url: URL, cancellation: ScanCancellation,
                               entryProgress: (@Sendable (Int) -> Void)? = nil) throws -> Measurement {
        try validateAncestors(url)
        let fm = FileManager.default
        let rootStamp = try stamp(url)
        var result = Measurement(bytes: 0, count: 0, fingerprint: 14_695_981_039_346_656_037, complete: true)
        var seen = Set<String>()
        func include(_ file: URL) {
            if cancellation.isCancelled { result.complete = false; return }
            do {
                let value = try stamp(file)
                // Fingerprint every path; count allocated blocks once per inode within this tree.
                let record = "\(file.path)|\(value.device)|\(value.inode)|\(value.mode)|\(value.size)|\(value.modified)|\(value.modifiedNanos)|\(value.changed)|\(value.changedNanos)"
                var hash: UInt64 = 14_695_981_039_346_656_037
                for byte in record.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
                result.fingerprint = result.fingerprint &+ hash
                result.count += 1
                if result.count % 512 == 0 { entryProgress?(result.count) }
                let key = "\(value.device):\(value.inode)"
                if seen.insert(key).inserted {
                    var info = stat()
                    if lstat(file.path, &info) == 0 { result.bytes += Int64(info.st_blocks) * 512 }
                    else { result.complete = false }
                }
            } catch InspectionError.symbolicLink {
                // Link objects are intentionally excluded, never traversed or counted as their target.
            } catch { result.complete = false }
        }
        include(url)
        if rootStamp.mode & UInt32(S_IFMT) == UInt32(S_IFDIR) {
            guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: nil,
                options: [], errorHandler: { _, _ in result.complete = false; return true }) else {
                throw InspectionError.unreadable(url.path)
            }
            while let child = enumerator.nextObject() as? URL {
                if cancellation.isCancelled { result.complete = false; break }
                var info = stat()
                if lstat(child.path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK {
                    // Foundation does not descend into symbolic links. Calling skipDescendants
                    // here can skip a real sibling directory (notably framework Versions).
                    continue
                }
                include(child)
            }
        }
        // A changing root cannot produce a usable deletion snapshot.
        if (try? stamp(url)) != rootStamp { result.complete = false }
        entryProgress?(result.count)
        return result
    }

    public static func item(url: URL, name: String, owner: String, kind: ItemKind, explanation: String,
                            bundleID: String? = nil, appURL: URL? = nil,
                            cancellation: ScanCancellation, restriction: String? = nil, disposition: DataDisposition? = nil, appReferenceURL: URL? = nil, helperBundleIDs: [String]? = nil,
                            entryProgress: (@Sendable (Int) -> Void)? = nil) throws -> ScanItem {
        let before = try stamp(url)
        let measurement = try measure(url, cancellation: cancellation, entryProgress: entryProgress)
        guard try stamp(url) == before else { throw InspectionError.changed(url.path) }
        return ScanItem(url: url, name: name, owner: owner, kind: kind, explanation: explanation,
                        stamp: before, measurement: measurement, bundleID: bundleID, appURL: appURL, restriction: restriction, disposition: disposition, appReferenceURL: appReferenceURL, helperBundleIDs: helperBundleIDs)
    }
}
