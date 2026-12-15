import AppKit
import CleanCore
import SwiftUI

@MainActor final class StatusMonitor: ObservableObject {
    private let reader = SystemMetricsReader()
    private let processSampler = ApplicationUsageSampler()
    @Published private(set) var snapshot: SystemSnapshot
    @Published private(set) var history = MetricHistory()
    @Published private(set) var applications: ApplicationUsageSnapshot?
    @Published private(set) var samplingApplications = false
    private var timer: Timer?
    private var processTick = 0

    init() {
        snapshot = reader.read()
        appendHistory()
        sampleApplications()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    deinit { timer?.invalidate() }
    func refresh() {
        snapshot = reader.read()
        appendHistory()
        processTick += 1
        if processTick % 2 == 0 { sampleApplications() }
    }
    func refreshIfStale() {
        let age = Date().timeIntervalSince(snapshot.sampledAt)
        if age > 3 || age < 0 { refresh() }
    }
    private func appendHistory() {
        history.append(MetricSample(time: snapshot.sampledAt, cpu: snapshot.cpu,
                                    memory: snapshot.activeMemory.map { Double($0) / Double(snapshot.totalMemory) }))
    }
    private func sampleApplications() {
        guard !samplingApplications else { return }
        samplingApplications = true
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited && $0.bundleURL != nil }
        let grouped = Dictionary(grouping: running, by: { $0.bundleURL!.path })
        let apps = grouped.map { path, processes in
            RunningAppIdentity(id: path, name: processes.first?.localizedName ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent,
                               url: URL(fileURLWithPath: path), pids: processes.map(\.processIdentifier))
        }
        Task {
            applications = await processSampler.read(apps: apps)
            samplingApplications = false
        }
    }
}

struct StatusPanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var monitor: StatusMonitor
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var sort: ApplicationUsageSort = .memory

    private let openMainAction: (() -> Void)?
    init(initialSort: ApplicationUsageSort = .memory, openMain: (() -> Void)? = nil) {
        _sort = State(initialValue: initialSort); openMainAction = openMain
    }

    private var snapshot: SystemSnapshot { monitor.snapshot }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                AppIconView(size: 26)
                Text(AppIdentity.name).font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer(minLength: 4)
                Text(tr("已运行 ") + uptime).font(.system(size: 10)).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 10) {
                trendMetric("CPU", symbol: "cpu",
                            value: snapshot.cpu.map { "\(Int(($0 * 100).rounded()))%" } ?? (monitor.history.samples.count > 1 ? tr("不可用") : tr("采样中")),
                            detail: tr("\(ProcessInfo.processInfo.activeProcessorCount) 核"), memory: false)
                trendMetric(tr("内存"), symbol: "memorychip",
                            value: snapshot.activeMemory.map { "\(Int((Double($0) / Double(snapshot.totalMemory) * 100).rounded()))%" } ?? tr("不可用"),
                            detail: snapshot.activeMemory.map { memoryLabel($0) + " / " + memoryLabel(snapshot.totalMemory) } ?? tr("暂无读数"), memory: true)
            }
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Label(tr("磁盘可用"), systemImage: "internaldrive").frame(width: 76, alignment: .leading)
                    if let disk = snapshot.disk, disk.total > 0 {
                        meter(Double(disk.available) / Double(disk.total))
                            .frame(maxWidth: .infinity).help(tr("可用空间占总容量的比例"))
                    } else { Spacer(minLength: 0) }
                    Text(snapshot.disk.map { formatBytes($0.available) } ?? tr("不可用"))
                        .monospacedDigit().foregroundStyle(Theme.ink).frame(width: 70, alignment: .trailing)
                }
                HStack(spacing: 8) {
                    Label(tr("电池"), systemImage: "battery.100").frame(width: 76, alignment: .leading)
                    Text(snapshot.battery.map { $0.charging ? tr("正在充电") : ($0.pluggedIn ? tr("已连接电源") : tr("使用电池")) } ?? tr("未检测到电池"))
                        .font(.system(size: 10))
                    Spacer(minLength: 0)
                    Text(snapshot.battery.map { "\(Int(($0.fraction * 100).rounded()))%" } ?? "—")
                        .monospacedDigit().foregroundStyle(Theme.ink)
                }
                HStack(spacing: 8) {
                    Label(networkLabel, systemImage: snapshot.network?.interfaces.contains("Wi-Fi") == true ? "wifi" : "network")
                        .frame(width: 76, alignment: .leading)
                    Text("↓ " + rateLabel(snapshot.network?.rates?.download))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Text("↑ " + rateLabel(snapshot.network?.rates?.upload))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }.monospacedDigit().help(networkHelp)
                HStack(spacing: 8) {
                    Label(tr("风扇"), systemImage: "fan").frame(width: 76, alignment: .leading)
                    Spacer(minLength: 0)
                    Text(fanLabel).monospacedDigit().foregroundStyle(Theme.ink)
                }.help(fanHelp)
            }.font(.system(size: 12)).foregroundStyle(Theme.muted).padding(12).panelSurface()
            applicationList.frame(minHeight: 183, alignment: .top).padding(.horizontal, 12).padding(.vertical, 6).panelSurface()
            Theme.line.frame(height: 1)
            HStack(spacing: 12) {
                Button { showMain() } label: { Label(tr("打开 Moon Clean"), systemImage: "macwindow") }
                    .buttonStyle(.borderless).font(.system(size: 11, weight: .medium))
                Spacer(minLength: 0)
                if model.busy || model.executing {
                    ProgressView().controlSize(.mini).help(model.executing ? tr("正在处理") : tr("正在扫描"))
                }
                Button { showMain(); model.reloadHistory(); model.showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                    .buttonStyle(.borderless).help(tr("清理记录")).accessibilityLabel(tr("清理记录"))
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .buttonStyle(.borderless).disabled(model.executing)
                    .help(model.executing ? tr("处理完成后可退出") : tr("退出 Moon Clean")).accessibilityLabel(tr("退出 Moon Clean"))
            }.controlSize(.small).foregroundStyle(Theme.green).frame(height: 24)
        }.onAppear { monitor.refreshIfStale() }.padding(14).frame(width: 390)
            .background(Theme.background).foregroundStyle(Theme.ink).tint(Theme.green)
            .onChange(of: model.language) { _, _ in }
    }

    private var networkLabel: String {
        guard let network = snapshot.network else { return tr("网络未知") }
        return network.interfaces.isEmpty ? tr("未连接") : (network.interfaces.count > 1 ? tr("多网络") : network.interfaces[0])
    }
    private func rateLabel(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "—" }
        if value < 1_000 { return "\(Int(value.rounded())) B/s" }
        if value < 1_000_000 { return String(format: "%.1f KB/s", value / 1_000) }
        return String(format: "%.1f MB/s", value / 1_000_000)
    }
    private var networkHelp: String {
        guard let network = snapshot.network else { return tr("网络接口读取不可用，未进行联网探测。") }
        let state = network.interfaces.isEmpty ? tr("没有已启用且分配地址的受支持物理接口。") : tr("\(network.interfaces.joined(separator: "、")) 的系统接口流量，按约两秒的实际间隔计算；含局域网流量。")
        return state + (network.tunnel ? tr("检测到隧道接口（可能是 VPN 或代理），已排除以免重复累计。") : "")
            + (network.countersAvailable ? "" : tr("部分计数器不可用，暂停显示速率。"))
            + tr("首次采样、接口切换、计数器重置或唤醒后显示 —；连接状态不代表互联网可达。")
    }
    private var fanLabel: String {
        guard let fans = snapshot.fans else { return tr("不可用") }
        guard fans.count > 0 else { return tr("无风扇") }
        let values = fans.speeds.prefix(2).map { $0.map { Int($0.rounded()).formatted() } ?? "—" }.joined(separator: " / ")
        return values + (fans.count > 2 ? " +\(fans.count - 2)" : "") + " RPM"
    }
    private var fanHelp: String {
        guard let fans = snapshot.fans else { return tr("SMC 风扇转速读取不可用；未请求提权或控制风扇。") }
        return tr("SMC 实测，只读转速；按传感器编号排列，未推断左右位置。\n") + fans.speeds.enumerated().map {
            tr("风扇 \($0.offset + 1)：") + ($0.element.map { "\(Int($0.rounded())) RPM" } ?? tr("不可用"))
        }.joined(separator: "\n") + tr("\n0 RPM 是有效停转读数，— 表示读取失败。")
    }

    private var pressureLabel: String {
        switch snapshot.memoryPressure {
        case .normal: tr("压力正常")
        case .warning: tr("压力偏高")
        case .critical: tr("压力很高")
        case nil: tr("压力未知")
        }
    }
    private var pressureColor: Color {
        switch snapshot.memoryPressure {
        case .normal: Theme.green
        case .warning: Color(red: 0.65, green: 0.43, blue: 0.12)
        case .critical: .red
        case nil: Theme.muted
        }
    }
    private var historyLabel: String {
        let samples = monitor.history.samples
        let seconds = Int((samples.last?.time.timeIntervalSince(samples.first?.time ?? Date())) ?? 0)
        return seconds >= 58 ? tr("最近 1 分钟") : tr("已采样 \(seconds) 秒 / 1 分钟")
    }
    private var applicationList: some View {
        VStack(spacing: 0) {
            HStack {
                Text(tr("高占用应用")).font(.system(size: 12, weight: .semibold))
                Spacer()
                sortButton(tr("内存"), value: .memory).frame(width: 70, alignment: .trailing)
                sortButton("CPU", value: .cpu).frame(width: 54, alignment: .trailing)
            }.frame(height: 26)
            if let report = monitor.applications, Date().timeIntervalSince(report.sampledAt) < 12 {
                ForEach(Array(sort.sorted(report.apps).prefix(5))) { item in
                    HStack(spacing: 7) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: item.app.url.path)).resizable().frame(width: 16, height: 16)
                        Text(item.app.name).foregroundStyle(Theme.ink).font(.system(size: 11)).lineLimit(1).truncationMode(.tail).help(item.app.name)
                        Spacer(minLength: 4)
                        Text(item.memory.map { (item.memoryIncomplete ? "≥ " : "") + memoryLabel($0) } ?? "—")
                            .frame(width: 70, alignment: .trailing)
                        Text(item.cpu.map { (item.cpuIncomplete ? "≥ " : "") + String(format: "%.1f%%", $0) } ?? "—")
                            .frame(width: 54, alignment: .trailing).help(tr("100% 表示占满一个 CPU 核；多核合计可超过 100%。"))
                    }.font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.muted).frame(height: 28)
                }
                if report.apps.isEmpty { Text(tr("未识别到可采样的应用")).font(.caption).foregroundStyle(Theme.muted) }
                HStack(spacing: 4) {
                    if report.omissions > 0 { Image(systemName: "info.circle") }
                    Text(report.omissions > 0 ? tr("部分读数") : tr("含已关联子进程"))
                    Spacer()
                    Text(historyLabel)
                }.font(.system(size: 9)).foregroundStyle(Theme.muted).padding(.top, 7)
                    .help(tr("内存为系统归属内存合计；未关联的辅助进程不计入。≥ 表示部分读数；— 表示尚无读数。CPU 多核合计可超过100%。"))
            } else {
                Text(monitor.applications != nil ? tr("应用读数已过期，正在重新采样…") : (monitor.samplingApplications ? tr("正在采样应用…") : tr("暂时无法读取应用进程")))
                    .font(.caption).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private func sortButton(_ title: String, value: ApplicationUsageSort) -> some View {
        Button { sort = value } label: {
            Text(title + (sort == value ? " ↓" : "")).font(.system(size: 11, weight: sort == value ? .semibold : .regular))
                .foregroundStyle(sort == value ? Theme.green : Theme.muted)
        }.buttonStyle(.plain).help(tr("按\(title)占用降序排列"))
    }

    private func memoryLabel(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }

    private var uptime: String {
        let hours = Int(snapshot.uptime / 3600)
        return hours >= 24 ? tr("\(hours / 24)天 \(hours % 24)小时") : tr("\(hours)小时 \(Int(snapshot.uptime / 60) % 60)分钟")
    }

    private func showMain() {
        if let openMainAction { openMainAction() } else { openWindow(id: "main") }
        NSApp.activate(ignoringOtherApps: true)
        dismiss()
    }

    private var temperatureLabel: String {
        guard let reading = snapshot.cpuTemperature, Date().timeIntervalSince(reading.sampledAt) < 6,
              Date().timeIntervalSince(reading.sampledAt) >= 0 else { return tr("温度 —") }
        return "\(Int(reading.celsius.rounded()))°C" + (reading.partial ? "*" : "")
    }
    private var temperatureHelp: String {
        guard let reading = snapshot.cpuTemperature else { return tr("CPU 温度暂不可用：当前芯片未适配或传感器读取失败。") }
        return tr("SMC 实测 CPU 探头平均温度；本次读取 \(reading.sensorCount)/\(reading.expectedSensorCount) 个已映射探头。* 表示部分读数；每 2 秒更新。探头数量不等于 CPU 核数。")
    }

    private func trendMetric(_ title: String, symbol: String, value: String, detail: String, memory: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Label(title, systemImage: symbol).font(.system(size: 11)).foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                Text(memory ? pressureLabel : temperatureLabel)
                    .help(memory ? tr("系统内存压力") : temperatureHelp)
                    .font(.system(size: 9)).foregroundStyle(memory ? pressureColor : Theme.muted).fixedSize()
            }
            HStack(alignment: .firstTextBaseline) {
                Text(value).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 2)
            }
            MetricTrend(samples: monitor.history.samples, memory: memory, color: memory ? pressureColor : Theme.green)
                .frame(height: 24).accessibilityLabel(tr("\(title)最近一分钟实际采样趋势"))
            HStack(spacing: 3) {
                Text(memory ? detail : tr("\(ProcessInfo.processInfo.activeProcessorCount) 核 · 最近 1 分钟")).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }.font(.system(size: 9)).foregroundStyle(Theme.muted)
        }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line, lineWidth: 1) }
            .help(memory ? tr("活跃页、系统锁定与压缩内存占物理内存比例；压力状态来自系统独立信号。") : tr("系统CPU整体利用率，趋势只显示实际采样。"))
    }
    private func meter(_ fraction: Double) -> some View {
        GeometryReader { proxy in
            Capsule().fill(Theme.line)
                .overlay(alignment: .leading) {
                    Capsule().fill(Theme.green.opacity(0.65)).frame(width: proxy.size.width * min(1, max(0, fraction)))
                }
        }.frame(height: 4)
    }

}

private struct MetricTrend: View {
    let samples: [MetricSample]
    let memory: Bool
    let color: Color
    var body: some View {
        Canvas { context, size in
            var guide = Path()
            guide.move(to: CGPoint(x: 0, y: size.height - 1))
            guide.addLine(to: CGPoint(x: size.width, y: size.height - 1))
            context.stroke(guide, with: .color(Theme.muted.opacity(0.16)), lineWidth: 1)
            guard let newest = samples.last?.time else { return }
            var path = Path()
            var previous: Date?
            for sample in samples {
                guard let value = memory ? sample.memory : sample.cpu, value.isFinite else { previous = nil; continue }
                let x = max(0, 1 - newest.timeIntervalSince(sample.time) / 60) * size.width
                let point = CGPoint(x: x, y: 1 + (1 - min(1, max(0, value))) * (size.height - 2))
                if let previous, sample.time.timeIntervalSince(previous) <= 6 { path.addLine(to: point) }
                else { path.move(to: point) }
                previous = sample.time
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}
