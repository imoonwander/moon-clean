import CleanCore
import SwiftUI
import AppKit

@main struct MoonCleanApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var monitor = StatusMonitor()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        let _ = model.language
        Window(AppIdentity.name, id: "main") {
            ContentView().environmentObject(model).environmentObject(monitor)
                .frame(minWidth: 860, minHeight: 620)
                .preferredColorScheme(.light)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .defaultSize(width: 1130, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button(tr("设置…")) { model.showSettings = true }.keyboardShortcut(",")
            }
            CommandMenu(tr("扫描")) {
                Button(tr("扫描当前页面")) { model.scan() }.keyboardShortcut("r").disabled(model.busy || model.executing || model.page == .reports)
                Button(tr("停止扫描")) { model.stop() }.keyboardShortcut(".").disabled(!model.busy)
            }
        }

    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let image = AppIcon.image { NSApp.applicationIconImage = image }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
