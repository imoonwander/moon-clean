import AppKit
import OSLog
import SwiftUI

/// Owns the native drag destination instead of relying on a SwiftUI/ScrollView
/// ancestor's item-provider routing. Normal controls remain hosted SwiftUI views.
struct ApplicationDropSurface: NSViewRepresentable {
    let content: AnyView
    let model: AppModel
    @Binding var targeted: Bool
    func makeNSView(context: Context) -> ApplicationDropHostingView {
        let view = ApplicationDropHostingView(rootView: content)
        configure(view)
        return view
    }
    func updateNSView(_ view: ApplicationDropHostingView, context: Context) {
        view.rootView = content
        configure(view)
    }
    private func configure(_ view: ApplicationDropHostingView) {
        view.model = model
        view.targetChanged = { if targeted != $0 { targeted = $0 } }
        view.registerForDraggedTypes([.fileURL, NSPasteboard.PasteboardType("NSFilenamesPboardType")])
    }
}

@MainActor final class ApplicationDropHostingView: NSHostingView<AnyView> {
    weak var model: AppModel?
    var targetChanged: ((Bool) -> Void)?
    private let logger = Logger(subsystem: "net.moontool.MoonClean", category: "ApplicationDrop")
    required init(rootView: AnyView) {
        super.init(rootView: rootView)
        sizingOptions = []
    }
    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registerForDraggedTypes([.fileURL, NSPasteboard.PasteboardType("NSFilenamesPboardType")])
    }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        logger.info("Native drag entered")
        return validateDrop(sender.draggingPasteboard)
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { validateDrop(sender.draggingPasteboard) }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        targetChanged?(false); model?.dropFeedback = nil
        logger.info("Native drag exited")
    }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        validateDrop(sender.draggingPasteboard) == .copy
    }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        targetChanged?(false)
        guard let model else { return false }
        logger.info("Native drop received")
        let accepted = model.receiveNativeApplicationDrop(sender.draggingPasteboard)
        if accepted { NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil) }
        return accepted
    }
    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) { targetChanged?(false) }
    func validateDrop(_ pasteboard: NSPasteboard) -> NSDragOperation {
        guard let model else { return [] }
        guard model.canReviewDrop else {
            targetChanged?(false); model.dropFeedback = model.dropBlockedReason
            return []
        }
        let urls = Self.urls(from: pasteboard)
        guard urls.count == 1, urls[0].isFileURL, urls[0].pathExtension.lowercased() == "app" else {
            targetChanged?(false); model.dropFeedback = "请从 Finder 一次拖入一个 .app 应用。"
            return []
        }
        targetChanged?(true); model.dropFeedback = "已识别应用，松手后检查卸载清单。"
        return .copy
    }
    static func urls(from pasteboard: NSPasteboard) -> [URL] {
        if let values = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !values.isEmpty {
            return values
        }
        if let filenames = pasteboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
            return filenames.map { URL(fileURLWithPath: $0) }
        }
        return []
    }
}
