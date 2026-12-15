import AppKit
import CleanCore
import SwiftUI

struct ConfirmationView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let plan: CleanupPlan
    @State private var runningReason: String?
    @State private var checkingRunning = true
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeading(title: plan.uninstalledApplication != nil ? tr("核对残留清理清单") : (model.droppedApplicationURL != nil ? tr("核对快捷卸载清单") : tr("核对清单")), symbol: "checklist")
            if plan.uninstalledApplication != nil {
                Text(tr("仅处理本次重新扫描并勾选的缓存；正式版、共用目录和个人数据保持保护。"))
                    .font(.caption).foregroundStyle(Theme.muted)
            } else if model.droppedApplicationURL != nil {
                Text(tr("已选应用本体与可处理的缓存、日志；个人数据保留。"))
                    .font(.caption).foregroundStyle(Theme.muted)
                if !model.allIssues.isEmpty {
                    Text(tr("有 \(model.allIssues.count) 处读取遗漏，仅列出本次可处理项目。"))
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            }
            if let runningReason {
                Label(tr(runningReason), systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(Theme.ink).textSelection(.enabled)
            } else if checkingRunning {
                Text(tr("正在检查应用与后台任务…")).font(.caption).foregroundStyle(Theme.muted)
            }
            Text(tr("\(plan.items.count) 项 · \(formatBytes(plan.bytes))")).font(.title3.monospacedDigit())
            Text(tr("以下项目将移入废纸篓。空间不会因此立即释放；不会永久删除，也不会自动清空废纸篓。"))
                .font(.callout).foregroundStyle(Theme.muted)
            if plan.items.contains(where: { $0.kind == .application && AdministratorTrash.requiresAdministrator($0.url) }) {
                Text(tr("其中有管理员安装的应用。确认后会要求输入开机密码，然后移入废纸篓。"))
                    .font(.callout).foregroundStyle(Theme.ink)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(plan.items) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack { Text(tr(item.owner) + " · " + tr(item.kind.label)).font(.headline); Spacer(); Text(item.sizeLabel).monospacedDigit() }
                            Text(item.url.path).font(.system(size: 12, design: .monospaced)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            Text(tr(item.explanation)).font(.caption).foregroundStyle(Theme.muted)
                        }.padding(13).panelSurface()
                    }
                }
            }
            Label(tr("执行前会重新核对内容。正在运行或内容变化的项目会跳过。属于管理员的应用会再要求输入开机密码。"), systemImage: "info.circle")
                .font(.caption).foregroundStyle(Theme.muted)
            HStack {
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                if model.droppedApplicationURL != nil && plan.uninstalledApplication == nil { Button(tr("调整选择")) { dismiss() } }
                Spacer()
                Button(role: .destructive) { model.execute() } label: { Label(tr("移入废纸篓"), systemImage: "trash") }.buttonStyle(.borderedProminent).controlSize(.large).tint(.red)
                    .disabled(checkingRunning || runningReason != nil)
            }
        }.task {
            while !Task.isCancelled {
                let items = plan.items
                let reason = await Task.detached(priority: .utility) {
                    RunningApplicationGuard.blockingReason(for: items)
                }.value
                guard !Task.isCancelled else { return }
                runningReason = reason; checkingRunning = false
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
            .padding(30).frame(width: 680, height: 520).background(Theme.background).foregroundStyle(Theme.ink).tint(Theme.green)
    }
}

struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                SheetHeading(title: tr("清理记录"), symbol: "clock.arrow.circlepath"); Spacer()
                Button(tr("完成")) { model.showHistory = false }.keyboardShortcut(.cancelAction).disabled(model.executing)
            }
            Text(tr("记录仅保存在本机。恢复不会覆盖原位置已有文件；废纸篓被清空后无法通过此处恢复。"))
                .font(.callout).foregroundStyle(Theme.muted)
            if model.histories.isEmpty {
                Label(tr("还没有处理记录。"), systemImage: "clock.badge.checkmark").font(.headline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(model.histories) { session in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(session.date.formatted(.dateTime.month().day().year().hour().minute().locale(L10n.locale))).font(.headline)
                                Text(tr("移入废纸篓（记录值）：\(formatBytes(session.movedBytes))")).font(.callout)
                                if let before = session.availableBefore, let after = session.availableAfter {
                                    Text(tr("可用空间观测：\(formatBytes(before)) → \(formatBytes(after))（可能受其他活动影响）")).font(.caption).foregroundStyle(Theme.muted)
                                } else { Text(tr("可用空间观测未知")).font(.caption).foregroundStyle(Theme.muted) }
                                ForEach(session.records) { record in
                                    HStack(alignment: .top) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(record.name).font(.callout.weight(.medium))
                                            Text(tr(record.status) + " · " + tr(record.detail)).font(.caption).foregroundStyle(Theme.muted)
                                            Text(record.originalURL.path).font(.system(size: 10)).foregroundStyle(Theme.muted).textSelection(.enabled)
                                        }
                                        Spacer()
                                        if record.status == "已移入废纸篓" {
                                            if record.originalURL.pathExtension == "app" {
                                                Button(tr("复扫并清理残留")) { model.prepareLeftoverCleanup(session, record: record) }.disabled(model.executing || model.busy)
                                            }
                                            Button(tr("恢复")) { model.restore(session, record: record) }.disabled(model.executing)
                                            if let url = record.trashURL { Button(tr("查看")) { model.reveal(url) } }
                                        }
                                    }.padding(12).panelSurface()
                                }
                                ForEach(session.leftovers ?? []) { review in LeftoverReviewView(review: review) }
                                Divider()
                            }
                        }
                    }
                }
            }
        }.padding(30).frame(width: 740, height: 560).background(Theme.background).foregroundStyle(Theme.ink)
    }
}

struct LeftoverReviewView: View {
    @EnvironmentObject var model: AppModel
    let review: LeftoverSnapshot
    @State private var expanded = true
    var body: some View {
        DisclosureGroup(tr("卸载后复扫 · ") + review.appName, isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text(review.cancelled ? tr("复扫未完成，仅显示部分结果") : tr("扫描范围内的阶段结果，不代表全盘无残留"))
                    .font(.caption).foregroundStyle(Theme.muted)
                ForEach(DataDisposition.allCases, id: \.self) { disposition in
                    let entries = review.items.filter { $0.disposition == disposition }
                    if !entries.isEmpty {
                        Text(tr(disposition.label)).font(.callout.weight(.semibold))
                        if disposition == .otherVersion || disposition == .unverified, let detail = entries.first?.detail {
                            Text(tr(detail)).font(.caption).foregroundStyle(Theme.muted)
                        }
                        ForEach(entries, id: \.path) { entry in
                            HStack {
                                Text(entry.path).font(.caption).lineLimit(1).help(entry.path + "\n" + tr(entry.detail))
                                Spacer()
                                Text((entry.complete ? "" : tr("至少 ")) + formatBytes(entry.bytes)).font(.caption.monospacedDigit())
                                Button(tr("查看")) { model.reveal(URL(fileURLWithPath: entry.path)) }
                            }
                        }
                    }
                }
                if review.items.isEmpty { Text(tr("本次范围内未发现关联文件。没有自动清理其他数据。")) }
                Text(tr("父目录已含下方缓存，不重复相加。复扫不自动删除，也不生成可直接执行的清单。"))
                    .font(.caption).foregroundStyle(Theme.muted)
                if !review.issues.isEmpty {
                    DisclosureGroup(tr("范围与遗漏 · \(review.issues.count)")) {
                        ForEach(review.issues, id: \.self) { issue in Text(tr(issue)).font(.caption).foregroundStyle(Theme.muted) }
                    }.font(.caption)
                }
            }.padding(.top, 8)
        }

    }
}

struct LeftoverSelectionView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let review: LeftoverCleanupReview
    @State private var selected = Set<String>()
    private var eligible: [ScanItem] { review.report.items.filter(\.canSelect) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeading(title: tr("清理残留 · ") + review.appName, symbol: "arrow.triangle.2.circlepath")
            Text(tr("已根据原卸载记录重新核对。只勾选你决定清理的缓存，下一步仍需确认精确路径。"))
                .font(.caption).foregroundStyle(Theme.muted)
            if review.report.cancelled { Text(tr("本次复扫未完成，请重新扫描后处理。")).font(.callout) }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("可清缓存 · \(eligible.count) 项")).font(.headline)
                    if eligible.isEmpty { Text(tr("本次未发现可安全选择的缓存；保留的数据不会自动移除。")).font(.caption) }
                    ForEach(eligible) { item in
                        HStack(spacing: 10) {
                            Toggle(item.name, isOn: Binding(get: { selected.contains(item.id) }, set: { value in
                                if value { selected.insert(item.id) } else { selected.remove(item.id) }
                            })).toggleStyle(.checkbox)
                            Spacer()
                            Text(item.sizeLabel).monospacedDigit()
                        }.font(.callout)
                        Text(item.url.path).font(.caption).foregroundStyle(Theme.muted).textSelection(.enabled)
                        Divider()
                    }
                    ForEach(DataDisposition.allCases.filter { $0 != .cache }, id: \.self) { disposition in
                        let items = review.report.items.filter { $0.disposition == disposition }
                        if !items.isEmpty {
                            DisclosureGroup(tr(disposition.label) + tr(" · \(items.count) 项")) {
                                ForEach(items) { item in
                                    HStack {
                                        Image(systemName: "lock"); Text(item.url.path).lineLimit(1).help(item.url.path + "\n" + tr(item.explanation))
                                        Spacer(); Text(item.sizeLabel).monospacedDigit()
                                    }.font(.caption).foregroundStyle(Theme.muted).padding(.vertical, 3)
                                }
                            }.font(.callout)
                        }
                    }
                    if !review.report.issues.isEmpty {
                        DisclosureGroup(tr("范围与遗漏 · \(review.report.issues.count)")) {
                            ForEach(review.report.issues, id: \.self) { Text(tr($0)).font(.caption).foregroundStyle(Theme.muted) }
                        }.font(.caption)
                    }
                }.padding(14).panelSurface()
            }
            HStack {
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Text(tr("已选 \(selected.count) 项")).font(.caption)
                PrimaryButton(title: tr("核对清理清单")) { model.confirmLeftoverSelection(review, ids: selected) }
                    .disabled(selected.isEmpty || review.report.cancelled || model.executing)
            }
        }.padding(24).frame(width: 720, height: 550).background(Theme.background).foregroundStyle(Theme.ink).tint(Theme.green)
    }
}
