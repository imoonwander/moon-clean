import CleanCore
import Foundation

// Read-only development probe. It cannot construct plans, move files or save raw inventory.
guard CommandLine.arguments.contains("--live") else {
    fputs("Usage: MoonCleanAudit --live [--applications|--hidden]\nRead-only metadata audit; prints aggregate counts only.\n", stderr)
    exit(2)
}
let token = ScanCancellation()
DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 45) { token.cancel() }
let started = Date()
let scanner = CleanCore.Scanner()
let report = CommandLine.arguments.contains("--hidden")
    ? scanner.hiddenStorage(in: scanner.home, cancellation: token)
    : CommandLine.arguments.contains("--applications")
    ? scanner.applications(cancellation: token)
    : scanner.cleanup(cancellation: token)
let data: [String: Any] = [
    "mode": "read-only-live-metadata",
    "section": CommandLine.arguments.contains("--hidden") ? "hidden" : CommandLine.arguments.contains("--applications") ? "applications" : "cleanup",
    "recordedAt": ISO8601DateFormatter().string(from: Date()),
    "status": report.cancelled ? "partial-cancelled" : (report.issues.isEmpty ? "complete-within-scope" : "complete-with-omissions"),
    "elapsedSeconds": Date().timeIntervalSince(started),
    "locationsChecked": report.inspectedLocations,
    "applicationsMeasured": report.applications.count,
    "candidateCount": report.items.filter { $0.canSelect }.count,
    "protectedCount": report.items.filter { $0.kind == .personal || $0.restriction != nil }.count,
    "partialMeasurements": report.items.filter { !$0.measurement.complete }.count,
    "omissionCount": report.issues.count,
    "movesPerformed": 0
]
let output = try JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys])
FileHandle.standardOutput.write(output)
FileHandle.standardOutput.write(Data("\n".utf8))
