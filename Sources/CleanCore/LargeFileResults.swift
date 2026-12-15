import Foundation
import UniformTypeIdentifiers

public enum LargeFileType: String, CaseIterable, Sendable {
    case all = "全部类型", video = "视频", audio = "音频", image = "图片", archive = "压缩与安装包", document = "文档", other = "其他"
    public func matches(_ url: URL) -> Bool {
        if self == .all { return true }
        let ext = url.pathExtension.lowercased()
        if ["zip", "rar", "7z", "gz", "bz2", "xz", "tar", "dmg", "iso", "pkg"].contains(ext) { return self == .archive }
        guard let type = UTType(filenameExtension: ext) else { return self == .other }
        if type.conforms(to: .movie) { return self == .video }
        if type.conforms(to: .audio) { return self == .audio }
        if type.conforms(to: .image) { return self == .image }
        if type.conforms(to: .text) || type.conforms(to: .pdf) || ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key"].contains(ext) { return self == .document }
        return self == .other
    }
}
public enum LargeFileSort: String, CaseIterable, Sendable {
    case size = "大小优先", name = "名称", oldest = "修改最早", newest = "修改最新"
}
public enum LargeFileResults {
    public static func displayBytes(_ item: ScanItem) -> Int64 {
        item.owner == "隐藏文件夹" ? item.measurement.bytes : item.stamp.size
    }
    public static func filter(_ items: [ScanItem], minimumBytes: Int64, query: String, type: LargeFileType, sort: LargeFileSort) -> [ScanItem] {
        items.filter {
            displayBytes($0) >= minimumBytes && type.matches($0.url) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }.sorted {
            switch sort {
            case .size: return displayBytes($0) == displayBytes($1) ? $0.id < $1.id : displayBytes($0) > displayBytes($1)
            case .name: return $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending
            case .oldest: return $0.stamp.modified == $1.stamp.modified ? $0.id < $1.id : $0.stamp.modified < $1.stamp.modified
            case .newest: return $0.stamp.modified == $1.stamp.modified ? $0.id < $1.id : $0.stamp.modified > $1.stamp.modified
            }
        }
    }
}
