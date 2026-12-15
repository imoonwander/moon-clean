import AppKit
import CleanCore
import SwiftUI
import UniformTypeIdentifiers

struct OverviewPage: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var monitor: StatusMonitor
    @State private var dropTargeted = false
    private var snapshot: StorageDashboard? { model.storageDashboard }
    private var enabled: Bool { !model.busy && !model.executing && model.plan == nil }
    private var rows: [CategoryStorage] {
        snapshot?.categories ?? ApplicationCategory.allCases.map { category in
            CategoryStorage(category: category.rawValue, apps: model.overviewCatalog?.applications.filter { $0.category == category }.count ?? 0,
                            measuredApps: 0, bytes: 0, complete: false)
        }
    }
    var body: some View {
        ApplicationDropSurface(content: AnyView(pageContent.environmentObject(model).environmentObject(monitor)),
                               model: model, targeted: $dropTargeted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var pageContent: some View {
        VStack(spacing: 0) {
            HStack {
                Text(tr("概览")).font(.system(size: 23, weight: .bold))
                Spacer()
                if model.overviewLoading { ProgressView().controlSize(.small) }
                if let snapshot {
                    Text((snapshot.cancelled ? tr("未完成 · ") : tr("扫描于 ")) + snapshot.scannedAt.formatted(.dateTime.month().day().hour().minute().locale(L10n.locale)))
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                Button { model.refreshStorageDashboard() } label: {
                    Label(snapshot == nil ? tr("扫描空间") : tr("更新看板"), systemImage: "arrow.clockwise")
                }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!enabled)
            }.padding(.horizontal, 24).padding(.vertical, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    diskPanel
                    HStack(alignment: .top, spacing: 20) {
                        categoryPanel.frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: 14) {
                            dropArea

                            VStack(spacing: 0) {
                                tool(tr("清理"), symbol: "sparkles") { model.page = .clean; if model.cleanupReport == nil { model.scan() } }
                                tool(tr("生成空间报告"), symbol: "doc.text.below.ecg") { model.page = .reports }
                                tool(tr("管理应用"), symbol: "square.grid.2x2") { model.openApplications() }
                                tool(tr("查找大文件"), symbol: "doc.text.magnifyingglass") { model.page = .large }
                                if model.hasAI { tool(tr("AI 工具空间"), symbol: "externaldrive") { model.page = .ai; if model.cleanupReport == nil { model.scan() } } }
                            }.padding(12).panelSurface().disabled(!enabled)
                        }.frame(width: 248)
                    }
                    cluesPanel.padding(15).panelSurface()
                    if let error = model.dashboardError { Text(tr(error)).font(.caption).foregroundStyle(Theme.muted) }
                }.padding(.horizontal, 24).padding(.bottom, 16)
            }
            HStack {
                Text(tr("占用大不代表应该删除 · 先查看，再决定"))
                Spacer()
                if let snapshot {
                    Button(tr("已测 \(snapshot.measuredApps)/\(snapshot.appCount) 个应用 · 读取遗漏 \(snapshot.issues)")) { model.showIssues = true }
                        .buttonStyle(.plain)
                        .help(tr("分类容量只包含已识别应用本体；比例以已测部分的合计为分母。关联个人数据单独保留。"))
                }
            }.font(.system(size: 11)).foregroundStyle(Theme.muted).padding(.horizontal, 24).padding(.vertical, 10)
        }.background(Theme.background).contentShape(Rectangle())
            .overlay { if dropTargeted { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.green.opacity(0.6), lineWidth: 2).allowsHitTesting(false) } }

    }
    private var diskPanel: some View {
        HStack(spacing: 20) {
            if let disk = monitor.snapshot.disk ?? model.disk, disk.total > 0 {
                let ratio = max(0, min(1, Double(disk.total - disk.available) / Double(disk.total)))
                ZStack {
                    Circle().stroke(.white.opacity(0.16), lineWidth: 7)
                    Circle().trim(from: 0, to: ratio).stroke(Theme.mint, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(ratio, format: .percent.precision(.fractionLength(0))).font(.system(size: 17, weight: .semibold)).monospacedDigit()
                }.frame(width: 72, height: 72).accessibilityLabel(tr("磁盘已用"))
                VStack(alignment: .leading, spacing: 6) {
                    Label(tr("启动磁盘"), systemImage: "internaldrive").font(.callout).foregroundStyle(Theme.mint)
                    Text(formatBytes(disk.available)).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(tr("磁盘可用") + " / " + formatBytes(disk.total)).font(.caption)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    Text(tr("磁盘已用")).font(.callout).foregroundStyle(Theme.mint)
                    Text(formatBytes(disk.total - disk.available)).font(.title2.monospacedDigit())
                }
            } else { Text(tr("磁盘读数不可用")); Spacer() }
        }.padding(.horizontal, 25).padding(.vertical, 17).foregroundStyle(.white)
            .background(LinearGradient(colors: [Theme.forest, Theme.green], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 18))
    }

    private var categoryPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("应用空间分布")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(snapshot.map { tr("\($0.appCount) 个应用") } ?? tr("待测量")).font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(snapshot.map { $0.measuredApps == 0 && !$0.complete ? tr("未读到") : ($0.complete ? "" : tr("至少 ")) + formatBytes($0.bodyBytes) } ?? "—")
                    .font(.system(size: 22, weight: .medium)).monospacedDigit()
                Text(tr("应用本体占用")).font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            HStack {
                Text(tr("分类 / 数量")); Spacer(); Text(tr("占用")).frame(width: 76, alignment: .trailing)
                Text(tr("已测占比")).frame(width: 45, alignment: .trailing)
            }.font(.system(size: 11)).foregroundStyle(Theme.muted)
            VStack(spacing: 0) {
                ForEach(rows, id: \.category) { row in
                    Button { model.openApplications(category: ApplicationCategory(rawValue: row.category)) } label: {
                        HStack(spacing: 8) {
                            HStack(spacing: 5) {
                                Text(tr(row.category))
                                Text(String(row.apps)).font(.system(size: 11)).foregroundStyle(Theme.muted)
                            }.frame(width: 105, alignment: .leading)
                            GeometryReader { proxy in
                                Capsule().fill(Theme.line.opacity(0.6)).overlay(alignment: .leading) {
                                    if let total = snapshot?.bodyBytes, total > 0 {
                                        Capsule().fill(Theme.green.opacity(0.6)).frame(width: proxy.size.width * min(1, Double(row.bytes) / Double(total)))
                                    }
                                }
                            }.frame(height: 4)
                            Text(capacity(row)).monospacedDigit().foregroundStyle(Theme.muted).frame(width: 76, alignment: .trailing)
                            Text(percentage(row)).monospacedDigit().foregroundStyle(Theme.muted).frame(width: 45, alignment: .trailing)
                        }.font(.system(size: 12)).frame(height: 31).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!enabled)
                        .help(tr("点击查看分类中的应用。") + (row.complete ? "" : tr("当前容量尚未完整测量。")))
                }
            }
            Text(snapshot.map { tr("关联个人数据 ") + (!$0.protectedComplete && $0.protectedBytes == 0 ? tr("未读全") : ($0.protectedComplete ? "" : tr("至少 ")) + formatBytes($0.protectedBytes)) + tr(" · 保留，不计入本体占比") } ?? tr("扫描后显示真实容量与比例，未测量不会当作零。"))
                .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(2)
        }.padding(16).panelSurface()
    }
    private func capacity(_ row: CategoryStorage) -> String {
        guard snapshot != nil else { return tr("待扫描") }
        guard row.measuredApps > 0 || row.apps == 0 else { return tr("未读到") }
        return (row.complete ? "" : "≥ ") + formatBytes(row.bytes)
    }
    private func percentage(_ row: CategoryStorage) -> String {
        guard let total = snapshot?.bodyBytes, total > 0, row.measuredApps > 0 || row.apps == 0 else { return "—" }
        return String(format: "%.1f%%", Double(row.bytes) / Double(total) * 100)
    }
    private var dropArea: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: dropTargeted ? "arrow.down.app.fill" : "square.and.arrow.down")
                .font(.system(size: 27, weight: .light)).foregroundStyle(Theme.green)
            Text(dropTargeted ? tr("松手以分析应用") : tr("拖入应用，快捷卸载")).font(.system(size: 16, weight: .semibold))
            Text(model.dropFeedback.map(tr) ?? tr("从 Finder 拖入，核对清单后移入废纸篓。个人数据默认保留。"))
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Button(tr("选择应用…")) { model.chooseApplication() }.buttonStyle(.borderedProminent).controlSize(.regular).disabled(!model.canReviewDrop)
        }.padding(18).frame(maxWidth: .infinity, minHeight: 182, alignment: .leading)
            .background(Theme.green.opacity(dropTargeted ? 0.10 : 0.035), in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.green.opacity(dropTargeted ? 0.65 : 0.2), style: StrokeStyle(lineWidth: 1, dash: [5, 3])) }
            .accessibilityHint(tr("整个概览页面都可接收一个已安装应用的拖拽。"))
    }
    private var cluesPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(tr("值得检查")).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(tr("基于最近一次扫描，供你判断")).font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            clue(tr("缓存与日志"), value: snapshot.map { !$0.cacheComplete && $0.cacheCount == 0 ? tr("尚未完整读取") : ($0.cacheComplete ? "" : tr("至少 ")) + formatBytes($0.cacheBytes) + tr(" · \($0.cacheCount) 项") } ?? tr("扫描后查看"), symbol: "sparkles") {
                model.page = .clean; if model.cleanupReport == nil { model.scan() }
            }
            clue(tr("较久未使用的应用"), value: snapshot.map { tr("\($0.olderApps) 个有90天前记录 · \($0.unknownUse) 个时间未知") } ?? tr("扫描后结合可靠使用记录查看"), symbol: "clock") {
                model.openApplications(); model.applicationSort = .lastUsed
            }
            clue(tr("大文件"), value: model.largeReport.map { $0.cancelled ? tr("上次扫描未完成") : tr("上次范围内 \($0.items.count) 项 · ") + formatBytes($0.items.reduce(0) { $0 + $1.stamp.size }) } ?? tr("选择文件夹后检查"), symbol: "doc.text.magnifyingglass") { model.page = .large }
        }
    }
    private func clue(_ title: String, value: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Theme.green).frame(width: 18)
                Text(title).font(.system(size: 11)).frame(width: 135, alignment: .leading)
                Text(value).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(Theme.muted)
            }.frame(height: 33).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled)
    }
    private func tool(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Theme.green).frame(width: 18)
                Text(title).font(.system(size: 11)); Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(Theme.muted)
            }.frame(height: 33).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
