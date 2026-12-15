import AppKit
import CleanCore
import Darwin
import SwiftUI

struct LargeFilesPage: View {
    @EnvironmentObject var model: AppModel
    private let home = FileManager.default.homeDirectoryForCurrentUser
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                PageHeading(title: tr("大文件"), subtitle: model.largeReport.map { tr("\($0.items.count) 个扫描结果") } ?? tr("选择范围，找出空间占用"))
                if model.folderScope != nil { Button(tr("重新扫描")) { model.scan() }
                    .disabled(model.busy || model.executing) }
            }.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 12)
            HStack(spacing: 8) {
                ForEach([(tr("下载"), "Downloads"), (tr("桌面"), "Desktop"), (tr("文稿"), "Documents"), (tr("影片"), "Movies")], id: \.1) { title, directory in
                    let url = home.appendingPathComponent(directory, isDirectory: true)
                    Button { model.openLargeScope(url) } label: {
                        Label(title, systemImage: ["Downloads":"arrow.down.circle", "Desktop":"desktopcomputer", "Documents":"doc", "Movies":"film"][directory] ?? "folder").font(.system(size: 12, weight: !model.hiddenStorageMode && model.folderScope == url ? .semibold : .regular))
                            .padding(.horizontal, 10).padding(.vertical, 9)
                            .background(!model.hiddenStorageMode && model.folderScope == url ? Theme.mint : Theme.surface, in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain)
                }
                Button { model.openHiddenStorage() } label: {
                    Label(tr("隐藏文件夹"), systemImage: "eye.slash").font(.system(size: 12, weight: model.hiddenStorageMode ? .semibold : .regular))
                        .padding(.horizontal, 10).padding(.vertical, 9)
                        .background(model.hiddenStorageMode ? Theme.mint : Theme.surface, in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain)
                Button(tr("其他文件夹…")) { model.chooseFolder() }.buttonStyle(.borderless).font(.system(size: 12))
                Spacer(minLength: 0)
            }.disabled(model.busy || model.executing).padding(.horizontal, 24)
            if model.folderScope != nil {
            HStack(spacing: 8) {
                if model.hiddenStorageMode, let scope = model.folderScope, scope != home {
                    Button { model.openHiddenStorage(scope.deletingLastPathComponent()) } label: { Image(systemName: "arrow.up") }
                        .buttonStyle(.borderless).help(tr("上一级")).disabled(model.busy || model.executing)
                }
                Text(model.folderScope.map { $0.path.replacingOccurrences(of: home.path, with: "~") } ?? tr("尚未选择扫描范围"))
                    .lineLimit(1).truncationMode(.middle).help(model.folderScope?.path ?? "")
                Spacer(minLength: 8)
                if let report = model.largeReport {
                    Text((model.busy ? tr("扫描中") : report.cancelled ? tr("未完成") : tr("扫描于")) + " " + report.scannedAt.formatted(date: .omitted, time: .shortened))
                        .fixedSize().help(tr("复用本次启动内的扫描快照；需要最新结果时点击重新扫描。处理前仍会重新核对文件身份。"))
                }
            }.font(.system(size: 11)).foregroundStyle(Theme.muted).padding(.horizontal, 24).padding(.vertical, 10)
            HStack(spacing: 10) {
                TextField(model.hiddenStorageMode ? tr("搜索文件夹或文件") : tr("搜索文件名"), text: $model.largeQuery).textFieldStyle(.roundedBorder).frame(minWidth: 130)
                if model.hiddenStorageMode {
                    Text(tr("全部大小 · 实际占用")).font(.system(size: 11)).foregroundStyle(Theme.muted)
                } else {
                    Picker(tr("最小大小"), selection: $model.minimumBytes) {
                    ForEach(Preferences.thresholds, id: \.self) { Text("≥ " + formatBytes($0)).tag($0) }
                    }.labelsHidden().frame(width: 105)
                Picker(tr("文件类型"), selection: $model.largeType) {
                    ForEach(LargeFileType.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
                }.labelsHidden().frame(width: 125)
                }
                Picker(tr("排序"), selection: $model.largeSort) {
                    ForEach(LargeFileSort.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
                }.labelsHidden().frame(width: 110)
            }.font(.system(size: 12)).disabled(model.busy || model.executing).padding(.horizontal, 24).padding(.bottom, 10)
            Theme.line.frame(height: 1)
            }
            if model.largeReport == nil {
                VStack(spacing: 12) {
                    Image(systemName: "doc.text.magnifyingglass").font(.system(size: 30, weight: .light)).foregroundStyle(Theme.green)
                    Text(model.busy ? tr("正在读取文件元数据…") : tr("从一个常用文件夹开始")).font(.system(size: 17, weight: .medium))
                    Text(tr("常用范围查找大文件；隐藏文件夹按目录占用逐层查看。"))
                        .font(.callout).foregroundStyle(Theme.muted)
                    if !model.busy { PrimaryButton(title: tr("选择文件夹…")) { model.chooseFolder() } }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        HStack {
                            Text(model.hiddenStorageMode ? tr("文件夹与文件") : tr("文件名")); Spacer(); Text(tr("大小")).frame(width: 86, alignment: .trailing)
                            Text(tr("修改日期")).frame(width: 90, alignment: .trailing)
                        }.font(.system(size: 10)).foregroundStyle(Theme.muted).padding(.leading, 70).padding(.trailing, 20).frame(height: 28)
                        if model.largeItems.isEmpty {
                            Text(model.busy ? tr("继续扫描中…") : tr("当前筛选下没有文件"))
                                .font(.callout).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(model.largeItems) { item in LargeFileRow(item: item) }
                                }.padding(.horizontal, 12)
                            }
                        }
                        HStack {
                            Text(tr("显示 \(model.largeItems.count) 项"))
                            Spacer()
                            Text(model.hiddenStorageMode ? tr("按实际占用排序 · 隐藏内容仅供查看") : tr("大小不代表可删除 · 修改时间不代表使用时间"))
                        }.font(.system(size: 10)).foregroundStyle(Theme.muted).padding(12)
                    }.frame(maxWidth: .infinity)
                    Theme.line.frame(width: 1)
                    LargeFileInspector(item: model.focusedLargeItem).frame(width: 236).frame(maxHeight: .infinity).background(Theme.surface)
                }
                if model.hiddenStorageMode {
                    HStack {
                        Label(tr("隐藏目录可能包含配置、凭据和工作内容，不能直接删除"), systemImage: "lock")
                        Spacer()
                        if let count = model.largeReport?.issues.count, count > 0 {
                            Button(tr("读取遗漏 · \(count)")) { model.showIssues = true }.buttonStyle(.borderless)
                        }
                    }.font(.system(size: 11)).foregroundStyle(Theme.muted).padding(14)
                } else { SelectionFooter(title: tr("查看处理清单")) }
            }
        }
        .onChange(of: model.largeQuery) { _, _ in model.selected.removeAll() }
        .onChange(of: model.largeType) { _, _ in model.selected.removeAll() }
    }
}

private struct LargeFileRow: View {
    @EnvironmentObject var model: AppModel
    let item: ScanItem
    var body: some View {
        HStack(spacing: 8) {
            if item.canSelect {
                Toggle(tr("选择 \(item.name)"), isOn: Binding(get: { model.selected.contains(item.id) }, set: { _ in model.toggle(item) }))
                    .labelsHidden().toggleStyle(.checkbox).disabled(model.busy || model.executing).frame(width: 16)
            } else {
                Image(systemName: "lock").font(.system(size: 11)).foregroundStyle(Theme.muted).frame(width: 16)
                    .help(item.restriction.map(tr) ?? tr("读取不完整，不能处理"))
            }
            Button { model.focusedLargeID = item.id } label: {
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable().frame(width: 18, height: 18)
                    Text(item.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    Text((item.measurement.complete ? "" : "≥ ") + formatBytes(LargeFileResults.displayBytes(item))).monospacedDigit().frame(width: 86, alignment: .trailing)
                    Text(Date(timeIntervalSince1970: Double(item.stamp.modified)).formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(L10n.locale)))
                        .frame(width: 90, alignment: .trailing)
                }.font(.system(size: 11)).contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.url.path)
        }.padding(.horizontal, 8).frame(height: 40)
            .background(model.focusedLargeID == item.id ? Theme.mint.opacity(0.75) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contextMenu {
                if model.hiddenStorageMode, item.stamp.mode & UInt32(S_IFMT) == UInt32(S_IFDIR) {
                    Button(tr("查看内容")) { model.openHiddenStorage(item.url) }
                }
                Button(tr("快速预览")) { model.previewLarge(item) }
                Button(tr("在 Finder 中显示")) { model.reveal(item.url) }
            }
    }
}

private struct LargeFileInspector: View {
    @EnvironmentObject var model: AppModel
    let item: ScanItem?
    @State private var previewURL: URL?
    @State private var previewError: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let item {
                Text(item.name).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                if model.hiddenStorageMode {
                    Image(systemName: item.stamp.mode & UInt32(S_IFMT) == UInt32(S_IFDIR) ? "folder" : "doc").font(.system(size: 28, weight: .light)).foregroundStyle(Theme.muted)
                } else if let previewURL { NativeFilePreview(url: previewURL).frame(maxWidth: .infinity).frame(height: 170) }
                else { Text(previewError ?? tr("准备预览…")).font(.caption).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).frame(height: 170) }
                Text(formatBytes(LargeFileResults.displayBytes(item)) + (model.hiddenStorageMode ? tr(" · 实际占用") : " · " + item.url.pathExtension.uppercased())).font(.system(size: 11)).foregroundStyle(Theme.muted)
                Text(item.url.path).font(.system(size: 10)).foregroundStyle(Theme.muted).textSelection(.enabled).lineLimit(3).truncationMode(.middle)
                if let restriction = item.restriction { Label(tr("受保护，仅供查看"), systemImage: "lock").font(.caption).help(tr(restriction)) }
                if model.hiddenStorageMode, item.stamp.mode & UInt32(S_IFMT) == UInt32(S_IFDIR) {
                    Button(tr("查看内容")) { model.openHiddenStorage(item.url) }.font(.system(size: 12))
                }
                HStack {
                    if !model.hiddenStorageMode { Button(tr("快速预览")) { model.previewLarge(item) }.disabled(previewURL == nil) }
                    Button("Finder") { model.reveal(item.url) }
                }.font(.system(size: 11))
                Spacer(minLength: 0)
            } else {
                Spacer()
                Image(systemName: "doc.viewfinder").font(.system(size: 25, weight: .light)).foregroundStyle(Theme.muted)
                Text(model.hiddenStorageMode ? tr("点选项目查看详情") : tr("点选文件查看预览")).font(.callout).foregroundStyle(Theme.muted)
                Text(model.hiddenStorageMode ? tr("文件夹可逐层查看，也可在 Finder 打开") : tr("勾选框用于加入处理清单")).font(.caption).foregroundStyle(Theme.muted)
                Spacer()
            }
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .onChange(of: item?.id, initial: true) { _, _ in
                previewURL = nil; previewError = nil
                guard let item else { return }
                if model.hiddenStorageMode {
                    previewError = tr("仅查看文件元数据；可通过 Finder 核对内容。")
                    return
                }
                do { previewURL = try FilePreview.validatedURL(item) }
                catch { previewError = error.localizedDescription }
            }
    }
}
