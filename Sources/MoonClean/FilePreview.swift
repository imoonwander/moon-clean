import AppKit
import CleanCore
import QuickLookUI
import QuickLookThumbnailing
import SwiftUI

@MainActor final class FilePreview: NSObject, @preconcurrency QLPreviewPanelDataSource {
    static let shared = FilePreview()
    private var url: URL?
    static func validatedURL(_ item: ScanItem) throws -> URL {
        try FileInspection.validateAncestors(item.url)
        guard try FileInspection.stamp(item.url) == item.stamp else { throw InspectionError.changed(item.url.path) }
        let values = try item.url.resourceValues(forKeys: [.isUbiquitousItemKey])
        guard values.isUbiquitousItem != true else { throw InspectionError.disallowed(tr("云端文件不自动下载预览")) }
        return item.url
    }
    func show(_ item: ScanItem) throws {
        self.url = try Self.validatedURL(item)
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self; panel.reloadData(); panel.makeKeyAndOrderFront(nil)
    }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { url as NSURL? }
}

struct NativeFilePreview: View {
    let url: URL
    @State private var image: NSImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .accessibilityLabel(tr("文件预览缩略图"))
            } else if failed {
                VStack(spacing: 8) {
                    Image(systemName: "doc").font(.system(size: 30, weight: .light))
                    Text(tr("此文件暂无缩略图")).font(.caption)
                    Text(tr("可用快速预览或 Finder 查看")).font(.system(size: 10))
                }.foregroundStyle(Theme.muted)
            } else { ProgressView(tr("载入预览…")).controlSize(.small) }
        }
        .task(id: url) {
            image = nil; failed = false
            let request = QLThumbnailGenerator.Request(fileAt: url, size: NSSize(width: 400, height: 400), scale: 2, representationTypes: .thumbnail)
            let result: NSImage? = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                        continuation.resume(returning: representation?.nsImage)
                    }
                }
            } onCancel: { QLThumbnailGenerator.shared.cancel(request) }
            guard !Task.isCancelled else { return }
            image = result; failed = result == nil
        }
    }
}
