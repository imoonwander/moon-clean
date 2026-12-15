import AppKit
import CleanCore
import SwiftUI

enum ReportScope: String, CaseIterable {
    case folder, app, applications, tools, full

    var label: String {
        switch self {
        case .folder: tr("文件夹")
        case .app: tr("单个应用")
        case .applications: tr("应用清单")
        case .tools: tr("开发与 AI 工具")
        case .full: tr("综合体检")
        }
    }
    var icon: String {
        switch self {
        case .folder: "folder"
        case .app: "app"
        case .applications: "square.grid.2x2"
        case .tools: "terminal"
        case .full: "internaldrive"
        }
    }
    var detail: String {
        switch self {
        case .folder: tr("直属目录、大文件、类型和文件年龄")
        case .app: tr("应用本体、运行状态和关联数据")
        case .applications: tr("检查 /Applications 中的应用与使用记录")
        case .tools: tr("区分缓存、依赖、会话和配置")
        case .full: tr("主目录、应用与工具目录，可能需要几分钟")
        }
    }
}

struct SavedReport: Identifiable {
    let id: URL
    let date: Date
    let scope: ReportScope
    var json: URL { id.deletingPathExtension().appendingPathExtension("json") }

    init?(_ url: URL) {
        let parts = url.lastPathComponent.split(separator: "-")
        guard url.pathExtension == "html", parts.count >= 4, parts.first == "report",
              let scope = ReportScope(rawValue: String(parts[1])),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
              values.isRegularFile == true, let date = values.contentModificationDate else { return nil }
        self.scope = scope
        self.date = date
        self.id = url
    }
}

@MainActor final class ReportLibrary: ObservableObject {
    @Published var reports: [SavedReport] = []
    @Published var error: String?
    @Published var process: Process?
    @Published var finished: URL?
    let directory = (UISmoke.outputDirectory ?? FileManager.default.homeDirectoryForCurrentUser)
        .appendingPathComponent(".moon-clean/reports")
    var skill: URL? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("moon-clean-skill"),
              FileManager.default.fileExists(atPath: url.appendingPathComponent("SKILL.md").path) else { return nil }
        return url
    }

    func refresh() {
        do {
            let files = try FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey])
            reports = files.compactMap(SavedReport.init).sorted { $0.date > $1.date }
        } catch let problem as CocoaError where problem.code == .fileReadNoSuchFile {
            reports = []
        } catch {
            reports = []
            self.error = error.localizedDescription
        }
    }

    func generate(_ scope: ReportScope, target: URL?, redact: Bool) {
        guard process == nil, let skill else { return }
        let task = Process()
        let output = Pipe()
        task.executableURL = skill.appendingPathComponent("scripts/MoonCleanReport")
        task.arguments = [scope.rawValue]
            + (target.map { [$0.path] } ?? []) + (redact ? ["--redact"] : [])
        task.environment = ["HOME": directory.deletingLastPathComponent().deletingLastPathComponent().path,
                            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        task.standardOutput = output
        task.standardError = output
        error = nil
        finished = nil
        process = task
        do {
            try task.run()
            Task {
                let log = await Task.detached(priority: .utility) {
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    task.waitUntilExit()
                    return String(decoding: data, as: UTF8.self)
                }.value
                process = nil
                refresh()
                guard task.terminationReason == .exit else { error = tr("扫描已停止"); return }
                guard task.terminationStatus == 0,
                      let report = reports.first(where: { log.contains("Report: " + $0.id.path + "\n") }),
                      FileManager.default.fileExists(atPath: report.json.path) else {
                    error = tr("报告生成失败，请检查扫描范围与报告目录权限。") + " " + String(log.suffix(240))
                    return
                }
                finished = report.id
            }
        } catch {
            process = nil
            self.error = error.localizedDescription
        }
    }
}

struct ReportsPage: View {
    @EnvironmentObject private var library: ReportLibrary
    @EnvironmentObject private var model: AppModel
    @State private var snapshot: ReportSnapshot?
    @State private var scope = ReportScope.folder
    @State private var redact = true
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(tr("空间报告")).font(.system(size: 23, weight: .bold))
                    Text(tr("只读分析 · HTML 供你查看，JSON 供 Agent 分析")).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button(tr("查看 Skill")) {
                    if let url = library.skill { NSWorkspace.shared.open(url) }
                }.disabled(library.skill == nil)
            }
            HStack(alignment: .top, spacing: 18) {
                ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("分析范围")).font(.headline).padding(.bottom, 5)
                    ForEach(ReportScope.allCases, id: \.self) { item in
                        Button { scope = item } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.icon).frame(width: 22)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.label).fontWeight(.medium)
                                    Text(item.detail).font(.caption).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                if scope == item { Image(systemName: "checkmark.circle.fill") }
                            }.padding(10).foregroundStyle(scope == item ? Theme.green : Theme.ink)
                                .background(scope == item ? Theme.green.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 9))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(library.process != nil)
                            .accessibilityAddTraits(scope == item ? .isSelected : [])
                    }
                    Divider().padding(.vertical, 5)
                    Toggle(tr("隐藏名称和路径"), isOn: $redact).disabled(library.process != nil)
                    Text(redact ? tr("保留容量与分类，分享前请复核。") : tr("原始报告包含本机路径，请勿公开。"))
                        .font(.caption).foregroundStyle(redact ? Theme.muted : .orange)
                    if let process = library.process {
                        HStack { ProgressView().controlSize(.small); Text(tr("扫描中")); Spacer()
                            Button(tr("停止")) { if process.isRunning { process.terminate() } }
                        }.padding(.top, 8)
                    } else {
                        Button(action: generate) {
                            Text(scope == .folder || scope == .app ? tr("选择并生成报告…") : tr("生成空间报告"))
                                .frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 8)
                            .disabled(library.skill == nil)
                    }
                }.padding(16).panelSurface()
                }.frame(width: 338)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(tr("本机报告")).font(.headline)
                        Spacer()
                        Button { library.error = nil; library.refresh() } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.plain).help(tr("刷新报告"))
                    }
                    if library.skill == nil { Text(tr("请使用构建脚本生成完整 App。")) }
                    if let error = library.error { Text(error).foregroundStyle(.orange).textSelection(.enabled) }
                    if library.reports.isEmpty {
                        Spacer()
                        VStack(spacing: 10) {
                            Image(systemName: "doc.text.magnifyingglass").font(.system(size: 32)).foregroundStyle(Theme.green)
                            Text(tr("从一个文件夹开始")).font(.headline)
                            Text(tr("App 与 Skill 生成的报告都会保存在这里。")).foregroundStyle(Theme.muted)
                        }.frame(maxWidth: .infinity)
                        Spacer()
                    } else {
                        if let report = library.reports.first, let snapshot {
                            recent(report, snapshot)
                        }
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(library.reports) { report in
                                    Divider()
                                    HStack {
                                        Image(systemName: report.scope.icon).frame(width: 22).foregroundStyle(Theme.green)
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 6) {
                                                Text(report.scope.label).fontWeight(.medium)
                                                Text(report.id.lastPathComponent.hasSuffix("-redacted.html") ? tr("已脱敏") : tr("本机私密"))
                                                    .font(.caption2).foregroundStyle(Theme.green)
                                            }
                                            Text(report.date.formatted(.dateTime.month().day().hour().minute().second().locale(L10n.locale)))
                                                .monospacedDigit().foregroundStyle(Theme.muted)
                                        }
                                        Spacer()
                                        if report.id == library.finished { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green) }
                                        Button(tr("打开")) {
                                            if !NSWorkspace.shared.open(report.id) { library.error = tr("无法打开报告") }
                                        }
                                        Button { NSWorkspace.shared.activateFileViewerSelecting([report.id, report.json].filter { FileManager.default.fileExists(atPath: $0.path) }) }
                                        label: { Image(systemName: "folder") }.help(tr("在 Finder 中显示"))
                                    }.padding(.vertical, 12).help(report.id.lastPathComponent)
                                }
                            }
                        }
                    }
                    Text("~/.moon-clean/reports").font(.caption.monospaced()).foregroundStyle(Theme.muted).textSelection(.enabled)
                }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity).panelSurface()
            }
        }.padding(24)
            .onAppear { library.refresh() }
            .task(id: library.reports.first?.id) {
                snapshot = nil
                guard let report = library.reports.first else { return }
                let value = await Task.detached(priority: .utility) {
                    ReportSnapshot.read(report.json, mode: report.scope.rawValue)
                }.value
                if !Task.isCancelled { snapshot = value }
            }
            .onChange(of: phase) { _, phase in if phase == .active { library.refresh() } }

    }

    private func recent(_ report: SavedReport, _ summary: ReportSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("最近一次") + " · " + report.scope.label).fontWeight(.semibold)
                Spacer()
                if let gaps = summary.omission_count {
                    Text(tr("读取遗漏") + " " + String(gaps))
                        .foregroundStyle(gaps == 0 ? Theme.green : Color.orange)
                }
            }
            HStack(spacing: 8) {
                ForEach(Array(summary.summary.metrics.prefix(3).enumerated()), id: \.offset) { _, metric in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(tr(metric.label)).font(.caption).foregroundStyle(Theme.muted)
                        Text(tr(metric.value)).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Divider()
            Button {
                switch report.scope {
                case .folder: model.page = .large
                case .app, .applications: model.openApplications()
                case .tools, .full: model.page = .clean
                }
            } label: {
                Label(report.scope == .folder ? tr("查找大文件") :
                    (report.scope == .app || report.scope == .applications ? tr("管理应用") : tr("检查缓存与日志")),
                    systemImage: "arrow.right.circle")
            }.buttonStyle(.borderless).foregroundStyle(Theme.green)
            Text(tr("仅供参考，处理前需重新核对。")).foregroundStyle(Theme.muted).font(.caption)
        }.padding(14).background(Theme.green.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private func generate() {
        switch scope {
        case .app, .folder:
            let picker = NSOpenPanel()
            picker.canChooseDirectories = scope == .folder
            picker.canChooseFiles = scope == .app
            picker.resolvesAliases = false
            if scope == .app { picker.allowedContentTypes = [.applicationBundle] }
            guard picker.runModal() == .OK, let target = picker.url else { return }
            library.generate(scope, target: target, redact: redact)
        case .applications: library.generate(scope, target: URL(fileURLWithPath: "/Applications"), redact: redact)
        case .full, .tools: library.generate(scope, target: nil, redact: redact)
        }
    }
}
