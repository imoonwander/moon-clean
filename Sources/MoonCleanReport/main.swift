import CleanCore
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
func take(_ option: String) -> String? {
    guard let i = args.firstIndex(of: option) else { return nil }
    args.remove(at: i)
    guard i < args.count, !args[i].hasPrefix("--") else { fail("Missing value for " + option) }
    return args.remove(at: i)
}
func flag(_ option: String) -> Bool {
    guard let i = args.firstIndex(of: option) else { return false }
    args.remove(at: i)
    return true
}
func path(_ value: String) -> URL {
    let raw = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
    // macOS presents these system aliases even for private temporary directories.
    for prefix in ["/tmp", "/var"] where raw.path == prefix || raw.path.hasPrefix(prefix + "/") {
        return URL(fileURLWithPath: "/private" + raw.path)
    }
    return raw
}

let skill = take("--skill").map(path) ?? Bundle.main.executableURL!.deletingLastPathComponent().deletingLastPathComponent()
guard let version = try? String(contentsOf: skill.appendingPathComponent("VERSION"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) else {
    fail("Missing Skill resources. Run scripts/moon-clean from the packaged Skill.")
}
let usage = "moon-clean folder|app|applications PATH | tools | full [--redact] [--top 1..100] [--output HTML] [--json-output JSON] [--force] | version [--remote]"
if flag("--help") { print(usage); exit(0) }
if args.first == "version" || args.first == "--version" {
    args.removeFirst()
    let remote = flag("--remote")
    var latest = take("--latest")
    guard args.isEmpty, !remote || latest == nil else { fail(usage) }
    var payload: [String: Any] = ["current": version, "checked_remote": remote]
    if remote {
        let url = URL(string: "https://raw.githubusercontent.com/imoonwander/moon-clean/main/VERSION")!
        guard let value = try? String(contentsOf: url, encoding: .utf8) else { fail("Remote version unknown") }
        latest = value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if let latest {
        guard latest.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil else { fail("Invalid version") }
        payload["latest"] = latest
        payload["outdated"] = version.compare(latest, options: .numeric) == .orderedAscending
    }
    print(String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self))
    exit(0)
}

let redact = flag("--redact"), force = flag("--force")
let htmlOutput = take("--output").map(path), jsonOutput = take("--json-output").map(path)
let home = ProcessInfo.processInfo.environment["HOME"].map(path) ?? FileManager.default.homeDirectoryForCurrentUser
guard let top = Int(take("--top") ?? "15"), (1...100).contains(top), let mode = args.first,
      ["app","applications","folder","tools","full"].contains(mode),
      args.count == 2 || (args.count == 1 && ["tools","full"].contains(mode)) else { fail(usage) }
let target = args.count == 2 ? path(args[1]) : home
let directory = home.appendingPathComponent(".moon-clean/reports")
let stamp = UUID().uuidString
let html = htmlOutput ?? directory.appendingPathComponent("report-\(mode)-\(stamp)-\(redact ? "redacted" : "private").html")
let json = jsonOutput ?? html.deletingPathExtension().appendingPathExtension("json")
guard html.path != json.path else { fail("Choose distinct output files") }

func prepare(_ folder: URL) throws {
    let fm = FileManager.default
    if !fm.fileExists(atPath: folder.path) {
        try prepare(folder.deletingLastPathComponent())
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }
    try FileInspection.validateAncestors(folder)
}
func write(_ data: Data, to url: URL) throws {
    let temp = url.deletingLastPathComponent().appendingPathComponent(".report-" + UUID().uuidString)
    try data.write(to: temp, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: temp) }
    if force {
        if rename(temp.path, url.path) != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    } else {
        try FileManager.default.linkItem(at: temp, to: url)
    }
}

umask(0o077)
do {
    for location in [html, json] {
        try prepare(location.deletingLastPathComponent())
        if !force && FileManager.default.fileExists(atPath: location.path) { fail("Output already exists") }
    }
    if htmlOutput == nil {
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }
    let data = try ReportInventory.generate(mode: mode, target: target, home: home, top: top, redact: redact, version: version)
    let safe = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
        .replacingOccurrences(of: ">", with: "\\u003e").replacingOccurrences(of: "&", with: "\\u0026")
    let icon = try Data(contentsOf: skill.appendingPathComponent("assets/moon-clean-icon-64.png"))
    let template = try String(contentsOf: skill.appendingPathComponent("assets/report-template.html"), encoding: .utf8)
    let page = template.replacingOccurrences(of: "__BRAND_ICON__", with: "data:image/png;base64," + icon.base64EncodedString())
        .replacingOccurrences(of: "__REPORT_DATA__", with: safe)
    try write(data, to: json)
    try write(Data(page.utf8), to: html)
    print("Report: \(html.path)\nJSON: \(json.path)")
} catch { fail(error.localizedDescription) }
