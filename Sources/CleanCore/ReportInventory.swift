import AppKit
import Foundation

private let tools = [
    ("AI Agent", "Gemini", ".gemini"),
    ("AI Agent", "DeepSeek", ".deepseek"),
    ("AI Agent", "Antigravity", ".antigravity"),
    ("AI Agent", "Codex", ".codex"),
    ("AI Agent", "Hermes", ".hermes"),
    ("AI Agent", "OpenClaw", ".openclaw"),
    ("AI Agent", "Claude", ".claude"),
    ("AI Agent", "Copilot", ".copilot"),
    ("AI Agent", "WorkBuddy", ".workbuddy"),
    ("AI Agent", "Agent Browser", ".agent-browser"),
    ("AI Agent", "Skills Manager", ".skills-manager"),
    ("开发工具", "NVM", ".nvm"),
    ("开发工具", "npm", ".npm"),
    ("开发工具", "pyenv", ".pyenv"),
    ("开发工具", "Bun", ".bun"),
    ("开发工具", "Cargo", ".cargo"),
    ("开发工具", "Rustup", ".rustup"),
    ("开发工具", "Go", "go"),
    ("开发工具", "uv", ".cache/uv"),
    ("开发工具", "pnpm", "Library/pnpm"),
    ("开发工具", "pip", "Library/Caches/pip"),
]

private typealias Fields = [String: Any]

private func entry(_ url: URL, _ bytes: Int64, _ category: String, _ risk: String, _ note: String) -> Fields {
    ["name": url.lastPathComponent, "path": url.path, "size_bytes": bytes,
     "size": formatBytes(bytes), "category": category, "risk": risk, "note": note]
}

private struct FolderStats {
    var bytes: Int64 = 0
    var files = 0, directories = 0, links = 0
    var latest = Date.distantPast
    var ages = ["0-30 days": 0, "31-180 days": 0, "181-365 days": 0, "Over 365 days": 0]
    var extensions: [String: Int] = [:]
    var children: [Fields] = [], largest: [Fields] = []
    var warnings: [String] = []
    var types: [Fields] {
        extensions.sorted { $0.value > $1.value }.prefix(10).map { ["name": $0.key, "count": $0.value] }
    }

    init(_ root: URL, top: Int, tool: Bool = false) throws {
        try FileInspection.validateAncestors(root)
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileAllocatedSizeKey, .contentModificationDateKey]
        var gaps: [String] = []
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
            errorHandler: { url, _ in gaps.append(url.path); return true }) else { throw InspectionError.unreadable(root.path) }
        var totals: [URL: Int64] = [:]
        var direct = root
        var ranked: [(URL, Int64)] = []
        let now = Date()
        for case let url as URL in walk {
            do {
                let info = try url.resourceValues(forKeys: Set(keys))
                if info.isSymbolicLink == true { links += 1; walk.skipDescendants(); continue }
                if walk.level == 1 { direct = url; totals[url] = 0 }
                if info.isDirectory == true { directories += 1; continue }
                guard info.isRegularFile == true else { continue }
                guard let allocated = info.fileAllocatedSize else { gaps.append(url.path); continue }
                let size = Int64(allocated)
                totals[direct, default: 0] += size
                bytes += size
                files += 1
                if let date = info.contentModificationDate {
                    latest = max(latest, date)
                    let days = now.timeIntervalSince(date) / 86400
                    ages[days <= 30 ? "0-30 days" : days <= 180 ? "31-180 days" : days <= 365 ? "181-365 days" : "Over 365 days", default: 0] += 1
                }
                if !url.pathExtension.isEmpty { extensions[url.pathExtension.lowercased(), default: 0] += 1 }
                if ranked.count < top || size > (ranked.last?.1 ?? 0) {
                    ranked.append((url, size))
                    ranked.sort { $0.1 > $1.1 }
                    if ranked.count > top { ranked.removeLast() }
                }
            } catch { gaps.append(url.path); walk.skipDescendants() }
        }
        warnings = gaps
        children = totals.sorted { $0.value > $1.value }.prefix(top).map { url, size in
            let name = url.lastPathComponent.lowercased()
            let kind = ["cache", "caches", "tmp", "_cacache"].contains(name) ? "缓存与临时目录"
                : ["plugins", "skills", "extensions"].contains(name) ? "扩展与技能"
                : ["logs", "log"].contains(name) ? "日志"
                : ["node_modules", "versions", "bin"].contains(name) ? "依赖与运行时" : "工作数据与配置"
            return entry(url, size, tool ? kind : "direct-child", tool ? "keep" : "review", "仅供查看，需核对内容与归属。")
        }
        largest = ranked.map { entry($0.0, $0.1, "large-file", "user-data", "按占用排序，可能与目录统计重叠。") }
    }
}

/// Metadata for display only. No cleanup plans or persisted file identities.
public enum ReportInventory {
    public static func generate(mode: String, target: URL, home: URL, top: Int, redact: Bool, version: String) throws -> Data {
        guard (1...100).contains(top), ["folder","app","applications","tools","full"].contains(mode),
              try target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw InspectionError.disallowed(target.path)
        }
        try FileInspection.validateAncestors(target)
        let fm = FileManager.default
        let titles = ["folder":"文件夹结构体检", "app":"应用体检", "applications":"应用目录体检", "tools":"工具目录体检", "full":"Mac 空间体检"]
        var items: [Fields] = [], warnings: [String] = [], metrics: [[String: String]] = []
        var summary: Fields = ["title": titles[mode]!, "subtitle": "本地只读分析 · 统计范围可能重叠",
            "next_step": "先核对读取遗漏和文件归属，再回到 Moon Clean 重新扫描。"]
        func metric(_ label: String, _ value: String) { metrics.append(["label": label, "value": value]) }
        let scanner = Scanner(home: home)
        if mode == "folder" || mode == "full" {
            let folder = try FolderStats(target, top: top)
            warnings += folder.warnings
            items += folder.children + folder.largest
            summary["total_bytes"] = folder.bytes
            summary["age_distribution"] = folder.ages
            summary["symlinks"] = folder.links
            if !redact { summary["extensions"] = folder.types }
            if mode == "full" {
                let disk = DiskSpace.read(at: home)
                metric("磁盘已用", disk.map { formatBytes($0.total - $0.available) } ?? "—")
                metric("磁盘可用", disk.map { formatBytes($0.available) } ?? "—")
            }
            metric(mode == "full" ? "主目录占用" : "当前占用", (folder.warnings.isEmpty ? "" : "≥ ") + formatBytes(folder.bytes))
            metric("文件数量", String(folder.files))
            metric("目录数量", String(folder.directories))
        }
        if ["app","applications","full"].contains(mode) {
            let root = mode == "full" ? URL(fileURLWithPath: "/Applications") : target
            var urls: [URL] = []
            if mode == "app" {
                guard root.pathExtension.lowercased() == "app" else { throw InspectionError.disallowed(root.path) }
                urls = [root]
            } else if let walk = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsPackageDescendants],
                                              errorHandler: { url, _ in warnings.append(url.path); return true }) {
                for case let url as URL in walk where url.pathExtension.lowercased() == "app" {
                    walk.skipDescendants()
                    urls.append(url)
                }
            } else { warnings.append(root.path) }
            let result = scanner.reportEntries(urls)
            warnings += result.issues
            var body: Int64 = 0
            for app in result.applications {
                guard let main = app.items.first else { continue }
                let bytes = main.measurement.bytes
                body += bytes
                let related = max(0, app.bytes - bytes)
                var row = entry(app.url, bytes, "application", "review", "关联数据另列，归属需复核。")
                row["app_bundle_bytes"] = bytes
                row["app_bundle_size"] = main.sizeLabel
                row["app_total_bytes"] = app.bytes
                row["app_total_size"] = (app.complete ? "" : "≥ ") + formatBytes(app.bytes)
                row["related_bytes"] = related
                row["related_size"] = (app.complete ? "" : "≥ ") + formatBytes(related)
                if !redact {
                    row["name"] = app.name
                    row["version"] = app.version
                    row["bundle_id"] = app.bundleID
                    row["vendor"] = app.bundleID.split(separator: ".").dropFirst().first.map(String.init) ?? "未知"
                    row["store"] = fm.fileExists(atPath: app.url.appendingPathComponent("Contents/_MASReceipt/receipt").path) ? "App Store" : "未知"
                    row["platform"] = Bundle(url: app.url)?.object(forInfoDictionaryKey: "LSRequiresIPhoneOS") as? Bool == true ? "iPhone/iPad" : "Mac"
                    row["running"] = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).contains { $0.bundleURL?.path == app.url.path } ? "yes" : "unknown"
                    row["usage_status"] = "unknown"
                    if let date = app.systemLastUsed {
                        let days = Int(-date.timeIntervalSinceNow / 86400)
                        row["days_since_used"] = days
                        row["last_used"] = ISO8601DateFormatter().string(from: date)
                        row["usage_status"] = days >= 180 ? "unused" : "used"
                    }
                    row["related_items"] = app.items.dropFirst().map { item in
                        entry(item.url, item.measurement.bytes, item.kind.label, item.canSelect ? "review" : "keep", item.explanation)
                    }
                }
                items.append(row)
            }
            metric("应用数量", String(result.applications.count))
            metric("应用占用", (warnings.isEmpty ? "" : "≥ ") + formatBytes(body))
            if mode != "full" { summary["total_bytes"] = body }
        }
        if mode == "tools" || mode == "full" {
            var ai: Int64 = 0, dev: Int64 = 0, count = 0
            for (group, name, relative) in tools {
                let url = target.appendingPathComponent(relative)
                guard fm.fileExists(atPath: url.path) else { continue }
                do {
                    let folder = try FolderStats(url, top: top, tool: true)
                    warnings += folder.warnings
                    count += 1
                    if group == "AI Agent" { ai += folder.bytes } else { dev += folder.bytes }
                    var row = entry(url, folder.bytes, "tool-directory", "keep", "工具目录只做统计。")
                    row["tool_group"] = group
                    row["name"] = name
                    row["file_count"] = folder.files
                    row["directory_count"] = folder.directories
                    if !redact {
                        row["children"] = folder.children
                        row["largest_files"] = folder.largest
                        row["extensions"] = folder.types
                        if folder.latest != .distantPast { row["latest_modified"] = ISO8601DateFormatter().string(from: folder.latest) }
                    }
                    items.append(row)
                } catch { warnings.append(error.localizedDescription) }
            }
            metric("识别目录", String(count))
            metric("AI Agent", formatBytes(ai))
            metric("开发工具", formatBytes(dev))
            if mode == "tools" { summary["total_bytes"] = ai + dev }
        }
        if mode == "full" {
            var ready: Int64 = 0, quit: Int64 = 0
            for (path, needsQuit) in [(".cache/uv",false),(".npm/_cacache",false),("Library/pnpm/store",false),("Library/Caches/pip",false),("Library/Caches/Google/Chrome",true)] {
                let url = target.appendingPathComponent(path)
                guard fm.fileExists(atPath: url.path) else { continue }
                do {
                    let m = try FileInspection.measure(url, cancellation: ScanCancellation())
                    guard m.complete else { warnings.append(url.path); continue }
                    var row = entry(url, m.bytes, "cache", "rebuildable", "请先退出相关任务，核实重建成本。")
                    row["source"] = "清理建议"
                    row["condition"] = needsQuit ? "quit-first" : "ready"
                    items.append(row)
                    if needsQuit { quit += m.bytes } else { ready += m.bytes }
                } catch { warnings.append(error.localizedDescription) }
            }
            summary["cleanup"] = ["candidate_bytes": ready + quit, "ready_bytes": ready, "quit_first_bytes": quit, "note": "当前占用可能包含在用数据，不能视为可释放空间。"] as Fields
        }
        metric("扫描遗漏", String(warnings.count))
        summary["metrics"] = metrics
        summary["scope"] = ["已扫描：" + titles[mode]!, "跳过符号链接，未读取个人文档正文。", "用量仅表示本次测量，目录与文件不可相加。"]
        if redact {
            for index in items.indices {
                items[index]["name"] = String(format: "item-%02d", index + 1)
                items[index]["path"] = "<redacted>"
            }
        }
        let report: Fields = ["schema_version": 1, "mode": mode, "skill_version": version, "redacted": redact,
            "generated_at": ISO8601DateFormatter().string(from: Date()), "target": redact ? "<redacted>" : target.path,
            "summary": summary, "items": items, "omission_count": warnings.count,
            "warnings": redact && !warnings.isEmpty ? ["部分位置无法读取，路径已隐藏。"] : warnings,
            "safety": "本地只读报告 · 不执行删除。占用不等于可释放空间。"]
        return try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
    }
}
