import Foundation

public enum CleanupPolicy {
    /// Shared by discovery, row selection and execution so protected files never look actionable.
    public static func largeFileRestriction(_ url: URL, scope: URL, home: URL) -> String? {
        let sourceExtensions: Set<String> = ["swift", "rs", "c", "h", "cpp", "m", "mm", "py", "js", "ts", "tsx", "jsx", "vue", "go", "java", "kt", "sh"]
        if sourceExtensions.contains(url.pathExtension.lowercased()) { return "源码文件受保护，仅供查看。" }
        var ancestor = url.deletingLastPathComponent()
        while ancestor.path != "/" {
            if FileManager.default.fileExists(atPath: ancestor.appendingPathComponent(".git").path) {
                return "Git 项目内的文件受保护，仅供查看。"
            }
            ancestor.deleteLastPathComponent()
        }
        let protected = ["/System", "/Library", "/Applications", "/bin", "/sbin", "/usr", "/private", "/var", "/tmp", home.appendingPathComponent("Library").path]
        if scope.path == "/" || scope.path == home.path || protected.contains(where: { scope.path == $0 || scope.path.hasPrefix($0 + "/") }) {
            return "此目录属于系统或整个人目录范围，仅供查看；请选择具体个人文件夹。"
        }
        guard url.path.hasPrefix(scope.path + "/") else { return "文件不在所选文件夹内。" }
        let relative = String(url.path.dropFirst(scope.path.count)).split(separator: "/")
        if relative.contains(where: { $0.hasPrefix(".") }) { return "隐藏文件受保护。" }
        return nil
    }
}
