import Foundation

public final class Scanner: Sendable {
    public let home: URL
    public let applicationsDirectories: [URL]
    public let userCacheDirectory: URL?
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, applicationsDirectories: [URL]? = nil, userCacheDirectory: URL? = nil) {
        self.home = home
        self.userCacheDirectory = userCacheDirectory ?? (home.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path ? UserCacheRoot.current() : nil)
        self.applicationsDirectories = applicationsDirectories ?? [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
    }

    private func catalog(cancellation: ScanCancellation) -> (apps: [ApplicationIdentity], issues: [String]) {
        var apps: [ApplicationIdentity] = []
        var issues: [String] = []
        let fm = FileManager.default
        for directory in applicationsDirectories {
            guard fm.fileExists(atPath: directory.path) else { continue }
            do {
                try FileInspection.validateAncestors(directory)
                let children = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                for url in children.filter({ $0.pathExtension == "app" }).sorted(by: { $0.path < $1.path }) {
                    if cancellation.isCancelled { return (apps, issues) }
                    do { apps.append(try ApplicationIdentity.read(url)) }
                    catch { issues.append(error.localizedDescription) }
                }
            } catch { issues.append(error.localizedDescription) }
        }
        return (apps, issues)
    }

    public func applicationCatalog(cancellation: ScanCancellation) -> ApplicationCatalog {
        let result = catalog(cancellation: cancellation)
        return ApplicationCatalog(applications: result.apps, issues: result.issues, scannedAt: Date(), cancelled: cancellation.isCancelled)
    }

    private func inspect(url: URL, name: String, owner: String, kind: ItemKind, explanation: String,
                         identity: ApplicationIdentity? = nil, cancellation: ScanCancellation,
                         restriction: String? = nil, disposition: DataDisposition? = nil, report: ScanReport, completed: Int, total: Int?,
                         progress: ScanProgressHandler?) throws -> ScanItem {
        progress?(ScanProgress(current: owner + " · " + name, completed: completed, total: total, partialReport: report))
        return try FileInspection.item(url: url, name: name, owner: owner, kind: kind, explanation: explanation,
            bundleID: identity?.bundleID, appURL: identity?.url, cancellation: cancellation, restriction: restriction, disposition: disposition, appReferenceURL: identity?.referenceURL, helperBundleIDs: identity?.helperBundleIDs,
            entryProgress: { entries in
                progress?(ScanProgress(current: owner + " · " + name, completed: completed, total: total,
                    entriesChecked: entries, partialReport: report))
            })
    }

    public func applications(cancellation: ScanCancellation, includeRelated: Bool = true,
                             progress: ScanProgressHandler? = nil) -> ScanReport {
        inspectApplications(catalog(cancellation: cancellation), cancellation: cancellation, includeRelated: includeRelated, progress: progress)
    }

    /// A drop only authorizes inspection of one direct installed app, never arbitrary folders.
    public func droppedApplication(_ urls: [URL]) throws -> ApplicationIdentity {
        guard urls.count == 1, let url = urls.first, url.isFileURL,
              url.pathExtension == "app",
              applicationsDirectories.contains(where: { $0.standardizedFileURL.path == url.deletingLastPathComponent().standardizedFileURL.path }) else {
            throw InspectionError.disallowed("请拖入 /Applications 或用户 Applications 内的单个应用；不接受文件夹、快捷方式或磁盘映像中的应用。")
        }
        let identity = try ApplicationIdentity.read(url)
        guard !identity.bundleID.hasPrefix("com.apple."), !isMoonCleanBundle(identity.bundleID) else {
            throw InspectionError.disallowed("系统应用和 Moon Clean 自身不能通过拖拽卸载。")
        }
        return identity
    }

    public func application(at url: URL, cancellation: ScanCancellation, progress: ScanProgressHandler? = nil) -> ScanReport {
        do {
            return inspectApplications(([try droppedApplication([url])], []), cancellation: cancellation, includeRelated: true, progress: progress)
        } catch {
            var report = ScanReport(); report.issues = [error.localizedDescription]; return report
        }
    }

    /// Accept arbitrary app locations for read-only reporting only. Never return a cleanup plan.
    func reportEntries(_ urls: [URL]) -> ScanReport {
        var identities: [ApplicationIdentity] = []
        var issues: [String] = []
        for url in urls {
            do { identities.append(try ApplicationIdentity.read(url)) }
            catch { issues.append(error.localizedDescription) }
        }
        return inspectApplications((identities, issues), cancellation: ScanCancellation(), includeRelated: true, progress: nil)
    }

    private func inspectApplications(_ inventory: (apps: [ApplicationIdentity], issues: [String]), cancellation: ScanCancellation,
                                     includeRelated: Bool, progress: ScanProgressHandler?) -> ScanReport {
        var report = ScanReport(); report.issues = inventory.issues
        let ownership = applicationCatalog(cancellation: cancellation)
        report.issues = Array(Set(report.issues + ownership.issues)).sorted()
        for identity in inventory.apps {
            if cancellation.isCancelled { break }
            do {
                let issuesBefore = report.issues.count
                let main = try inspect(url: identity.url, name: identity.url.lastPathComponent, owner: identity.name,
                    kind: .application, explanation: "仅移除应用本体，个人数据默认保留。", identity: identity,
                    cancellation: cancellation, report: report, completed: report.applications.count,
                    total: inventory.apps.count, progress: progress)
                var items = [main]
                if includeRelated {
                    let related = relatedCandidates(for: identity, catalog: ownership)
                    report.issues += related.issues
                    for candidate in related.items {
                        if cancellation.isCancelled { break }
                        guard candidateExists(candidate.url, issues: &report.issues) else { continue }
                        do {
                            items.append(try inspect(url: candidate.url, name: candidate.name, owner: identity.name, kind: candidate.kind,
                                explanation: candidate.explanation, identity: identity, cancellation: cancellation,
                                restriction: candidate.restriction, disposition: candidate.disposition,
                                report: report, completed: report.applications.count, total: inventory.apps.count, progress: progress))
                        } catch { report.issues.append(error.localizedDescription) }
                    }
                }
                report.applications.append(ApplicationEntry(declaredCategory: identity.declaredCategory, systemLastUsed: identity.systemLastUsed,
                    url: identity.url, name: identity.name, version: identity.version,
                    bundleID: identity.bundleID, items: items, hasOmissions: report.issues.count > issuesBefore))
                report.items += items
            } catch { report.issues.append(error.localizedDescription) }
            report.inspectedLocations += 1
            progress?(ScanProgress(current: identity.name, completed: report.inspectedLocations,
                total: inventory.apps.count, partialReport: report))
        }
        report.applications.sort { $0.bytes > $1.bytes }
        report.cancelled = cancellation.isCancelled
        return report
    }

    public static func validBundleID(_ value: String) -> Bool {
        value.contains(".") && !value.contains("..") && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }
    }
    public static func relatedPaths(bundleID: String) -> [(String, ItemKind, String)] {
        guard validBundleID(bundleID) else { return [] }
        return [
            ("Library/Caches/\(bundleID)", .cache, "此应用的缓存，可能包含离线资源。先查看内容并退出应用，处理后可能需要重新下载。"),
            ("Library/Logs/\(bundleID)", .log, "此应用的诊断日志。处理后将不再保留对应记录。"),
            ("Library/Preferences/\(bundleID).plist", .personal, "可能含个人偏好，仅查看。"),
            ("Library/Application Support/\(bundleID)", .personal, "可能含工作内容，仅查看。"),
            ("Library/Containers/\(bundleID)", .personal, "应用容器可能含个人数据，仅查看。"),
            ("Library/Saved Application State/\(bundleID).savedState", .personal, "窗口恢复状态可能包含未保存内容，保留。"),
            ("Library/HTTPStorages/\(bundleID)", .personal, "网络存储可能包含登录状态，保留。"),
            ("Library/WebKit/\(bundleID)", .personal, "网页存储可能包含用户数据，保留。")
        ]
    }
    public static let cleanupRules: [(String, String, ItemKind)] = [
        ("Library/Caches/com.figma.Desktop", "Figma", .cache),
        ("Library/Caches/com.bohemiancoding.sketch3", "Sketch", .cache),
        ("Library/Caches/com.tinyspeck.slackmacgap", "Slack", .cache),
        ("Library/Caches/notion.id", "Notion", .cache),
        ("Library/Caches/us.zoom.xos", "Zoom", .cache)
    ]
    public static let aiRules: [(String, String, ItemKind, String)] = [
        (".codex/tmp", "Codex", .cache, "临时目录可能被正在运行的任务使用；退出 Codex 后再处理。"),
        (".codex/log", "Codex", .log, "运行诊断日志，不包括会话历史；退出 Codex 后再处理。"),
        (".codex/sessions", "Codex", .personal, "对话与工作历史，仅查看。"),
        (".codex/archived_sessions", "Codex", .personal, "归档会话仍是工作内容，仅查看。"),
        (".codex/generated_images", "Codex", .personal, "生成的图片属于工作内容，仅查看。"),
        (".claude/debug", "Claude Code", .log, "调试日志；退出相关终端任务后再处理。"),
        (".claude/projects", "Claude Code", .personal, "项目会话与历史，仅查看。"),
        (".claude/settings.json", "Claude Code", .personal, "仅统计文件元数据，不读取配置正文。")
    ]

    public func cleanup(cancellation: ScanCancellation, progress: ScanProgressHandler? = nil) -> ScanReport {
        let inventory = catalog(cancellation: cancellation)
        var report = ScanReport(); report.issues = inventory.issues
        // Exact bundle-ID relation only; no Application Support, container or browser-profile guesses.
        var candidates: [(URL, String, ItemKind, String, ApplicationIdentity?, String?, DataDisposition?)] = []
        let ownership = ApplicationCatalog(applications: inventory.apps, issues: inventory.issues, scannedAt: Date(), cancelled: cancellation.isCancelled)
        for app in inventory.apps where !app.bundleID.hasPrefix("com.apple.") && !isMoonCleanBundle(app.bundleID) {
            let related = relatedCandidates(for: app, catalog: ownership)
            report.issues += related.issues
            for candidate in related.items where candidate.kind == .cache || candidate.kind == .log {
                candidates.append((candidate.url, app.name, candidate.kind, candidate.explanation, app, candidate.restriction, candidate.disposition))
            }
        }
        for (path, owner, kind) in Self.cleanupRules {
            candidates.append((home.appendingPathComponent(path), owner, kind,
                "已知缓存路径，可能含离线资源。请查看内容并退出相关应用，处理后可能需要重新下载。", nil, nil, .cache))
        }
        var visited = Set<String>()
        let unique = candidates.filter { visited.insert($0.0.path).inserted }
        for (url, owner, kind, explanation, identity, restriction, disposition) in unique {
            if cancellation.isCancelled { break }
            if candidateExists(url, issues: &report.issues) {
                do {
                    report.items.append(try inspect(url: url, name: kind.label, owner: owner, kind: kind, explanation: explanation,
                        identity: identity, cancellation: cancellation, restriction: restriction, disposition: disposition, report: report, completed: report.inspectedLocations,
                        total: nil, progress: progress))
                } catch { report.issues.append(error.localizedDescription) }
            }
            report.inspectedLocations += 1
        }
        let prefix = report
        let ai = ai(cancellation: cancellation, progress: { update in
            var merged = prefix
            merged.items += update.partialReport.items; merged.issues += update.partialReport.issues
            merged.inspectedLocations += update.partialReport.inspectedLocations
            progress?(ScanProgress(current: update.current, completed: merged.inspectedLocations, total: nil,
                entriesChecked: update.entriesChecked, partialReport: merged))
        })
        report.items += ai.items; report.issues += ai.issues
        report.inspectedLocations += ai.inspectedLocations
        report.cancelled = cancellation.isCancelled
        progress?(ScanProgress(current: report.cancelled ? "扫描已停止" : "扫描完成", completed: report.inspectedLocations,
            total: report.inspectedLocations, partialReport: report))
        return report
    }

    public func ai(cancellation: ScanCancellation, progress: ScanProgressHandler? = nil) -> ScanReport {
        var report = ScanReport()
        let names = ["tmp": "临时文件", "log": "运行日志", "sessions": "对话与历史", "archived_sessions": "归档会话",
                     "generated_images": "生成图片", "debug": "调试日志", "projects": "项目会话", "settings.json": "设置"]
        for (path, owner, kind, explanation) in Self.aiRules {
            if cancellation.isCancelled { break }
            let url = home.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path) {
                do {
                    report.items.append(try inspect(url: url, name: names[url.lastPathComponent] ?? url.lastPathComponent,
                        owner: owner, kind: kind, explanation: explanation, cancellation: cancellation,
                        report: report, completed: report.inspectedLocations, total: Self.aiRules.count, progress: progress))
                } catch { report.issues.append(error.localizedDescription) }
            }
            report.inspectedLocations += 1
            progress?(ScanProgress(current: owner, completed: report.inspectedLocations, total: Self.aiRules.count, partialReport: report))
        }
        report.cancelled = cancellation.isCancelled
        return report
    }

    public func largeFiles(in directory: URL, cancellation: ScanCancellation, minimumBytes: Int64 = 100_000_000,
                           progress: ScanProgressHandler? = nil) -> ScanReport {
        var report = ScanReport()
        do { try FileInspection.validateAncestors(directory) }
        catch { report.issues.append(error.localizedDescription); return report }
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: [.isPackageKey, .isUbiquitousItemKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { url, _ in
                report.issues.append("无法读取 \(url.path)"); return true
            }) else { report.issues.append("无法扫描所选文件夹"); return report }
        while let url = enumerator.nextObject() as? URL {
            if cancellation.isCancelled { break }
            report.inspectedLocations += 1
            do {
                let stamp = try FileInspection.stamp(url)
                if stamp.mode & UInt32(S_IFMT) == UInt32(S_IFREG), stamp.size >= minimumBytes {
                    let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey])
                    if values?.isUbiquitousItem != true {
                        let restriction = CleanupPolicy.largeFileRestriction(url, scope: directory, home: home)
                        report.items.append(try FileInspection.item(url: url, name: url.lastPathComponent, owner: "所选目录",
                            kind: .largeFile, explanation: "体积大不代表可以删除，请先预览并确认用途。", cancellation: cancellation, restriction: restriction))
                    }
                }
            } catch { report.issues.append(error.localizedDescription) }
            if report.inspectedLocations % 256 == 0 {
                progress?(ScanProgress(current: "所选文件夹", completed: report.inspectedLocations, total: nil, partialReport: report))
            }
        }
        report.items.sort { $0.measurement.bytes > $1.measurement.bytes }
        report.cancelled = cancellation.isCancelled
        progress?(ScanProgress(current: "文件统计完成", completed: report.inspectedLocations, total: nil, partialReport: report))
        return report
    }
}
