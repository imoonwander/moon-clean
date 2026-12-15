import AppKit
import CleanCore
import IOKit

@MainActor final class AppUsageTracker {
    private let store: UsageStore
    private var ledger: UsageLedger
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var timer: Timer?
    private var suspended = Set<String>()
    private var enabled = false
    private var lastSave = Date.distantPast
    private var front: UsageApp?
    private var dirty = false
    var onChange: ((UsageArchive, String?, String) -> Void)?
    var archive: UsageArchive { ledger.archive }
    private(set) var error: String?

    init(store: UsageStore) {
        self.store = store
        do { ledger = UsageLedger(archive: try store.load()) }
        catch { ledger = UsageLedger(); self.error = "使用记录无法读取，统计已暂停：\(error.localizedDescription)" }
    }
    deinit {
        timer?.invalidate()
        for (center, token) in observers { center.removeObserver(token) }
    }
    func setEnabled(_ value: Bool) {
        guard error == nil else { publish(); return }
        if !value {
            ledger.pause(at: Date(), uptime: ProcessInfo.processInfo.systemUptime)
            enabled = false; dirty = true; flush()
            timer?.invalidate(); timer = nil
            for (center, token) in observers { center.removeObserver(token) }
            observers.removeAll(); front = nil; suspended.removeAll(); publish()
            return
        }
        guard !enabled else { return }
        enabled = true
        ledger.start(at: Date()); dirty = true
        let center = NSWorkspace.shared.notificationCenter
        observe(center, NSWorkspace.didActivateApplicationNotification) { [weak self] note in
            self?.activate(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, count: true)
        }
        observe(center, NSWorkspace.didLaunchApplicationNotification) { [weak self] note in
            guard let self, self.enabled, let app = Self.identity(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication) else { return }
            self.ledger.launch(app, at: Date()); self.dirty = true; self.flush(); self.publish()
        }
        for (pause, resume, key) in [
            (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, "sleep"),
            (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification, "screen"),
            (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification, "session")
        ] {
            observe(center, pause) { [weak self] _ in self?.pause(key) }
            observe(center, resume) { [weak self] _ in self?.resume(key) }
        }
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")) { [weak self] _ in self?.pause("lock") }
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked")) { [weak self] _ in self?.resume("lock") }
        observe(NotificationCenter.default, NSApplication.willTerminateNotification) { [weak self] _ in self?.setEnabled(false) }
        activate(NSWorkspace.shared.frontmostApplication, count: false)
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        timer.tolerance = 1; RunLoop.main.add(timer, forMode: .common); self.timer = timer
        flush(); publish()
    }
    private func observe(_ center: NotificationCenter, _ name: Notification.Name, action: @escaping @MainActor (Notification) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { note in
            MainActor.assumeIsolated { action(note) }
        }
        observers.append((center, token))
    }
    private static func identity(_ app: NSRunningApplication?) -> UsageApp? {
        guard let app, app.activationPolicy != .prohibited, let id = app.bundleIdentifier, let url = app.bundleURL else { return nil }
        return UsageApp(bundleID: id, url: url)
    }
    private var eligible: Bool {
        guard enabled, suspended.isEmpty, let idle = Self.idleSeconds() else { return false }
        return idle < 60
    }
    private func activate(_ app: NSRunningApplication?, count: Bool) {
        guard enabled else { return }
        let identity = Self.identity(app)
        ledger.activate(identity, at: Date(), uptime: ProcessInfo.processInfo.systemUptime, eligible: eligible, count: count)
        front = identity; dirty = true; flush(); publish()
    }
    private func tick() {
        guard enabled else { return }
        let current = Self.identity(NSWorkspace.shared.frontmostApplication)
        if current != front {
            ledger.pause(at: Date(), uptime: ProcessInfo.processInfo.systemUptime)
            activate(NSWorkspace.shared.frontmostApplication, count: false)
        } else {
            ledger.tick(at: Date(), uptime: ProcessInfo.processInfo.systemUptime, eligible: eligible)
            dirty = true
            if Date().timeIntervalSince(lastSave) >= 30 { flush() }
            publish()
        }
    }
    private func pause(_ key: String) {
        suspended.insert(key); ledger.pause(at: Date(), uptime: ProcessInfo.processInfo.systemUptime)
        front = nil; dirty = true; flush(); publish()
    }
    private func resume(_ key: String) {
        suspended.remove(key)
        if suspended.isEmpty { activate(NSWorkspace.shared.frontmostApplication, count: false) }
    }
    private func flush() {
        guard dirty else { return }
        do { try store.save(ledger.archive); lastSave = Date(); dirty = false }
        catch { self.error = "使用记录未能保存，统计已暂停：\(error.localizedDescription)"; enabled = false; timer?.invalidate(); timer = nil }
    }
    private func publish() {
        let status: String
        if !enabled { status = error == nil ? "统计未开启" : "记录失败，已暂停" }
        else if !suspended.isEmpty { status = "锁屏或睡眠，已暂停" }
        else if let idle = Self.idleSeconds() { status = idle < 60 ? "正在记录" : "空闲超过60秒，已暂停" }
        else { status = "空闲状态不可读取，时长暂停" }
        onChange?(ledger.archive, error, status)
    }
    private static func idleSeconds() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let value = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber else { return nil }
        return value.doubleValue / 1_000_000_000
    }
}
