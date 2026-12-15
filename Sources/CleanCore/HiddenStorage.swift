import Darwin
import Foundation

extension Scanner {
    /// Metadata only. Hidden tool roots may contain credentials and user work, so every result is read-only.
    public func hiddenStorage(in directory: URL, cancellation: ScanCancellation,
                              progress: ScanProgressHandler? = nil) -> ScanReport {
        var report = ScanReport()
        do {
            try FileInspection.validateAncestors(directory)
            let isHome = directory.standardizedFileURL == home.standardizedFileURL
            guard directory.path == home.path || directory.path.hasPrefix(home.path + "/.") else {
                report.issues.append("请选择用户目录下的隐藏文件夹。")
                return report
            }
            let children = try FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.isUbiquitousItemKey, .isPackageKey])
            for url in children.sorted(by: { $0.path < $1.path }) {
                if cancellation.isCancelled { break }
                if isHome && (!url.lastPathComponent.hasPrefix(".") || url.lastPathComponent == ".Trash") { continue }
                do {
                    let stamp = try FileInspection.stamp(url)
                    let isDirectory = stamp.mode & UInt32(S_IFMT) == UInt32(S_IFDIR)
                    if isHome && !isDirectory { continue }
                    let values = try url.resourceValues(forKeys: [.isUbiquitousItemKey, .isPackageKey])
                    if values.isUbiquitousItem == true || values.isPackage == true {
                        report.issues.append("跳过云端项目或应用包：\(url.path)"); continue
                    }
                    let snapshot = report
                    let item = try FileInspection.item(url: url, name: url.lastPathComponent,
                        owner: "隐藏文件夹", kind: .largeFile,
                        explanation: "目录占用包含内部文件；隐藏目录可能保存模型、配置、凭据和工作内容。",
                        cancellation: cancellation, restriction: "隐藏目录及其内容受保护，仅供查看。",
                        entryProgress: { count in
                            progress?(ScanProgress(current: url.lastPathComponent, completed: snapshot.inspectedLocations,
                                total: nil, entriesChecked: count, partialReport: snapshot))
                        })
                    report.items.append(item)
                } catch { report.issues.append(error.localizedDescription) }
                report.inspectedLocations += 1
                progress?(ScanProgress(current: url.lastPathComponent, completed: report.inspectedLocations,
                    total: nil, partialReport: report))
            }
        } catch { report.issues.append(error.localizedDescription) }
        report.cancelled = cancellation.isCancelled
        report.items.sort { $0.measurement.bytes > $1.measurement.bytes }
        return report
    }
}
