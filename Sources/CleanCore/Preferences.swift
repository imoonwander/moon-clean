import Foundation

public enum ApplicationSort: String, CaseIterable, Sendable {
    case size, name, lastUsed, useCount, useTime
    public var label: String {
        switch self {
        case .size: "按占用排序"
        case .name: "按名称排序"
        case .lastUsed: "最近使用 · 最久优先"
        case .useCount: "使用次数 · 少到多"
        case .useTime: "前台时长 · 短到长"
        }
    }
}

public final class Preferences {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public var usageTrackingEnabled: Bool {
        get { defaults.bool(forKey: "usageTrackingEnabled") }
        set { defaults.set(newValue, forKey: "usageTrackingEnabled") }
    }
    public var showAllAITools: Bool {
        get { defaults.bool(forKey: "showAllAITools") }
        set { defaults.set(newValue, forKey: "showAllAITools") }
    }
    public var minimumBytes: Int64 {
        get {
            let value = defaults.object(forKey: "largeFileMinimumBytes") as? NSNumber
            let number = value?.int64Value ?? 100_000_000
            return Self.thresholds.contains(number) ? number : 100_000_000
        }
        set { if Self.thresholds.contains(newValue) { defaults.set(newValue, forKey: "largeFileMinimumBytes") } }
    }
    public var appLanguage: String {
        get { defaults.string(forKey: "appLanguage") ?? AppLanguage.system.rawValue }
        set { defaults.set(newValue, forKey: "appLanguage") }
    }
    public var applicationSort: ApplicationSort {

        get { ApplicationSort(rawValue: defaults.string(forKey: "applicationSort") ?? "") ?? .size }
        set { defaults.set(newValue.rawValue, forKey: "applicationSort") }
    }
    public static let thresholds: [Int64] = [100_000_000, 500_000_000, 1_000_000_000]
}
