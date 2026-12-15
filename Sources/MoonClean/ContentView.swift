import AppKit
import CleanCore
import SwiftUI

enum Theme {
    static let forest = Color(red: 0.105, green: 0.255, blue: 0.23)
    static let mint = Color(red: 0.78, green: 0.94, blue: 0.84)
    static let background = Color(red: 0.958, green: 0.967, blue: 0.956)
    static let surface = Color.white
    static let line = forest.opacity(0.10)
    static let ink = Color(red: 0.10, green: 0.18, blue: 0.17)
    static let green = Color(red: 0.075, green: 0.395, blue: 0.29)
    static let muted = Color(red: 0.34, green: 0.41, blue: 0.395)
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var monitor: StatusMonitor
    @StateObject private var reports = ReportLibrary()
    @State private var smokeStarted = false
    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                Sidebar(compact: geometry.size.width < 1000).environmentObject(reports)
                workspace
            }
        }
        .background(Theme.background)
        .foregroundStyle(Theme.ink)
        .tint(Theme.green)
        .onChange(of: model.language) { _, _ in }
        .task {
            StatusItemController.shared.install(model: model, monitor: monitor) {
                openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true)
            }
            if UISmoke.outputDirectory == nil { model.ensureOverview() }
            if UISmoke.outputDirectory != nil, !smokeStarted {
                smokeStarted = true
                await UISmoke.run(model: model, monitor: monitor, reports: reports, reopenMain: { openWindow(id: "main") })
            }
        }
        .sheet(item: $model.plan) { plan in ConfirmationView(plan: plan).environmentObject(model) }
        .sheet(isPresented: $model.showHistory, onDismiss: { model.finishHistoryDismissal() }) { HistoryView().environmentObject(model) }
        .sheet(item: $model.leftoverReview, onDismiss: { model.finishLeftoverDismissal() }) { review in
            LeftoverSelectionView(review: review).environmentObject(model)
        }
        .sheet(isPresented: $model.showSettings) { settings }
        .sheet(isPresented: $model.showIssues) { issues }
        .alert(tr("需要查看"), isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button(tr("知道了")) { model.message = nil }
        } message: { Text((model.message ?? "").split(separator: "\n", omittingEmptySubsequences: false).map { tr(String($0)) }.joined(separator: "\n")) }
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            if model.busy || model.executing {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text(model.executing ? tr("正在核对并处理，记录将保存在本机…") : tr(model.stage)).font(.callout)
                    Spacer()
                    if model.busy { Button(tr("停止")) { model.stop() }.buttonStyle(.borderless) }
                }.padding(.horizontal, 24).padding(.vertical, 12)
                if model.busy, let progress = model.scanProgress, let total = progress.total, total > 0 {
                    ProgressView(value: Double(progress.completed), total: Double(total)).padding(.horizontal, 24).padding(.bottom, 10)
                }
                Divider()
            }
            Group {
                switch model.page {
                case .overview: OverviewPage()
                case .clean: CleanPage()
                case .applications: ApplicationsPage()
                case .large: LargeFilesPage()
                case .ai: AIPage()
                case .reports: ReportsPage().environmentObject(reports)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                SheetHeading(title: tr("设置"), symbol: "gearshape")
                Spacer()
                Text(tr("\(AppIdentity.name) · \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版")"))
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 10) {
                Picker(tr("语言"), selection: $model.language) {
                    Text(tr("跟随系统")).tag(AppLanguage.system)
                    Text("简体中文").tag(AppLanguage.zhHans)
                    Text("English").tag(AppLanguage.en)
                }
                Theme.line.frame(height: 1)
                Toggle(tr("记录应用使用情况"), isOn: $model.usageTrackingEnabled).disabled(model.usageError != nil)
                Text(model.usageError.map(tr) ?? tr("仅本机保存，从开启后积累。空闲60秒、锁屏、睡眠时暂停；不读取窗口内容或按键。"))
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Theme.line.frame(height: 1)
                Toggle(tr("始终显示 AI 工具入口"), isOn: $model.showAllAITools)
                Picker(tr("大文件最小体积"), selection: $model.minimumBytes) {
                    ForEach(Preferences.thresholds, id: \.self) { Text(formatBytes($0)).tag($0) }
                }.disabled(model.busy || model.executing)
            }.padding(18).panelSurface()
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("权限与本地数据")).font(.system(size: 12, weight: .semibold))
                Text(tr("扫描仅读取元数据，不上传报告或自动删除。权限不足会保留说明；完整磁盘访问可按需授权。"))
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    Button(tr("系统隐私设置")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
                    }
                    Button(tr("本地清理记录")) { model.reveal(model.store.directory) }
                }.buttonStyle(.borderless).foregroundStyle(Theme.green)
            }
            Theme.line.frame(height: 1)
            HStack {
                Text(tr("关窗后驻留菜单栏，完全退出后停止记录。"))
                    .font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                Button(tr("完成")) { model.showSettings = false }.keyboardShortcut(.defaultAction)
            }
        }.font(.callout).toggleStyle(.switch).controlSize(.small).foregroundStyle(Theme.ink).padding(26).frame(width: 540).background(Theme.background).tint(Theme.green)
    }

    private var issues: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeading(title: tr("扫描范围与遗漏"), symbol: "info.circle")
            Text(tr("按 Applications 直属应用的实际标识，检查当前用户的精确缓存与日志路径；大文件页只扫描所选文件夹。不会跟随符号链接，不扫描整个系统或读取会话正文。"))
            if let report = model.activeReport {
                Text(tr("已检查 \(report.inspectedLocations) 处 · \(report.scannedAt.formatted(date: .omitted, time: .standard))")).font(.caption).foregroundStyle(Theme.muted)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if model.allIssues.isEmpty { Text(tr("本次规则范围内未记录读取错误。这不代表已扫描全盘。")) }
                    ForEach(Array(model.allIssues.enumerated()), id: \.offset) { _, issue in Text(tr(issue)).textSelection(.enabled) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(tr("完成")) { model.showIssues = false }.frame(maxWidth: .infinity, alignment: .trailing)
        }.font(.callout).padding(28).frame(width: 620, height: 420).background(Theme.background)
    }
}

extension CleanupPlan: Identifiable {
    public var id: Date { createdAt }
}

struct PrimaryButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(title, action: action).buttonStyle(.borderedProminent).controlSize(.large)
    }
}

struct PageHeading: View {
    @EnvironmentObject var model: AppModel
    let title: String
    let subtitle: String
    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 23, weight: .bold)).fixedSize()
            Text(subtitle).font(.callout).foregroundStyle(Theme.muted).lineLimit(1).help(subtitle)
            if UISmoke.outputDirectory != nil {
                Text(UISmoke.isLive ? tr("本机只读") : tr("合成样本")).font(.system(size: 10)).foregroundStyle(Theme.muted).fixedSize()
            }
            Spacer()
            if let report = model.activeReport {
                Button { model.showIssues = true } label: {
                    Label(model.busy ? tr("扫描中 · \(report.inspectedLocations) 处") : (report.cancelled ? tr("扫描未完成") : tr("范围与遗漏 · \(model.allIssues.count)")), systemImage: "info.circle")
                }.buttonStyle(.plain).font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }
}

struct DiskSummary: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tr("启动磁盘")).font(.callout)
                Spacer()
                if let disk = model.disk { Text(tr("可用 \(formatBytes(disk.available)) / \(formatBytes(disk.total))")).font(.caption).foregroundStyle(Theme.muted) }
                else { Text(tr("空间未知")).foregroundStyle(Theme.muted) }
            }
            if let disk = model.disk, disk.total > 0 {
                ProgressView(value: Double(disk.total - disk.available), total: Double(disk.total)).tint(Theme.green.opacity(0.75))
            }
        }.frame(width: 320)
    }
}

struct EmptyContent: View {
    let symbol: String
    let title: String
    let detail: String
    let button: String
    let action: () -> Void
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: symbol).font(.system(size: 36, weight: .medium)).foregroundStyle(Theme.green).frame(width: 86, height: 86).background(Theme.mint.opacity(0.6), in: Circle())
            Text(title).font(.title2.weight(.medium))
            Text(detail).font(.callout).foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: 440)
            PrimaryButton(title: button, action: action)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(36)
    }
}

struct SelectionFooter: View {
    @EnvironmentObject var model: AppModel
    let title: String
    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Image(systemName: model.selection.isEmpty ? "circle.dashed" : "checkmark.circle.fill")
                    .foregroundStyle(Theme.green)
                Text(model.selection.isEmpty ? tr("未选择项目") : tr("已选 \(model.selection.count) 项 · \(formatBytes(model.selectionBytes))"))
                    .font(.callout.monospacedDigit())
                if !model.selection.isEmpty {
                    Button(tr("取消选择")) { model.selected.removeAll() }.buttonStyle(.borderless)
                }
                Text(tr("确认后移入废纸篓")).font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                PrimaryButton(title: title) { model.preparePlan() }
                    .disabled(model.selection.isEmpty || model.busy || model.executing || model.activeReport?.cancelled == true)
            }.padding(.horizontal, 24).padding(.vertical, 12).background(Theme.surface)
        }
    }
}

struct ItemRow: View {
    @EnvironmentObject var model: AppModel
    @State private var expanded = false
    let item: ScanItem
    private var displayName: String {
        if model.page == .applications {
            if item.kind == .application { return tr("应用本体") }
            if item.kind == .personal {
                switch item.url.deletingLastPathComponent().lastPathComponent {
                case "Preferences": return tr("偏好设置")
                case "Application Support": return item.url.lastPathComponent
                case "Containers": return tr("沙盒数据")
                default: return item.url.lastPathComponent
                }
            }
        }
        if model.page == .clean && item.owner != item.name {
            return ["Codex", "Claude Code"].contains(item.owner) ? item.owner + " · " + item.name : item.owner
        }
        return item.name
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if item.canSelect {
                    Toggle(tr("选择 \(item.name)"), isOn: Binding(get: { model.selected.contains(item.id) }, set: { _ in model.toggle(item) }))
                        .labelsHidden().toggleStyle(.checkbox).disabled(model.busy || model.executing)
                        .frame(width: 16)
                } else {
                    Image(systemName: item.kind == .personal ? "lock" : "exclamationmark.circle")
                        .foregroundStyle(Theme.muted).frame(width: 16)
                }
                Text(displayName).font(.system(size: 12)).lineLimit(1).help(item.url.path)
                if item.restriction != nil || !item.measurement.complete {
                    Text(item.restriction != nil ? tr("受保护") : tr("未读全"))
                        .font(.system(size: 10)).foregroundStyle(Theme.muted)
                        .help(item.restriction.map(tr) ?? tr("读取不完整，仅显示已测量部分，不能选择处理"))
                }
                Spacer(minLength: 8)
                Text(item.sizeLabel).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.muted)
                    .frame(width: 90, alignment: .trailing)
                Button { expanded.toggle() } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .medium)).frame(width: 20, height: 24)
                }.buttonStyle(.plain).foregroundStyle(Theme.muted)
                    .help(expanded ? tr("收起说明") : tr("查看说明与文件位置"))
                    .accessibilityLabel(tr("\(expanded ? "收起" : "展开") \(item.name) 的说明与位置"))
                    .accessibilityValue(expanded ? tr("已展开") : tr("已收起"))
                Button { model.reveal(item.url) } label: { Image(systemName: "folder").frame(width: 20, height: 24) }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted).help(tr("在 Finder 中显示"))
                    .accessibilityLabel(tr("在 Finder 中显示 \(item.name)"))
            }.frame(minHeight: 36).background(model.selected.contains(item.id) ? Theme.mint.opacity(0.42) : .clear, in: RoundedRectangle(cornerRadius: 6))
            if expanded {
                VStack(alignment: .leading, spacing: 7) {
                    Text(tr(item.explanation)).font(.caption)
                    if let reason = item.restriction { Text(tr(reason)).font(.caption) }
                    Text(item.url.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))
                        .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                }.foregroundStyle(Theme.muted).padding(.leading, 26).padding(.bottom, 10)
            }
        }
    }
}
