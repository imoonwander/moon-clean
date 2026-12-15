import AppKit
import CleanCore
import Foundation
import Darwin
import SwiftUI
import UniformTypeIdentifiers

/// Explicit, offline QA mode. Every filesystem scan is redirected to newly created synthetic fixtures.
enum UISmoke {
    static let isLive = ProcessInfo.processInfo.arguments.contains("--ui-live-check")
    static let outputDirectory: URL? = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--ui-smoke") ?? args.firstIndex(of: "--ui-live-check"), args.indices.contains(index + 1) else { return nil }
        return URL(fileURLWithPath: args[index + 1], isDirectory: true)
    }()
    static let fixtureRoot: URL? = {
        guard let outputDirectory, !isLive else { return nil }
        let root = outputDirectory.appendingPathComponent("fixtures-" + UUID().uuidString)
        do {
            let files = ["Library/Caches/notion.id/previews", ".codex/tmp/task-cache", ".codex/log/run.log",
                         ".codex/sessions/example", ".codex/generated_images/example", ".claude/projects/example"]
            for file in files {
                let url = root.appendingPathComponent(file)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(repeating: 0x41, count: 8192).write(to: url)
            }
            let app = root.appendingPathComponent("Applications/Example.app/Contents")
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            let info = ["CFBundleName": "示例应用", "CFBundleIdentifier": "com.example.fixture", "CFBundleShortVersionString": "1.0"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
            let cache = root.appendingPathComponent("Library/Caches/com.example.fixture")
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try Data(repeating: 0x42, count: 4096).write(to: cache.appendingPathComponent("cache"))
            return root
        } catch { fputs("UI fixture error: \(error)\n", stderr); return nil }
    }()

    @MainActor static func run(model: AppModel, monitor: StatusMonitor, reports: ReportLibrary, reopenMain: () -> Void) async {
        guard let outputDirectory, isLive || fixtureRoot != nil else { Darwin.exit(EXIT_FAILURE) }
        do {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            if ProcessInfo.processInfo.arguments.contains("--review-reports") {
                model.showAllAITools = true
                NSApp.windows.first(where: { $0.isVisible && $0.title == AppIdentity.name })?.setContentSize(NSSize(width: 1130, height: 760))
                model.page = .reports
                if isLive {
                    let resources = Bundle.main.resourceURL!
                    reports.generate(.folder, target: resources, redact: true)
                    for _ in 0..<300 where reports.process != nil { try await Task.sleep(for: .milliseconds(100)) }
                    guard reports.finished != nil else { throw InspectionError.unreadable(reports.error ?? "report missing") }
                }
                try await Task.sleep(for: .seconds(1))
                try capture(outputDirectory.appendingPathComponent("reports.png"))
                if let window = NSApp.windows.first(where: { $0.isVisible && $0.title == AppIdentity.name }) {
                    window.setContentSize(NSSize(width: 860, height: 620))
                    try await Task.sleep(for: .milliseconds(300))
                    try capture(outputDirectory.appendingPathComponent("compact-reports.png"), window: window)
                }
                Darwin.exit(EXIT_SUCCESS)
            }
            if isLive, ProcessInfo.processInfo.arguments.contains("--review-hidden") {
                NSApp.windows.first(where: { $0.isVisible && $0.title == AppIdentity.name })?.setContentSize(NSSize(width: 1040, height: 730))
                model.openHiddenStorage()
                var iterations = 0
                while model.busy, iterations < 450 { try await Task.sleep(for: .milliseconds(100)); iterations += 1 }
                if model.busy { model.stop() }
                while model.busy { try await Task.sleep(for: .milliseconds(100)) }
                guard let report = model.largeReport, report.items.allSatisfy({ !$0.canSelect }) else { throw InspectionError.unreadable("hidden read-only results") }
                if let first = model.largeItems.first { model.focusedLargeID = first.id }
                try await Task.sleep(for: .milliseconds(600))
                try capture(outputDirectory.appendingPathComponent("hidden-overview.png"))
                let evidence: [String: Any] = ["mode": "live-read-only", "directories": report.items.count,
                    "issues": report.issues.count, "cancelled": report.cancelled,
                    "allocatedBytes": report.bytes, "movesPerformed": 0]
                try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(to: outputDirectory.appendingPathComponent("hidden.json"))
                if !report.cancelled {
                    let time = report.scannedAt
                    model.openHiddenStorage()
                    guard !model.busy, model.largeReport?.scannedAt == time else { throw InspectionError.unreadable("hidden cache reuse") }
                }
                if let first = model.largeItems.first {
                    model.openHiddenStorage(first.url)
                    iterations = 0
                    while model.busy, iterations < 450 { try await Task.sleep(for: .milliseconds(100)); iterations += 1 }
                    if model.busy { model.stop() }
                    while model.busy { try await Task.sleep(for: .milliseconds(100)) }
                    guard model.largeItems.allSatisfy({ !$0.canSelect }) else { throw InspectionError.unreadable("hidden child protection") }
                    try await Task.sleep(for: .milliseconds(400))
                    try capture(outputDirectory.appendingPathComponent("hidden-contents.png"))
                    if let child = model.largeReport, !child.cancelled {
                        model.openHiddenStorage(first.url)
                        guard !model.busy, model.largeReport?.scannedAt == child.scannedAt else { throw InspectionError.unreadable("hidden child cache reuse") }
                        try "Completed child snapshot reused without a new scan.\n".write(to: outputDirectory.appendingPathComponent("cache.txt"), atomically: true, encoding: .utf8)
                    }
                }
                try "Live hidden directory and child metadata rendered; protected rows, cache reuse checked when complete. No moves.\n".write(to: outputDirectory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
                Darwin.exit(EXIT_SUCCESS)
            }
            if ProcessInfo.processInfo.arguments.contains("--review-uninstall-receipt") || ProcessInfo.processInfo.arguments.contains("--review-fixture-receipt") {
                let original: URL
                var fixtureSession: CleanupSession?
                if let fixtureRoot, ProcessInfo.processInfo.arguments.contains("--review-fixture-receipt") {
                    original = fixtureRoot.appendingPathComponent("Applications/Example.app")
                    let scanner = model.scanner; let service = model.trashService()
                    let main = try XCTOnlyReadFixtureMain(scanner: scanner, url: original)
                    fixtureSession = try service.execute(CleanupPlan(items: [main]))
                    model.reloadHistory()
                } else {
                    guard let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--review-uninstall-receipt"), ProcessInfo.processInfo.arguments.indices.contains(index + 1) else {
                        throw InspectionError.unreadable("explicit receipt path required")
                    }
                    original = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[index + 1])
                }
                defer {
                    if let fixtureSession, let record = fixtureSession.records.first {
                        try? restoreQAOnlyFixture(fixtureSession, record: record)
                    }
                }
                guard let session = model.histories.first(where: { $0.records.contains { $0.originalURL.path == original.path && $0.status == "已移入废纸篓" } }),
                      let record = session.records.first(where: { $0.originalURL.path == original.path && $0.status == "已移入废纸篓" }) else {
                    throw InspectionError.unreadable("real uninstall receipt not found")
                }
                model.showHistory = true
                try await Task.sleep(for: .milliseconds(400))
                model.prepareLeftoverCleanup(session, record: record)
                for _ in 0..<300 {
                    if !model.executing && model.leftoverReview != nil { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard let review = model.leftoverReview, !review.report.cancelled else {
                    throw InspectionError.unreadable("history to fresh leftover-selection sheet: " + (model.message ?? "no review"))
                }
                try await Task.sleep(for: .milliseconds(400))
                guard let selectionSheet = NSApp.windows.first(where: { $0.attachedSheet != nil })?.attachedSheet else {
                    throw InspectionError.unreadable("leftover selection sheet missing")
                }
                try capture(outputDirectory.appendingPathComponent("leftover-selection.png"), window: selectionSheet)
                let candidates = review.report.items.filter(\.canSelect)
                guard !candidates.isEmpty else { throw InspectionError.unreadable("no exact-owned real caches available for review") }
                guard review.report.items.filter({ $0.disposition == .otherVersion || $0.disposition == .unverified || $0.kind == .personal }).allSatisfy({ !$0.canSelect }) else {
                    throw InspectionError.unreadable("protected residue became selectable")
                }
                model.confirmLeftoverSelection(review, ids: Set(candidates.map(\.id)))
                for _ in 0..<40 {
                    if model.plan != nil { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard let plan = model.plan, plan.uninstalledApplication == review.context,
                      plan.items.count == candidates.count, plan.items.allSatisfy({ $0.kind == .cache || $0.kind == .log }) else {
                    throw InspectionError.unreadable("residue selection to exact confirmation")
                }
                for item in plan.items {
                    try model.trashService().validate(item, folderScope: nil, uninstalledApplication: plan.uninstalledApplication)
                }
                guard RunningApplicationGuard.blockingReason(for: plan.items) == nil else {
                    throw InspectionError.unreadable("real target or helper is running; no execution attempted")
                }
                try await Task.sleep(for: .milliseconds(500))
                guard let sheet = NSApp.windows.first(where: { $0.attachedSheet != nil })?.attachedSheet else {
                    throw InspectionError.unreadable("residual exact confirmation sheet missing")
                }
                try capture(outputDirectory.appendingPathComponent("residual-confirmation.png"), window: sheet)
                guard plan.items.allSatisfy({ FileManager.default.fileExists(atPath: $0.url.path) }) else {
                    throw InspectionError.unreadable("read-only QA changed cache source")
                }
                let evidence: [String: Any] = ["mode": isLive ? "live-read-only" : "synthetic-fixture-ui-functional", "candidateCount": candidates.count,
                    "candidateBytes": candidates.reduce(Int64(0)) { $0 + $1.measurement.bytes },
                    "paths": candidates.map { $0.url.path }, "issues": review.report.issues,
                    "protectedCount": review.report.items.filter { !$0.canSelect }.count,
                    "realMovesPerformed": 0, "fixtureBundleMoves": isLive ? 0 : 1, "flow": "history -> fresh scan -> selection -> exact confirmation -> independent validation"]
                try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(to: outputDirectory.appendingPathComponent("residual-review.json"))
                try ((isLive ? "Live read-only receipt" : "Synthetic fixture UI receipt") + " verified; fresh scan, protected selection and exact confirmation sheets passed. Independent execution preflight passed. All source caches remain. No real cleanup executed.\n")
                    .write(to: outputDirectory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
                if let completedFixture = fixtureSession, let record = completedFixture.records.first {
                    try restoreQAOnlyFixture(completedFixture, record: record)
                    fixtureSession = nil
                }
                Darwin.exit(EXIT_SUCCESS)
            }
            if isLive, let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--review-leftovers"),
               ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
                let url = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[index + 1])
                let identity = try ApplicationIdentity.read(url)
                let scanner = model.scanner
                let token = ScanCancellation()
                DispatchQueue.global().asyncAfter(deadline: .now() + 30) { token.cancel() }
                let report = await Task.detached(priority: .utility) {
                    scanner.applicationLeftovers(for: identity, cancellation: token)
                }.value
                let review = LeftoverSnapshot(identity: identity, report: report)
                try JSONEncoder().encode(review).write(to: outputDirectory.appendingPathComponent("leftovers.json"))
                guard !report.cancelled, report.items.contains(where: { $0.disposition == .otherVersion }),
                      report.items.filter({ $0.disposition == .otherVersion || $0.disposition == .unverified || $0.kind == .personal }).allSatisfy({ !$0.canSelect }) else {
                    throw InspectionError.unreadable("live leftover protection classifications")
                }
                if let installedIndex = ProcessInfo.processInfo.arguments.firstIndex(of: "--review-installed"),
                   ProcessInfo.processInfo.arguments.indices.contains(installedIndex + 1) {
                    let installedURL = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[installedIndex + 1])
                    let installedReport = await Task.detached(priority: .utility) {
                        scanner.application(at: installedURL, cancellation: ScanCancellation())
                    }.value
                    guard installedReport.applications.count == 1 else { throw InspectionError.unreadable("installed app data review") }
                    model.appsReport = installedReport; model.selectedAppID = installedURL.path; model.page = .applications
                    try await Task.sleep(for: .milliseconds(400))
                    try capture(outputDirectory.appendingPathComponent("installed-data-groups.png"))
                }
                let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 680),
                                     styleMask: [.titled, .closable], backing: .buffered, defer: false)
                panel.title = "卸载后复扫 · 只读验证"
                panel.contentView = NSHostingView(rootView: ScrollView {
                    LeftoverReviewView(review: review).environmentObject(model).padding(24)
                }.frame(width: 940, height: 680).background(Theme.background))
                panel.makeKeyAndOrderFront(nil)
                try await Task.sleep(for: .milliseconds(500))
                try capture(outputDirectory.appendingPathComponent("leftover-review.png"), window: panel)
                guard FileManager.default.fileExists(atPath: url.path) else { throw InspectionError.unreadable("read-only source missing") }
                try "Read-only live leftover classification and native review rendered. Other-version and uncertain rows locked. No moves performed.\n"
                    .write(to: outputDirectory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
                Darwin.exit(EXIT_SUCCESS)
            }
            // Explicit QA opt-in observes real events into an isolated, ignored store.
            let usageProbe = isLive && ProcessInfo.processInfo.arguments.contains("--usage-observation")
                ? AppUsageTracker(store: UsageStore(directory: outputDirectory.appendingPathComponent("usage-observation-" + UUID().uuidString))) : nil
            var usageStatus = "not requested"
            usageProbe?.onChange = { _, error, status in usageStatus = error ?? status }
            usageProbe?.setEnabled(true)
            if !ProcessInfo.processInfo.arguments.contains("--drop-only") {
            model.showAllAITools = true
            NSApp.windows.first(where: { $0.isVisible && $0.title == AppIdentity.name })?
                .setContentSize(NSSize(width: 1040, height: 730))
            for page in [Page.overview, .clean, .applications, .ai, .large] {
                model.page = page
                if page == .overview, isLive { model.refreshStorageDashboard() }
                else if page != .large { model.scan() }
                else if isLive, ProcessInfo.processInfo.arguments.contains("--review-large") {
                    model.openLargeScope(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true))
                }
                var iterations = 0
                while model.busy || model.overviewLoading, iterations < 600 { try await Task.sleep(for: .milliseconds(100)); iterations += 1 }
                guard !model.busy else { throw InspectionError.unreadable("UI smoke scan timeout") }
                if page == .large, let report = model.largeReport, isLive {
                    let scope = model.folderScope!
                    let time = report.scannedAt
                    model.page = .overview; model.page = .large
                    model.openLargeScope(scope)
                    guard !model.busy, model.largeReport?.scannedAt == time else { throw InspectionError.unreadable("large scope cache reuse") }
                    model.minimumBytes = 500_000_000
                    guard !model.busy, model.largeReport?.scannedAt == time, model.largeItems.allSatisfy({ $0.stamp.size >= 500_000_000 }) else {
                        throw InspectionError.unreadable("large threshold reuse")
                    }
                    model.minimumBytes = 100_000_000
                    model.largeType = .archive
                    guard model.largeItems.allSatisfy({ LargeFileType.archive.matches($0.url) }) else { throw InspectionError.unreadable("large file type filter") }
                    model.largeType = .all
                    model.largeQuery = "moon-clean-no-such-file-" + UUID().uuidString
                    guard model.largeItems.isEmpty else { throw InspectionError.unreadable("large file name filter") }
                    model.largeQuery = ""
                    if let first = model.largeItems.first {
                        _ = try FilePreview.validatedURL(first)
                        model.focusedLargeID = first.id
                        try await Task.sleep(for: .seconds(3))
                    }
                    try JSONSerialization.data(withJSONObject: ["items": report.items.count, "cancelled": report.cancelled,
                        "issues": report.issues.count, "scopeAndThresholdReuse": true, "filtersVerified": true], options: [.prettyPrinted])
                        .write(to: outputDirectory.appendingPathComponent("large-evidence.json"))
                }
                if !isLive, let first = model.visibleItems.first(where: { $0.canSelect }) { model.selected.insert(first.id) }
                try await Task.sleep(for: .milliseconds(300))
                let filename: String
                switch page { case .reports: filename = "reports"; case .overview: filename = "overview"; case .clean: filename = "clean"; case .applications: filename = "applications"; case .ai: filename = "ai"; case .large: filename = "large-files" }
                try capture(outputDirectory.appendingPathComponent(filename + ".png"))
                if isLive, page == .applications, let partial = model.appsReport?.applications.first(where: { !$0.complete }) {
                    let original = model.selectedAppID
                    model.selectedAppID = partial.id
                    try await Task.sleep(for: .milliseconds(250))
                    try capture(outputDirectory.appendingPathComponent("applications-partial.png"))
                    model.selectedAppID = original
                }
            }
            if isLive, let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--review-app-size"),
               ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
                let url = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[index + 1])
                let scanner = model.scanner
                let report = await Task.detached(priority: .utility) { scanner.application(at: url, cancellation: ScanCancellation()) }.value
                guard let app = report.applications.first, let main = app.items.first(where: { $0.kind == .application }),
                      main.measurement.complete else { throw InspectionError.unreadable("target app size incomplete") }
                model.page = .applications; model.applicationCategory = nil; model.query = ""
                model.appsReport = report; model.selectedAppID = app.id
                try await Task.sleep(for: .milliseconds(300))
                try capture(outputDirectory.appendingPathComponent("application-size.png"))
                try JSONSerialization.data(withJSONObject: ["allocatedBytes": main.measurement.bytes,
                    "entries": main.measurement.count, "complete": main.measurement.complete, "movesPerformed": 0], options: [.prettyPrinted])
                    .write(to: outputDirectory.appendingPathComponent("application-size.json"))
            }
            if let snapshot = model.storageDashboard {
                guard snapshot.bodyBytes >= 0, snapshot.categories.reduce(0, { $0 + $1.apps }) == snapshot.appCount else {
                    throw InspectionError.unreadable("dashboard partition")
                }
                try JSONEncoder().encode(snapshot).write(to: outputDirectory.appendingPathComponent("storage-dashboard.json"))
            }
            if let catalog = model.overviewCatalog {
                let originalSelection = model.selectedAppID
                let counts = Dictionary(grouping: catalog.applications, by: \.category).mapValues(\.count)
                guard counts.values.reduce(0, +) == catalog.applications.count else { throw InspectionError.unreadable("overview category partition") }
                if let category = ApplicationCategory.allCases.first(where: { (counts[$0] ?? 0) > 0 }) {
                    model.openApplications(category: category)
                    guard !model.busy, model.apps.allSatisfy({ $0.category == category }) else {
                        throw InspectionError.unreadable("cached category navigation")
                    }
                    try await Task.sleep(for: .milliseconds(200))
                    try capture(outputDirectory.appendingPathComponent("applications-category.png"))
                    model.applicationCategory = nil; model.selectedAppID = originalSelection
                }
                model.page = .overview; model.ensureOverview()
                guard !model.overviewLoading, model.overviewCatalog?.scannedAt == catalog.scannedAt else {
                    throw InspectionError.unreadable("overview snapshot reuse")
                }
                let evidence: [String: Any] = ["applications": catalog.applications.count, "issues": catalog.issues.count,
                    "categories": Dictionary(uniqueKeysWithValues: counts.map { ($0.key.rawValue, $0.value) }),
                    "reuseWithoutRescan": true]
                try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys])
                    .write(to: outputDirectory.appendingPathComponent("overview-evidence.json"))
            }
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) {
                window.setContentSize(NSSize(width: 860, height: 620))
                for page in [Page.overview, .clean, .applications, .ai, .large] {
                    model.page = page
                    try await Task.sleep(for: .milliseconds(250))
                    try capture(outputDirectory.appendingPathComponent("compact-\(page.id).png"), window: window)
                }
            }
            if isLive {
                model.page = .applications
                let original = model.applicationSort
                for sort in [ApplicationSort.lastUsed, .useCount, .useTime] {
                    model.applicationSort = sort
                    try await Task.sleep(for: .milliseconds(250))
                    try capture(outputDirectory.appendingPathComponent("applications-\(sort.rawValue).png"))
                }
                model.applicationSort = original
                model.showSettings = true
                try await Task.sleep(for: .milliseconds(300))
                if let main = NSApp.windows.first(where: { $0.attachedSheet != nil }), let sheet = main.attachedSheet {
                    try capture(outputDirectory.appendingPathComponent("settings.png"), window: sheet)
                }
                model.showSettings = false
                try await Task.sleep(for: .milliseconds(400))
                model.reloadHistory()
                model.showHistory = true
                try await Task.sleep(for: .milliseconds(400))
                if let sheet = NSApp.windows.compactMap({ $0.attachedSheet }).first {
                    try capture(outputDirectory.appendingPathComponent("history.png"), window: sheet)
                }
                model.showHistory = false
                try await Task.sleep(for: .milliseconds(400))
            }
            model.page = .clean
            if !isLive {
                if let first = model.visibleItems.first(where: { $0.canSelect }) { model.selected.insert(first.id) }
                model.preparePlan()
            }
            try await Task.sleep(for: .milliseconds(400))
            if let window = NSApp.windows.first(where: { $0.attachedSheet != nil }), let sheet = window.attachedSheet {
                try capture(outputDirectory.appendingPathComponent("confirmation.png"), window: sheet)
            }
            if isLive {
                guard let main = NSApp.windows.first(where: { $0.isVisible && $0.title == AppIdentity.name }) else {
                    throw InspectionError.unreadable("main window before close")
                }
                main.performClose(nil)
                try await Task.sleep(for: .milliseconds(300))
                guard NSApp.isRunning, !main.isVisible else { throw InspectionError.unreadable("close-to-menu-bar lifecycle") }
                reopenMain()
                try await Task.sleep(for: .milliseconds(400))
                guard NSApp.windows.contains(where: { $0.isVisible && $0.title == AppIdentity.name }) else {
                    throw InspectionError.unreadable("reopen main window")
                }
                try "Main window closed without app termination, then reopened through SwiftUI openWindow. Menu-bar button interaction still requires human acceptance.\n"
                    .write(to: outputDirectory.appendingPathComponent("lifecycle.txt"), atomically: true, encoding: .utf8)
                if ProcessInfo.processInfo.arguments.contains("--status-full-history") {
                    // Wait for actual elapsed samples. Never fill the plot with fixture values.
                    for _ in 0..<65 {
                        let samples = monitor.history.samples
                        if let first = samples.first, let last = samples.last, last.time.timeIntervalSince(first.time) >= 58 { break }
                        try await Task.sleep(for: .seconds(1))
                    }
                }
                let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
                for (name, sort) in [("status-panel", ApplicationUsageSort.memory), ("status-panel-cpu", .cpu)] {
                    let controller = NSHostingController(rootView: StatusPanel(initialSort: sort).environmentObject(model).environmentObject(monitor))
                    panel.contentViewController = controller
                    panel.setContentSize(controller.view.fittingSize)
                    panel.orderFront(nil)
                    try await Task.sleep(for: .milliseconds(400))
                    try capture(outputDirectory.appendingPathComponent(name + ".png"), window: panel)
                    panel.orderOut(nil)
                }
                StatusItemController.shared.togglePanel()
                try await Task.sleep(for: .milliseconds(300))
                guard StatusItemController.shared.isPanelShown, let nativePanel = StatusItemController.shared.panelWindow else {
                    throw InspectionError.unreadable("native status popover open")
                }
                try capture(outputDirectory.appendingPathComponent("native-status-popover.png"), window: nativePanel)
                // A transient popover may already have closed on an outside interaction.
                StatusItemController.shared.closePanel()
                try await Task.sleep(for: .milliseconds(350))
                guard !StatusItemController.shared.isPanelShown else { throw InspectionError.unreadable("native status popover close") }
                var evidence: [String: Any] = ["trendSamples": monitor.history.samples.count,
                                               "trendSpanSeconds": monitor.history.samples.last?.time.timeIntervalSince(monitor.history.samples.first?.time ?? Date()) ?? 0,
                                               "memoryPressure": String(describing: monitor.snapshot.memoryPressure),
                                               "processSampleTime": monitor.applications?.sampledAt.description ?? "unavailable",
                                               "processOmissions": monitor.applications?.omissions ?? -1]
                evidence["network"] = monitor.snapshot.network.map {
                    ["interfaces": $0.interfaces, "tunnel": $0.tunnel, "countersAvailable": $0.countersAvailable,
                     "downloadBytesPerSecond": $0.rates.map { NSNumber(value: $0.download) } ?? NSNull(),
                     "uploadBytesPerSecond": $0.rates.map { NSNumber(value: $0.upload) } ?? NSNull()] as [String: Any]
                } ?? ["unavailable": true]
                evidence["fans"] = monitor.snapshot.fans.map {
                    ["count": $0.count, "rpm": $0.speeds.map { $0.map { NSNumber(value: $0) } ?? NSNull() }] as [String: Any]
                } ?? ["unavailable": true]
                evidence["cpuTemperature"] = monitor.snapshot.cpuTemperature.map {
                    ["celsius": $0.celsius, "sensors": $0.sensorCount, "mappedSensors": $0.expectedSensorCount,
                     "partial": $0.partial, "sampledAt": $0.sampledAt.description] as [String: Any]
                } ?? ["unavailable": true]
                evidence["applications"] = monitor.applications?.apps.map { item -> [String: Any] in
                    ["name": item.app.name, "memory": item.memory.map { NSNumber(value: $0) } ?? NSNull(),
                     "cpu": item.cpu.map { NSNumber(value: $0) } ?? NSNull(),
                     "memoryIncomplete": item.memoryIncomplete, "cpuIncomplete": item.cpuIncomplete]
                }
                try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys])
                    .write(to: outputDirectory.appendingPathComponent("status-readings.json"))
            }
            if let usageProbe {
                let archive = usageProbe.archive
                let observedStatus = usageStatus
                usageProbe.setEnabled(false)
                let readings: [String: Any] = ["statusBeforeStop": observedStatus,
                    "records": archive.records.count,
                    "seconds": archive.records.values.flatMap { $0.days.values }.reduce(0) { $0 + $1.seconds },
                    "error": usageProbe.error ?? "none"]
                try JSONSerialization.data(withJSONObject: readings, options: [.prettyPrinted, .sortedKeys])
                    .write(to: outputDirectory.appendingPathComponent("usage-runtime.json"))
                guard usageProbe.error == nil else { throw InspectionError.unreadable("usage observation persistence") }
            }
            }
            if isLive, ProcessInfo.processInfo.arguments.contains("--review-drop") {
                if model.appsReport == nil {
                    let args = ProcessInfo.processInfo.arguments
                    guard let index = args.firstIndex(of: "--drop-app"), args.indices.contains(index + 1) else {
                        throw InspectionError.unreadable("drop-only requires an explicit app path")
                    }
                    let url = URL(fileURLWithPath: args[index + 1]); let scanner = model.scanner
                    model.appsReport = await Task.detached(priority: .utility) {
                        scanner.application(at: url, cancellation: ScanCancellation())
                    }.value
                }
                guard let app = model.appsReport?.applications.first(where: { $0.items.contains { $0.kind == .application && $0.canSelect } }) else {
                    throw InspectionError.unreadable("no eligible real app for read-only drop review")
                }
                model.page = .overview
                try await Task.sleep(for: .milliseconds(150))
                let args = ProcessInfo.processInfo.arguments
                let targetURL: URL
                if let index = args.firstIndex(of: "--drop-app"), args.indices.contains(index + 1) {
                    targetURL = URL(fileURLWithPath: args[index + 1])
                } else { targetURL = app.url }
                func findSurface(_ view: NSView) -> ApplicationDropHostingView? {
                    if let surface = view as? ApplicationDropHostingView { return surface }
                    return view.subviews.compactMap { findSurface($0) }.first
                }
                guard let root = NSApp.windows.first(where: { $0.isVisible && $0.title == AppIdentity.name })?.contentView,
                      let surface = findSurface(root), surface.window != nil,
                      surface.bounds.width > 300, surface.bounds.height > 200,
                      surface.registeredDraggedTypes.contains(.fileURL) else {
                    throw InspectionError.unreadable("native overview drop destination attachment")
                }
                let board = NSPasteboard(name: NSPasteboard.Name("MoonClean-QA-" + UUID().uuidString))
                defer { board.releaseGlobally() }
                board.writeObjects([targetURL as NSURL])
                guard ApplicationDropHostingView.urls(from: board).map(\.path) == [targetURL.path], surface.validateDrop(board) == .copy else {
                    throw InspectionError.unreadable("native file URL drag recognition")
                }
                try capture(outputDirectory.appendingPathComponent("drop-highlight.png"), window: surface.window)
                model.busy = true
                guard surface.validateDrop(board).isEmpty, model.dropFeedback == model.dropBlockedReason,
                      !model.receiveNativeApplicationDrop(board) else {
                    throw InspectionError.unreadable("busy drop rejection feedback")
                }
                model.busy = false
                board.clearContents()
                board.writeObjects([targetURL as NSURL, app.url as NSURL])
                guard surface.validateDrop(board).isEmpty else { throw InspectionError.unreadable("multiple drop rejection") }
                board.clearContents()
                board.setPropertyList([targetURL.path], forType: NSPasteboard.PasteboardType("NSFilenamesPboardType"))
                guard ApplicationDropHostingView.urls(from: board).map(\.path) == [targetURL.path], surface.validateDrop(board) == .copy else {
                    throw InspectionError.unreadable("legacy Finder filenames recognition")
                }
                board.clearContents(); board.writeObjects([targetURL as NSURL])
                guard model.receiveNativeApplicationDrop(board) else { throw InspectionError.unreadable("native pasteboard routing") }
                for _ in 0..<600 {
                    if !model.busy { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                guard !model.busy, let plan = model.plan, !plan.items.isEmpty,
                      plan.items.allSatisfy({ $0.canSelect && $0.kind != .personal }),
                      plan.items.contains(where: { $0.kind == .application && $0.url == targetURL }) else {
                    throw InspectionError.unreadable("drop confirmation list")
                }
                let runningReason = await Task.detached(priority: .utility) {
                    RunningApplicationGuard.blockingReason(for: plan.items)
                }.value
                try (runningReason ?? "clear: no matching application or helper is running").write(
                    to: outputDirectory.appendingPathComponent("drop-running-check.txt"), atomically: true, encoding: .utf8)
                guard runningReason == nil else { throw InspectionError.unreadable("drop target running check: " + runningReason!) }
                for item in plan.items { try TrashService(store: model.store).validate(item, folderScope: nil) }
                try await Task.sleep(for: .milliseconds(400))
                guard let main = NSApp.windows.first(where: { $0.attachedSheet != nil }), let sheet = main.attachedSheet else {
                    throw InspectionError.unreadable("drop confirmation sheet")
                }
                try capture(outputDirectory.appendingPathComponent("drop-confirmation.png"), window: sheet)
                guard plan.items.allSatisfy({ FileManager.default.fileExists(atPath: $0.url.path) }) else {
                    throw InspectionError.unreadable("read-only drop changed source")
                }
                try "Attached native overview destination recognized real file-URL and legacy Finder pasteboards; busy feedback and multiple-item rejection passed. Native pasteboard routed through the overview-page receiver. Targeted app inspection prepared exact confirmation; protected items excluded. Source paths still exist. No execution or removal. Physical Finder drag remains unverified.\n"
                    .write(to: outputDirectory.appendingPathComponent("drop-review.txt"), atomically: true, encoding: .utf8)
            }
            let description = isLive ? "Native rendering completed with live read-only metadata. No cleanup or uninstall executed.\n" : "Native rendering completed with synthetic fixtures. No cleanup executed.\n"
            try description.write(to: outputDirectory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            // This explicit QA-only process can have a confirmation sheet open; terminate it directly.
            Darwin.exit(EXIT_SUCCESS)
        } catch {
            try? String(describing: error).write(to: outputDirectory.appendingPathComponent("failure.txt"), atomically: true, encoding: .utf8)
            Darwin.exit(EXIT_FAILURE)
        }
    }

    private static func restoreQAOnlyFixture(_ session: CleanupSession, record: TrashRecord) throws {
        guard let fixtureRoot, record.originalURL.path.hasPrefix(fixtureRoot.path + "/"),
              let source = record.trashURL, let expected = record.trashStamp,
              !FileManager.default.fileExists(atPath: record.originalURL.path) else { throw InspectionError.disallowed("QA fixture cleanup scope") }
        let current = try FileInspection.stamp(source)
        guard current.device == expected.device, current.inode == expected.inode else { throw InspectionError.changed("QA fixture identity") }
        try FileManager.default.moveItem(at: source, to: record.originalURL)
    }

    private static func XCTOnlyReadFixtureMain(scanner: CleanCore.Scanner, url: URL) throws -> ScanItem {
        guard fixtureRoot != nil, let item = scanner.application(at: url, cancellation: ScanCancellation()).items.first(where: { $0.kind == .application }) else {
            throw InspectionError.unreadable("explicit synthetic fixture app missing")
        }
        return item
    }

    @MainActor private static func capture(_ url: URL, window: NSWindow? = nil) throws {
        guard let window = window ?? NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let contentView = window.contentView else { throw InspectionError.unreadable("native window") }
        // Include the real title bar / toolbar, so QA detects duplicated top bands.
        let view = contentView.superview ?? contentView
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw InspectionError.unreadable("native bitmap") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw InspectionError.unreadable("native PNG") }
        try data.write(to: url)
    }
}
