import AppKit
import CleanCore
import SwiftUI
import UniformTypeIdentifiers

enum Page: String, CaseIterable, Identifiable {
    case overview = "概览", clean = "清理", applications = "应用", large = "大文件", ai = "AI 工具", reports = "报告"
    var id: String { rawValue }
}

@MainActor final class AppModel: ObservableObject {
    @Published var page: Page = .overview { didSet { if oldValue != page { selected.removeAll() } } }
    @Published var overviewCatalog: ApplicationCatalog?
    @Published var overviewLoading = false
    @Published var storageDashboard: StorageDashboard?
    @Published var dashboardError: String?
    @Published private(set) var dashboardIssues: [String] = []
    private var dashboardStore: DashboardStore?
    @Published var applicationCategory: ApplicationCategory?
    @Published var cleanupReport: ScanReport?
    @Published var appsReport: ScanReport?
    @Published var largeReport: ScanReport?
    @Published var largeQuery = ""
    @Published var hiddenStorageMode = false
    @Published var largeType: LargeFileType = .all
    @Published var largeSort: LargeFileSort = .size
    @Published var focusedLargeID: String?
    private var largeCache: [String: ScanReport] = [:]
    private var largeCacheOrder: [String] = []
    @Published var busy = false
    @Published var executing = false
    @Published var stage = ""
    @Published var scanProgress: ScanProgress?
    @Published var selected = Set<String>()
    @Published var droppedApplicationURL: URL?
    @Published var dropFeedback: String?
    @Published var selectedAppID: String?
    @Published var selectedTool = "Codex"
    @Published var query = ""
    @Published var disk = DiskSpace.read()
    @Published var leftoverReview: LeftoverCleanupReview?
    private var pendingLeftoverReview: LeftoverCleanupReview?
    private var pendingLeftoverPlan: CleanupPlan?
    @Published var plan: CleanupPlan?
    @Published var histories: [CleanupSession] = []
    @Published var showHistory = false
    @Published var showSettings = false
    @Published var message: String?
    @Published var showIssues = false
    @Published var folderScope: URL?
    @Published var showAllAITools = false { didSet { preferences.showAllAITools = showAllAITools } }
    @Published var minimumBytes: Int64 = 100_000_000 {
        didSet {
            preferences.minimumBytes = minimumBytes
            if oldValue != minimumBytes { selected.removeAll(); focusedLargeID = nil }
        }
    }
    @Published var applicationSort: ApplicationSort = .size { didSet { preferences.applicationSort = applicationSort } }
    @Published var usageData = UsageArchive()
    @Published var usageStatus = "统计未开启"
    @Published var usageError: String?
    @Published var usageTrackingEnabled = false {
        didSet { preferences.usageTrackingEnabled = usageTrackingEnabled; usageTracker?.setEnabled(usageTrackingEnabled) }
    }
    @Published var language: AppLanguage = .system {
        didSet {
            guard oldValue != language else { return }
            preferences.appLanguage = language.rawValue
            StatusItemController.shared.updateTooltip()
        }
    }
    private var usageTracker: AppUsageTracker?
    private var cancellation: ScanCancellation?
    private var generation = UUID()
    private let preferences: Preferences
    let store: HistoryStore
    let scanner: CleanCore.Scanner

    init() {
        let defaults = UISmoke.outputDirectory == nil ? UserDefaults.standard : UserDefaults(suiteName: "MoonClean.UISmoke")!
        if UISmoke.outputDirectory != nil { defaults.removePersistentDomain(forName: "MoonClean.UISmoke") }
        preferences = Preferences(defaults: defaults)
        L10n.defaults = defaults
        if let fixture = UISmoke.fixtureRoot {
            scanner = CleanCore.Scanner(home: fixture, applicationsDirectories: [fixture.appendingPathComponent("Applications")])
            store = HistoryStore(directory: fixture.appendingPathComponent("history"))
        } else {
            scanner = CleanCore.Scanner()
            store = HistoryStore()
        }
        showAllAITools = preferences.showAllAITools
        minimumBytes = preferences.minimumBytes
        applicationSort = preferences.applicationSort
        let dashboardStore = DashboardStore(directory: store.directory.deletingLastPathComponent().appendingPathComponent("Overview"))
        self.dashboardStore = dashboardStore
        if UISmoke.outputDirectory == nil {
            do { storageDashboard = try dashboardStore.load() }
            catch { dashboardError = "上次看板读取失败，请重新扫描。" }
        }
        reloadHistory()
        let usageStore = UsageStore(directory: store.directory.deletingLastPathComponent().appendingPathComponent("Usage"))
        let tracker = AppUsageTracker(store: usageStore)
        usageTracker = tracker; usageData = tracker.archive; usageError = tracker.error
        tracker.onChange = { [weak self] archive, error, status in
            self?.usageData = archive; self?.usageError = error; self?.usageStatus = status
            if error != nil, self?.usageTrackingEnabled == true { self?.usageTrackingEnabled = false }
        }
        usageTrackingEnabled = UISmoke.outputDirectory == nil && preferences.usageTrackingEnabled && tracker.error == nil
        if usageTrackingEnabled { tracker.setEnabled(true) }
        language = AppLanguage(rawValue: preferences.appLanguage) ?? .system
    }

    var hasAI: Bool {
        showAllAITools || [".codex", ".claude"].contains {
            FileManager.default.fileExists(atPath: scanner.home.appendingPathComponent($0).path)
        }
    }
    var pages: [Page] { Page.allCases.filter { $0 != .ai || hasAI } }
    var apps: [ApplicationEntry] {
        let filtered = (appsReport?.applications ?? []).filter {
            (applicationCategory == nil || $0.category == applicationCategory) &&
            (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.bundleID.localizedCaseInsensitiveContains(query))
        }
        return filtered.sorted {
            switch applicationSort {
            case .size: return $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes
            case .name: return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            case .lastUsed: return ascendingKnown(lastUse($0)?.date, lastUse($1)?.date, fallback: $0.id < $1.id)
            case .useCount: return ascendingKnown(usageSummary($0)?.activations, usageSummary($1)?.activations, fallback: $0.id < $1.id)
            case .useTime: return ascendingKnown(usageSummary($0)?.seconds, usageSummary($1)?.seconds, fallback: $0.id < $1.id)
            }
        }
    }
    private func ascendingKnown<T: Comparable>(_ a: T?, _ b: T?, fallback: Bool) -> Bool {
        if a == b { return fallback }
        guard let a else { return false }
        guard let b else { return true }
        return a < b
    }
    func usageSummary(_ app: ApplicationEntry) -> UsageDay? {
        usageData.summary(for: UsageApp(bundleID: app.bundleID, url: app.url), at: Date())
    }
    func lastUse(_ app: ApplicationEntry) -> (date: Date, source: String)? {
        lastUse(bundleID: app.bundleID, url: app.url, systemDate: app.systemLastUsed)
    }
    func lastUse(_ app: ApplicationIdentity) -> (date: Date, source: String)? {
        lastUse(bundleID: app.bundleID, url: app.url, systemDate: app.systemLastUsed)
    }
    private func lastUse(bundleID: String, url: URL, systemDate: Date?) -> (date: Date, source: String)? {
        let key = UsageApp(bundleID: bundleID, url: url).id
        let observed = usageData.records[key]?.lastObserved.flatMap { $0 <= Date() ? $0 : nil }
        if let observed, systemDate == nil || observed >= systemDate! { return (observed, "本机观测") }
        return systemDate.map { ($0, "系统记录") }
    }
    func refreshOverview() {
        guard !overviewLoading else { return }
        overviewLoading = true
        let scanner = scanner
        Task {
            overviewCatalog = await Task.detached(priority: .utility) {
                scanner.applicationCatalog(cancellation: ScanCancellation())
            }.value
            overviewLoading = false; disk = DiskSpace.read()
        }
    }
    private func invalidateDashboard() {
        storageDashboard = nil; dashboardIssues = []; dashboardError = "文件已发生变动，请重新扫描看板。"
        do { try dashboardStore?.invalidate() }
        catch { dashboardError = "旧看板作废记录失败，下次启动请重新扫描。" }
    }
    func refreshStorageDashboard() {
        guard !busy, !executing, plan == nil else { return }
        let ticket = UUID(); generation = ticket
        let token = ScanCancellation(); cancellation = token; busy = true; scanProgress = nil
        stage = "正在测量应用占用与缓存…"
        let scanner = scanner
        let progress: ScanProgressHandler = { [weak self] update in
            Task { @MainActor in
                guard let self, self.busy, self.generation == ticket else { return }
                self.stage = "正在检查 " + update.current
                self.scanProgress = update
            }
        }
        Task {
            let (catalog, apps, cleanup) = await Task.detached(priority: .utility) {
                let catalog = scanner.applicationCatalog(cancellation: token)
                let apps = scanner.applications(cancellation: token, progress: progress)
                let cleanup = scanner.cleanup(cancellation: token, progress: progress)
                return (catalog, apps, cleanup)
            }.value
            guard generation == ticket else { return }
            let dates = Dictionary(uniqueKeysWithValues: catalog.applications.compactMap { app in
                lastUse(app).map { (app.url.path, $0.date) }
            })
            let snapshot = StorageDashboard(catalog: catalog, applications: apps, cleanup: cleanup, lastUsed: dates)
            storageDashboard = snapshot; overviewCatalog = catalog
            dashboardIssues = catalog.issues + apps.issues + cleanup.issues
            appsReport = apps; cleanupReport = cleanup; droppedApplicationURL = nil
            selected.removeAll(); selectedAppID = apps.applications.first?.id
            busy = false; cancellation = nil; stage = ""; disk = DiskSpace.read()
            dashboardError = nil
            if UISmoke.outputDirectory == nil {
                do { try dashboardStore?.save(snapshot) }
                catch { dashboardError = "本次结果已显示，但看板保存失败。" }
            }
        }
    }
    func ensureOverview() { if overviewCatalog == nil { refreshOverview() } }
    func openApplications(category: ApplicationCategory? = nil, app: ApplicationIdentity? = nil) {
        guard !busy, !executing else { return }
        page = .applications; applicationCategory = category; query = ""
        if let app { selectedAppID = app.url.path }
        if appsReport == nil || droppedApplicationURL != nil || appsReport?.cancelled == true { scan() }
        else if app == nil { selectedAppID = apps.first?.id }
    }
    func chooseApplication() {
        guard canReviewDrop else { return }
        let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false; panel.allowedContentTypes = [.applicationBundle]
        panel.treatsFilePackagesAsDirectories = false; panel.directoryURL = scanner.applicationsDirectories.first
        panel.message = "选择一个应用，分析后核对卸载清单。"
        if panel.runModal() == .OK, let url = panel.url { reviewDroppedApplication([url]) }
    }

    var largeItems: [ScanItem] {
        LargeFileResults.filter(largeReport?.items ?? [], minimumBytes: hiddenStorageMode ? 0 : minimumBytes,
                               query: largeQuery, type: largeType, sort: largeSort)
    }
    var focusedLargeItem: ScanItem? { largeItems.first { $0.id == focusedLargeID } }
    func openHiddenStorage(_ url: URL? = nil) {
        openLargeScope(url ?? scanner.home, hidden: true)
    }
    func openLargeScope(_ url: URL, hidden: Bool = false) {
        guard !busy, !executing else { return }
        page = .large; hiddenStorageMode = hidden
        folderScope = url.standardizedFileURL; selected.removeAll(); focusedLargeID = nil
        largeQuery = ""; largeType = .all; largeSort = .size
        if let cached = largeCache[(hidden ? "hidden:" : "files:") + folderScope!.path], !cached.cancelled { largeReport = cached }
        else { largeReport = nil; scan() }
    }
    private func cacheLarge(_ report: ScanReport, scope: URL) {
        let key = (hiddenStorageMode ? "hidden:" : "files:") + scope.standardizedFileURL.path
        largeCacheOrder.removeAll { $0 == key }; largeCacheOrder.append(key)
        largeCache[key] = report
        while largeCacheOrder.count > 4 { largeCache.removeValue(forKey: largeCacheOrder.removeFirst()) }
    }
    private func invalidateLarge() {
        largeReport = nil; largeCache.removeAll(); largeCacheOrder.removeAll(); focusedLargeID = nil
    }
    func previewLarge(_ item: ScanItem) {
        do { try FilePreview.shared.show(item) }
        catch { message = error.localizedDescription }
    }

    var selectedApp: ApplicationEntry? { appsReport?.applications.first { $0.id == selectedAppID } }
    var aiItems: [ScanItem] { (cleanupReport?.items ?? []).filter { $0.owner == selectedTool } }
    var cleanItems: [ScanItem] { (cleanupReport?.items ?? []).filter { $0.kind.actionable } }
    var visibleItems: [ScanItem] {
        switch page {
        case .overview, .reports: []
        case .clean: cleanItems
        case .applications: selectedApp?.items ?? []
        case .large: largeItems
        case .ai: aiItems
        }
    }
    var selection: [ScanItem] { visibleItems.filter { selected.contains($0.id) && $0.canSelect } }
    var selectionBytes: Int64 { selection.reduce(0) { $0 + $1.measurement.bytes } }
    var activeReport: ScanReport? {
        switch page { case .overview, .reports: nil; case .clean, .ai: cleanupReport; case .applications: appsReport; case .large: largeReport }
    }
    var allIssues: [String] {
        if page == .overview {
            if !dashboardIssues.isEmpty { return dashboardIssues }
            if let snapshot = storageDashboard, snapshot.issues > 0 {
                return ["上次看板扫描记录了 \(snapshot.issues) 处读取遗漏。详细路径未保存在汇总中，请更新看板查看。"]
            }
            return overviewCatalog?.issues ?? []
        }
        guard let report = activeReport else { return [] }
        return report.issues + report.items.filter { !$0.measurement.complete }.map { "读取不完整，仅显示已测量部分：" + $0.url.path }
    }

    func toggle(_ item: ScanItem) {
        guard item.canSelect, !busy, !executing else { return }
        if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
    }
    func scan() {
        if page == .reports { return }
        if page == .overview { refreshStorageDashboard(); return }
        guard !busy, !executing else { return }
        if page == .large, folderScope == nil { chooseFolder(); return }
        droppedApplicationURL = nil
        let target = page
        let scope = folderScope
        let hidden = hiddenStorageMode
        let token = ScanCancellation()
        let ticket = UUID(); generation = ticket
        cancellation = token; busy = true; scanProgress = nil; selected.removeAll()
        switch target { case .overview, .reports: break; case .clean, .ai: cleanupReport = nil; case .applications: appsReport = nil; case .large: largeReport = nil }
        stage = target == .applications ? "正在读取应用与精确关联文件…" : "正在统计文件元数据，较大目录可能需要一些时间…"
        let scanner = scanner
        let threshold = Preferences.thresholds.min() ?? 100_000_000
        let progress: ScanProgressHandler = { [weak self] update in
            Task { @MainActor in
                guard let self, self.busy, self.generation == ticket else { return }
                if let previous = self.scanProgress, update.completed < previous.completed { return }
                self.scanProgress = update
                let counts = update.entriesChecked > 0 ? " · 已检查 \(update.entriesChecked) 个目录项" : ""
                self.stage = token.isCancelled ? "正在停止，保留部分结果…" : "正在扫描 \(update.current)" + counts
                self.accept(update.partialReport, for: target)
            }
        }
        Task {
            let report = await Task.detached(priority: .utility) {
                switch target {
                case .overview, .reports: ScanReport()
                case .clean, .ai: scanner.cleanup(cancellation: token, progress: progress)
                case .applications: scanner.applications(cancellation: token, progress: progress)
                case .large: hidden ? scanner.hiddenStorage(in: scope!, cancellation: token, progress: progress) : scanner.largeFiles(in: scope!, cancellation: token, minimumBytes: threshold, progress: progress)
                }
            }.value
            guard generation == ticket else { return }
            accept(report, for: target)
            if target == .large, let scope { cacheLarge(report, scope: scope) }
            if target == .applications, !apps.contains(where: { $0.id == selectedAppID }) {
                selectedAppID = apps.first?.id
            }
            disk = DiskSpace.read(); busy = false; cancellation = nil; stage = ""
        }
    }
    var canReviewDrop: Bool {
        !busy && !executing && plan == nil && leftoverReview == nil && !showSettings && !showHistory && !showIssues && message == nil
    }
    var dropBlockedReason: String {
        if executing { return "正在处理文件，请完成后再拖入。" }
        if busy { return "正在扫描，请等待完成或先点停止。" }
        return "请先关闭当前清单、设置或提示，再拖入应用。"
    }
    @discardableResult func receiveNativeApplicationDrop(_ pasteboard: NSPasteboard) -> Bool {
        guard canReviewDrop else { dropFeedback = dropBlockedReason; return false }
        let urls = ApplicationDropHostingView.urls(from: pasteboard)
        guard urls.count == 1 else {
            dropFeedback = "未读到单个应用，请从 Finder 重新拖入。"
            message = dropFeedback; return false
        }
        dropFeedback = nil
        reviewDroppedApplication(urls)
        return busy
    }
    @discardableResult func receiveApplicationDrop(_ providers: [NSItemProvider]) -> Bool {
        guard canReviewDrop else { dropFeedback = dropBlockedReason; return false }
        guard providers.count == 1, let provider = providers.first,
              provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else {
            message = "请从 Finder 一次拖入一个已安装的应用。"; return false
        }
        let ticket = UUID(); generation = ticket
        let token = ScanCancellation(); cancellation = token
        busy = true; scanProgress = nil; stage = "正在接收拖入的应用…"
        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { [weak self] data, error in
            Task { @MainActor in
                guard let self, self.busy, self.generation == ticket else { return }
                self.busy = false; self.stage = ""; self.cancellation = nil
                guard !token.isCancelled else { return }
                guard error == nil, let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                    self.message = "无法读取拖入的应用，请从 Finder 的应用程序文件夹重新拖入。"; return
                }
                self.reviewDroppedApplication([url])
            }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, self.busy, self.generation == ticket else { return }
            token.cancel(); self.busy = false; self.stage = ""; self.cancellation = nil
            self.message = "接收拖入内容超时，请重新拖入应用。"
        }
        return true
    }
    func reviewDroppedApplication(_ urls: [URL]) {
        guard canReviewDrop else { dropFeedback = dropBlockedReason; return }
        do {
            let identity = try scanner.droppedApplication(urls)
            page = .applications; query = ""; applicationCategory = nil; selected.removeAll(); appsReport = nil
            droppedApplicationURL = identity.url; selectedAppID = identity.url.path
            generation = UUID()
            let token = ScanCancellation(); cancellation = token; busy = true
            stage = "正在检查 " + identity.name + " 与关联文件…"
            let scanner = scanner
            Task {
                let report = await Task.detached(priority: .utility) {
                    scanner.application(at: identity.url, cancellation: token)
                }.value
                appsReport = report; busy = false; cancellation = nil; stage = ""
                guard !report.cancelled, let app = report.applications.first else {
                    message = report.cancelled ? "已停止检查，未准备卸载清单。" : report.issues.joined(separator: "\n")
                    return
                }
                selectedAppID = app.id
                // This is a proposed list only. The existing exact-path confirmation authorizes every move.
                selected = Set(app.items.filter(\.canSelect).map(\.id))
                guard !selected.isEmpty else { message = "读取不完整或应用受保护，没有可处理项目。"; return }
                preparePlan()
            }
        } catch { message = error.localizedDescription }
    }

    private func accept(_ report: ScanReport, for page: Page) {
        switch page {
        case .overview, .reports: break
        case .clean, .ai: cleanupReport = report
        case .applications:
            appsReport = report
        case .large: largeReport = report
        }
    }
    func needsLocation(_ app: ApplicationEntry) -> Bool {
        (appsReport?.applications.filter { $0.name == app.name }.count ?? 0) > 1
    }
    func stop() { cancellation?.cancel(); stage = "正在停止，保留已读取的部分结果…" }
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
        panel.message = "选择需要分析的文件夹。仅读取元数据，跳过隐藏文件、应用包和云端文件。"
        if panel.runModal() == .OK, let url = panel.url { openLargeScope(url) }
    }
    func trashService() -> TrashService {
        TrashService(home: scanner.home, appDirectories: scanner.applicationsDirectories, store: store, userCacheDirectory: scanner.userCacheDirectory)
    }
    func preparePlan() {
        guard !selection.isEmpty, !busy, !executing else { return }
        guard activeReport?.cancelled != true else { message = "本次扫描已停止，请完成重新扫描后再处理。"; return }
        plan = CleanupPlan(items: selection, folderScope: page == .large ? folderScope : nil)
    }
    func execute() {
        guard let confirmed = plan, !executing else { return }
        plan = nil; executing = true
        let service = trashService()
        Task {
            do {
                let session = try await Task.detached(priority: .utility) {
                    try service.execute(confirmed)
                }.value
                histories.insert(session, at: 0); selected.removeAll()
                // Reports become stale after any attempted operation, including a partially successful one.
                cleanupReport = nil; appsReport = nil; invalidateLarge(); invalidateDashboard()
                showHistory = true
            } catch {
                message = error.localizedDescription; reloadHistory()
                // A write failure may occur after a move; never leave that old report actionable.
                cleanupReport = nil; appsReport = nil; invalidateLarge(); invalidateDashboard(); selected.removeAll()
            }
            disk = DiskSpace.read(); executing = false; refreshOverview()
        }
    }
    func reloadHistory() {
        do { histories = try store.load() }
        catch { message = "清理记录未能完整读取：\(error.localizedDescription)" }
    }
    func prepareLeftoverCleanup(_ session: CleanupSession, record: TrashRecord) {
        guard !executing, !busy, plan == nil else { return }
        executing = true
        let service = trashService()
        let context = UninstalledApplicationContext(sessionID: session.id, recordID: record.id)
        Task {
            do {
                let review = try await Task.detached(priority: .utility) {
                    try service.reviewLeftoverCleanup(context)
                }.value
                if showHistory { pendingLeftoverReview = review; showHistory = false }
                else { leftoverReview = review }
            } catch { message = error.localizedDescription }
            executing = false
        }
    }
    func finishHistoryDismissal() {
        if let review = pendingLeftoverReview { pendingLeftoverReview = nil; leftoverReview = review }
    }
    func confirmLeftoverSelection(_ review: LeftoverCleanupReview, ids: Set<String>) {
        guard !review.report.cancelled, !executing else { return }
        let items = review.report.items.filter { ids.contains($0.id) && $0.canSelect }
        guard !items.isEmpty else { return }
        pendingLeftoverPlan = CleanupPlan(items: items, uninstalledApplication: review.context)
        leftoverReview = nil
    }
    func finishLeftoverDismissal() {
        if let pending = pendingLeftoverPlan { pendingLeftoverPlan = nil; plan = pending }
    }
    func rescanLeftovers(_ session: CleanupSession, record: TrashRecord) {
        guard !executing else { return }
        executing = true
        let service = trashService()
        Task {
            do {
                let updated = try await Task.detached(priority: .utility) {
                    try service.rescanLeftovers(session: session, recordID: record.id)
                }.value
                if let index = histories.firstIndex(where: { $0.id == updated.id }) { histories[index] = updated }
            } catch { message = error.localizedDescription }
            executing = false
        }
    }
    func restore(_ session: CleanupSession, record: TrashRecord) {
        guard !executing else { return }
        executing = true
        let service = trashService()
        Task {
            do {
                let updated = try await Task.detached(priority: .utility) {
                    try service.restore(session: session, recordID: record.id)
                }.value
                if let index = histories.firstIndex(where: { $0.id == updated.id }) { histories[index] = updated }
                cleanupReport = nil; appsReport = nil; invalidateLarge(); invalidateDashboard()
            } catch { message = error.localizedDescription }
            executing = false; disk = DiskSpace.read(); refreshOverview()
        }
    }
    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
}
