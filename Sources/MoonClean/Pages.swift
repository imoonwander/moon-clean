import AppKit
import CleanCore
import SwiftUI

struct CleanPage: View {
    @State private var filter = ""
    @State private var onlySelectable = false
    private var matches: [ScanItem] {
        model.cleanItems.filter { item in
            (!onlySelectable || item.canSelect) && (filter.isEmpty ||
                [item.name, item.owner, item.url.path].contains { $0.localizedCaseInsensitiveContains(filter) })
        }.sorted { $0.measurement.bytes > $1.measurement.bytes }
    }
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                PageHeading(title: tr("清理"), subtitle: tr("缓存与日志"))
                if model.cleanupReport != nil { ScanRefreshButton { model.scan() } }
            }.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 14)
            if model.cleanupReport != nil {
                HStack(spacing: 0) {
                    cleanStatistic(tr("可选占用"), value: formatBytes(model.cleanItems.filter(\.canSelect).reduce(0) { $0 + $1.measurement.bytes }))
                        .help(tr("规则识别的候选文件磁盘占用，不等于保证可释放空间；仍需逐项选择和确认。"))
                    Theme.line.frame(width: 1, height: 30)
                    cleanStatistic(tr("已识别项目"), value: String(model.cleanItems.count))
                    Theme.line.frame(width: 1, height: 30)
                    cleanStatistic(tr("受保护"), value: String(model.cleanItems.filter { !$0.canSelect }.count))
                }.padding(.vertical, 16).panelSurface()
                    .padding(.horizontal, 24).padding(.bottom, 12)
            }
            if model.busy && model.cleanItems.isEmpty {
                ScanningPlaceholder()
            } else if model.cleanupReport == nil {
                EmptyContent(symbol: "sparkle.magnifyingglass", title: tr("从一次小范围扫描开始"),
                    detail: tr("按已安装应用识别缓存与日志，同时检查 AI 工具目录。只读取元数据，不会自动选择或删除文件。"), button: tr("开始扫描")) { model.scan() }
                    .disabled(model.busy || model.executing)
            } else if model.cleanItems.isEmpty {
                EmptyContent(symbol: "checkmark.circle", title: tr("当前规则范围内没有候选项目"),
                    detail: tr("这不代表全盘没有可处理内容。你也可以在大文件页选择一个文件夹继续查看。"), button: tr("重新扫描")) { model.scan() }
                    .disabled(model.busy || model.executing)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                    TextField(tr("搜索名称或路径"), text: $filter).textFieldStyle(.plain)
                    if !filter.isEmpty {
                        Button { filter = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).help(tr("清空搜索"))
                    }
                    Text(tr("\(matches.count) 项")).foregroundStyle(Theme.muted)
                    Divider().frame(height: 16)
                    Toggle(tr("仅可选择"), isOn: $onlySelectable).toggleStyle(.switch).controlSize(.small)
                }.padding(10).panelSurface(10).padding(.horizontal, 24).padding(.bottom, 10)
                if matches.isEmpty { Text(tr("没有匹配的项目")).foregroundStyle(Theme.muted).padding() }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        CleanGroup(title: tr("应用缓存"), items: matches.filter { $0.kind == .cache && !["Codex", "Claude Code"].contains($0.owner) })
                        CleanGroup(title: tr("应用日志"), items: matches.filter { $0.kind == .log && !["Codex", "Claude Code"].contains($0.owner) })
                        CleanGroup(title: tr("AI 工具临时文件"), items: matches.filter { ["Codex", "Claude Code"].contains($0.owner) })
                    }.padding(.horizontal, 24)
                }
                SelectionFooter(title: tr("查看清理清单"))
            }
        }
    }
    private func cleanStatistic(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 24, weight: .semibold, design: .rounded)).foregroundStyle(Theme.green).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }.padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ApplicationsPage: View {
    @EnvironmentObject var model: AppModel
    private var sortTitle: String {
        switch model.applicationSort {
        case .size: tr("占用")
        case .name: tr("名称")
        case .lastUsed: tr("最近使用")
        case .useCount: tr("次数")
        case .useTime: tr("时长")
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                PageHeading(title: tr("应用"), subtitle: model.appsReport.map { model.droppedApplicationURL != nil ? tr("快捷卸载") : tr("\($0.applications.count) 个已识别应用") } ?? tr("查看应用与关联文件"))
                if model.appsReport != nil { ScanRefreshButton { model.scan() } }
            }.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 14)
            if let category = model.applicationCategory {
                HStack(spacing: 8) {
                    Text(tr("分类：") + tr(category.rawValue)).font(.caption).foregroundStyle(Theme.green)
                    Button(tr("显示全部")) { model.applicationCategory = nil }.buttonStyle(.borderless).font(.caption)
                    Spacer()
                }.padding(.horizontal, 24).padding(.bottom, 8)
            }
            if model.busy && model.appsReport?.applications.isEmpty != false {
                ScanningPlaceholder()
            } else if model.appsReport == nil {
                EmptyContent(symbol: "square.grid.2x2", title: tr("查看已安装的应用"),
                    detail: tr("扫描应用本体与已识别的关联文件，个人数据仅供查看。"), button: tr("扫描应用")) { model.scan() }
                    .disabled(model.busy || model.executing)
            } else {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            HStack(spacing: 8) {
                                HStack(spacing: 6) {
                                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                                    TextField(tr("搜索应用"), text: $model.query).textFieldStyle(.plain)
                                    if !model.query.isEmpty {
                                        Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                                            .buttonStyle(.plain).foregroundStyle(Theme.muted).help(tr("清空搜索"))
                                    }
                                }.font(.system(size: 11)).padding(.horizontal, 8).frame(height: 28)
                                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6))
                                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line, lineWidth: 1) }
                                Menu {
                                    Picker(tr("排序"), selection: $model.applicationSort) {
                                        ForEach(ApplicationSort.allCases, id: \.self) { Text(tr($0.label)).tag($0) }
                                    }
                                } label: {
                                    Label(sortTitle, systemImage: "arrow.up.arrow.down").font(.system(size: 11))
                                }
                                    .menuStyle(.borderlessButton).fixedSize().help(tr(model.applicationSort.label))
                                    .accessibilityLabel(tr("应用排序"))
                            }.padding(.horizontal, 16).padding(.vertical, 12)
                            HStack {
                                Text(tr("应用")); Spacer()
                                Text(model.applicationSort == .size ? tr("含关联占用") : sortTitle).frame(width: 90, alignment: .trailing)
                            }.font(.system(size: 10)).foregroundStyle(Theme.muted)
                                .padding(.leading, 54).padding(.trailing, 24).frame(height: 24)
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    if model.apps.isEmpty { Text(tr("没有匹配的应用")).font(.callout).foregroundStyle(Theme.muted).padding() }
                                    ForEach(model.apps) { app in
                                        ApplicationListRow(app: app)
                                    }
                                }.padding(.horizontal, 14)
                            }
                        }.frame(width: min(342, max(282, geometry.size.width * 0.35))).background(Theme.surface)

                        Theme.line.frame(width: 1)
                        if let app = model.selectedApp {
                            ApplicationDetail(app: app).id(app.id)
                        } else {
                            Text(tr("选择一个应用查看文件")).font(.callout).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                SelectionFooter(title: tr("查看卸载清单"))
            }
        }
    }
}

private struct ApplicationListRow: View {
    @EnvironmentObject var model: AppModel
    let app: ApplicationEntry
    private var name: String {
        let filename = app.url.deletingPathExtension().lastPathComponent
        return model.needsLocation(app) && filename != app.name ? filename : app.name
    }
    private var size: String {
        switch model.applicationSort {
        case .size, .name: return (app.complete ? "" : "≥ ") + formatBytes(app.bytes)
        case .lastUsed: return model.lastUse(app)?.date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(L10n.locale)) ?? tr("未知")
        case .useCount: return model.usageSummary(app).map { tr("\($0.activations)次") } ?? tr("未观测")
        case .useTime: return model.usageSummary(app).map { usageDuration($0.seconds) } ?? tr("未观测")
        }
    }
    var body: some View {
        Button { model.selectedAppID = app.id } label: { rowContent }
            .buttonStyle(.plain).disabled(model.executing)
            .help(app.url.path + (app.complete ? "" : tr("\n读取不完整，容量为已测量部分")))
            .accessibilityLabel(app.name + ", " + app.url.path + ", " + size)
    }
    private var rowContent: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 26, height: 26)
            Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(size).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.muted).frame(width: 90, alignment: .trailing)
        }
        .padding(.horizontal, 10).frame(height: 39).contentShape(Rectangle())
        .background(model.selectedAppID == app.id ? Theme.mint.opacity(0.8) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }

}

private struct ApplicationDetail: View {
    @EnvironmentObject var model: AppModel
    @State private var showInfo = false
    let app: ApplicationEntry
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 34, height: 34)
                Text(app.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).help(app.name)
                Text(app.version).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 8)
                Button { showInfo.toggle() } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted).help(tr("查看应用位置与标识"))
                    .accessibilityLabel(tr("应用信息"))
                    .popover(isPresented: $showInfo) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(tr("应用信息")).font(.headline)
                            Text(app.url.path)
                            Text(app.bundleID).foregroundStyle(Theme.muted)
                        }.font(.callout).textSelection(.enabled).padding(18).frame(width: 360, alignment: .leading)
                    }
                Text((app.complete ? "" : "≥ ") + formatBytes(app.bytes)).font(.headline.monospacedDigit()).foregroundStyle(Theme.green)
            }.padding(.horizontal, 18).frame(height: 56).background(Theme.surface)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ApplicationUsageDetails(app: app)
                    ItemSection(title: tr("应用本体"), items: app.items.filter { $0.kind == .application })
                    ForEach(DataDisposition.allCases, id: \.self) { disposition in
                        let items = app.items.filter { $0.kind != .application && ($0.disposition ?? ($0.kind.actionable ? .cache : .retained)) == disposition }
                        if !items.isEmpty { ItemSection(title: tr(disposition.label), items: items, showColumnTitle: false) }
                    }
                    Text(tr("数据根目录占用包含其下缓存，二者不重复相加；保留与其他版本关联的数据不能选择。"))
                        .font(.caption).foregroundStyle(Theme.muted)
                    Text(tr("仅展示已识别的关联文件；部分应用需要专用卸载器。"))
                        .font(.caption).foregroundStyle(Theme.muted)
                }.padding(.horizontal, 24).padding(.vertical, 12)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private func usageDuration(_ seconds: TimeInterval) -> String {
    if seconds == 0 { return tr("0分钟") }
    if seconds < 60 { return tr("不足1分钟") }
    if seconds < 3600 { return tr("\(Int(seconds / 60))分钟") }
    return tr("\(Int(seconds / 3600))小时\(Int(seconds / 60) % 60)分")
}

private struct ApplicationUsageDetails: View {
    @EnvironmentObject var model: AppModel
    let app: ApplicationEntry
    private var summary: UsageDay? { model.usageSummary(app) }
    private var statusText: String {
        if let error = model.usageError { return tr(error) }
        let state = model.usageTrackingEnabled ? model.usageStatus : "统计未开启"
        return tr(state) + (summary.map { tr(" · 观测到启动 \($0.launches) 次") } ?? tr(" · 缺失记录不代表没有使用"))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("使用情况")).font(.system(size: 11, weight: .semibold))
                Spacer()
                Toggle(tr("本机统计"), isOn: $model.usageTrackingEnabled).toggleStyle(.switch).controlSize(.mini)
                    .font(.system(size: 10)).disabled(model.usageError != nil)
                    .help(tr("从开启后记录前台切入次数和活跃时长，仅本机保存；不回溯历史。"))
            }
            HStack(alignment: .top, spacing: 12) {
                statistic(tr("最近使用"), value: model.lastUse(app)?.date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(L10n.locale)) ?? tr("未知"))
                    .help(model.lastUse(app).map { tr($0.source) + " · " + $0.date.formatted(.dateTime.year().month().day().hour().minute().locale(L10n.locale)) } ?? tr("没有可靠的最近使用记录"))
                Theme.line.frame(width: 1, height: 28)
                statistic(tr("前台切入 · 30天"), value: summary.map { tr("\($0.activations) 次") } ?? "—")
                    .help(tr("切入前台的次数，不等同于进程启动次数；— 表示没有可用观测。"))
                Theme.line.frame(width: 1, height: 28)
                statistic(tr("活跃时长 · 30天"), value: summary.map { usageDuration($0.seconds) } ?? "—")
                    .help(tr("仅统计可确认的前台活跃区间；— 表示没有可用观测。"))
            }
            Text(statusText).font(.system(size: 9)).foregroundStyle(Theme.muted).lineLimit(1)
                .help(statusText + "\n" + (model.usageData.startedAt.map { tr("自") + $0.formatted() + tr("起积累。") } ?? tr("开启后开始积累。"))
                    + tr("空闲超过60秒、锁屏、屏幕或系统睡眠时暂停。关闭主窗口后仍可记录，完全退出后无法记录。"))
        }.padding(12).background(Theme.surface, in: RoundedRectangle(cornerRadius: 9))
    }
    private func statistic(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1)
            Text(value).font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ItemSection: View {
    let title: String
    let items: [ScanItem]
    var showColumnTitle = true
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(tr("\(items.count) 项")).font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                Text(showColumnTitle ? tr("占用") : "").font(.system(size: 10)).foregroundStyle(Theme.muted).frame(width: 90, alignment: .trailing)
                Color.clear.frame(width: 50, height: 1)
            }.padding(.leading, 26).frame(height: 28)
            Theme.line.frame(height: 1)
            if items.isEmpty {
                Text(tr("本次未识别到相关项目")).font(.caption).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 26).padding(.vertical, 10)
            }
            ForEach(items) { item in ItemRow(item: item); Theme.line.frame(height: 1).padding(.leading, 26) }
        }.padding(12).panelSurface()
    }
}

struct AIPage: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    PageHeading(title: tr("AI 工具"), subtitle: tr("清理缓存，保留工作记录"))
                    if model.cleanupReport != nil { ScanRefreshButton { model.scan() } }
                }
                HStack {
                    Picker(tr("工具"), selection: $model.selectedTool) {
                        Text("Codex").tag("Codex")
                        Text("Claude Code").tag("Claude Code")
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 230)
                    Spacer()
                    if model.cleanupReport != nil { Text(tr("已识别占用 \(model.aiItems.contains { !$0.measurement.complete } ? "至少 " : "")\(formatBytes(model.aiItems.reduce(0) { $0 + $1.measurement.bytes }))")).font(.callout.monospacedDigit()) }
                }.padding(12).panelSurface()
            }.padding(.horizontal, 24).padding(.vertical, 16)
            if model.busy && model.aiItems.isEmpty {
                ScanningPlaceholder()
            } else if model.cleanupReport == nil {
                EmptyContent(symbol: "externaldrive", title: tr("分清临时文件与工作内容"),
                    detail: tr("仅扫描支持的明确路径。会话、生成内容和配置不会进入清理清单，未识别的格式保持不动。"), button: tr("扫描工具")) { model.scan() }
                    .disabled(model.busy || model.executing)
            } else if model.aiItems.isEmpty {
                EmptyContent(symbol: "folder.badge.questionmark", title: tr("未发现支持的目录"),
                    detail: tr("可能尚未使用这个工具，或当前版本使用了其他路径。不能据此判断工具总占用为零。"), button: tr("重新扫描")) { model.scan() }
                    .disabled(model.busy || model.executing)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ItemSection(title: tr("可处理"), items: model.aiItems.filter { $0.canSelect })
                        ItemSection(title: tr("保留的数据"), items: model.aiItems.filter { !$0.canSelect }).padding(.top, 16)
                        Text(tr("凭据与未识别数据库不读取正文、不作为候选。这里仅统计规则命中的部分，不是工具总占用。"))
                            .font(.caption).foregroundStyle(Theme.muted).padding(.top, 16)
                    }.padding(.horizontal, 24)
                }
                SelectionFooter(title: tr("查看清理清单"))
            }
        }
    }
}

private struct ScanningPlaceholder: View {
    var body: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text(tr("正在读取，结果将陆续显示")).font(.headline)
            Text(tr("你可以随时停止。尚未完整扫描的结果不会用于清理。")).font(.callout).foregroundStyle(Theme.muted)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct CleanGroup: View {
    @State private var expanded = true
    let title: String
    let items: [ScanItem]
    var body: some View {
        if !items.isEmpty {
            VStack(spacing: 0) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.muted).frame(width: 16)
                        Text(title).font(.system(size: 13, weight: .semibold))
                        Text(tr("\(items.count) 项")).font(.system(size: 10)).foregroundStyle(Theme.muted)
                        Spacer(minLength: 8)
                        Text((items.contains { !$0.measurement.complete } ? tr("至少 ") : "") + formatBytes(items.reduce(0) { $0 + $1.measurement.bytes }))
                            .font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.muted)
                            .frame(width: 90, alignment: .trailing)
                        Color.clear.frame(width: 50, height: 1)
                    }.frame(height: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(tr("\(expanded ? "收起" : "展开") \(title)"))
                    .accessibilityValue(expanded ? tr("已展开") : tr("已收起"))
                if expanded {
                    Divider().padding(.vertical, 4)
                    ForEach(items) { item in ItemRow(item: item) }
                }
            }.padding(.horizontal, 14).padding(.vertical, 9).panelSurface()
        }
    }
}

private struct ScanRefreshButton: View {
    @EnvironmentObject var model: AppModel
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label(tr("重新扫描"), systemImage: "arrow.clockwise") }
            .buttonStyle(.borderless).font(.system(size: 11)).foregroundStyle(Theme.muted)
            .disabled(model.busy || model.executing)
    }
}
