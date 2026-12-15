import Foundation

/// Display-only projection. No file identities, candidate paths or cleanup instructions.
public struct ReportSnapshot: Decodable, Sendable {
    public struct Summary: Decodable, Sendable {
        public struct Metric: Decodable, Sendable {
            public let label: String
            public let value: String
        }
        public let metrics: [Metric]
    }
    let schema_version: Int
    let mode: String
    public let redacted: Bool
    public let summary: Summary
    public let omission_count: Int?

    public static func read(_ url: URL, mode: String) -> Self? {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false,
              let size = info.fileSize, size <= 16 * 1024 * 1024,
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(Self.self, from: data),
              snapshot.schema_version == 1, snapshot.mode == mode else { return nil }
        return snapshot
    }
}
