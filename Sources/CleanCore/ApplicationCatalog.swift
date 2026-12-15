import Foundation

public enum ApplicationCategory: String, CaseIterable, Sendable {
    case office = "效率办公", development = "开发工具", creative = "创作影音", social = "社交", games = "游戏", utilities = "系统工具", other = "其他类别", unknown = "未分类"
    public init(declared: String?) {
        guard let declared, !declared.isEmpty else { self = .unknown; return }
        switch declared {
        case "public.app-category.business", "public.app-category.productivity", "public.app-category.finance": self = .office
        case "public.app-category.developer-tools": self = .development
        case "public.app-category.graphics-design", "public.app-category.photography", "public.app-category.video", "public.app-category.music": self = .creative
        case "public.app-category.social-networking": self = .social
        case "public.app-category.utilities": self = .utilities
        case "public.app-category.games": self = .games
        case "public.app-category.education", "public.app-category.entertainment", "public.app-category.healthcare-fitness",
             "public.app-category.lifestyle", "public.app-category.medical", "public.app-category.news", "public.app-category.reference",
             "public.app-category.sports", "public.app-category.travel", "public.app-category.weather": self = .other
        case "public.app-category.action-games", "public.app-category.adventure-games", "public.app-category.arcade-games",
             "public.app-category.board-games", "public.app-category.card-games", "public.app-category.casino-games", "public.app-category.dice-games",
             "public.app-category.educational-games", "public.app-category.family-games", "public.app-category.kids-games", "public.app-category.music-games",
             "public.app-category.puzzle-games", "public.app-category.racing-games", "public.app-category.role-playing-games", "public.app-category.simulation-games",
             "public.app-category.sports-games", "public.app-category.strategy-games", "public.app-category.trivia-games", "public.app-category.word-games": self = .games
        default: self = .unknown
        }
    }
}

/// Metadata only. Never measures app contents or associated user folders.
public struct ApplicationCatalog: Sendable {
    public let applications: [ApplicationIdentity]
    public let issues: [String]
    public let scannedAt: Date
    public let cancelled: Bool
}
