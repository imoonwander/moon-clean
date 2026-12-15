import CleanCore
import AppKit
import SwiftUI

/// Native status item displays system status; application drops belong to the main window.
@MainActor final class StatusItemController: NSObject {
    static let shared = StatusItemController()
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var openMain: (() -> Void)?

    func install(model: AppModel, monitor: StatusMonitor, openMain: @escaping () -> Void) {
        self.openMain = openMain
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        guard let button = item.button else { return }
        let image = NSImage(systemSymbolName: "moon.fill", accessibilityDescription: "Moon Clean")
        image?.isTemplate = true; button.image = image
        button.target = self; button.action = #selector(togglePanel)
        updateTooltip()
        let host = NSHostingController(rootView: StatusPanel(openMain: { [weak self] in self?.showMain() })
            .environmentObject(model).environmentObject(monitor).preferredColorScheme(.light))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.animates = false
        popover.behavior = .transient
        popover.contentSize = host.view.fittingSize
    }
    func updateTooltip() {
        item?.button?.toolTip = tr("查看系统状态；卸载应用请拖入主窗口的清理页")
    }
    func closePanel() { popover.close() }
    var panelWindow: NSWindow? { popover.contentViewController?.view.window }
    var isPanelShown: Bool { popover.isShown }
    @objc func togglePanel() {
        guard let button = item?.button else { return }
        if popover.isShown { closePanel() }
        else {
            if let view = popover.contentViewController?.view { popover.contentSize = view.fittingSize }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }
    private func showMain() { closePanel(); openMain?() }

}
