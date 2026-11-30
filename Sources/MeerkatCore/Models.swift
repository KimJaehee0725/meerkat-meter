import Foundation

public enum Service: String, Codable, CaseIterable, Sendable {
    case claude, codex, liteLLM, openRouter
    public var title: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .liteLLM: return "LiteLLM"
        case .openRouter: return "OpenRouter"
        }
    }
    public var usesAPIKey: Bool { self == .liteLLM || self == .openRouter }
}
public enum DisplayPreset: String, Codable, CaseIterable, Sendable { case both, compact, reset }
public enum ValueSource: String, Codable, Sendable { case manual, claudeCode, codex, liteLLM, openRouter }
public struct UsageWindow: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var usedPercent: Double
    public var resetsAt: Date?
    public var durationMinutes: Int?
    public init(id: String, name: String, usedPercent: Double, resetsAt: Date? = nil, durationMinutes: Int? = nil) {
        self.id = id; self.name = name; self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.durationMinutes = durationMinutes
    }
    public var remaining: Double { max(0, min(100, 100 - usedPercent)) }
}
public struct UsageSnapshot: Codable, Equatable, Sendable {
    public var windows: [UsageWindow]
    public var fetchedAt: Date
    public var source: ValueSource
    public var creditUsage: CreditUsage?
    public init(windows: [UsageWindow], fetchedAt: Date = Date(), source: ValueSource, creditUsage: CreditUsage? = nil) {
        self.windows = windows; self.fetchedAt = fetchedAt; self.source = source; self.creditUsage = creditUsage
    }
}
public struct CreditUsage: Codable, Equatable, Sendable {
    public enum Scope: String, Codable, Sendable { case key, account }
    public let scope: Scope
    public let used: Double
    public let remaining: Double?
    public let total: Double?
    public func showsRemaining(_ preferred: Bool) -> Bool { preferred && remaining != nil }
    public func displayAmount(showRemaining: Bool) -> Double { showRemaining ? (remaining ?? used) : used }
}
public struct Profile: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var service: Service
    public var showInMenuBar: Bool = true
    public var preset: DisplayPreset = .both
    public var showRemaining: Bool = true
    public var customThresholds: [Double]?
    public var liteLLMBaseURL: String?
    public var snapshot: UsageSnapshot?
    public var error: String?
    public init(id: UUID = UUID(), name: String, service: Service) { self.id = id; self.name = name; self.service = service }
}
public struct AppSettings: Codable, Equatable, Sendable {
    public var language: String = "ko"
    public var refreshMinutes: Double = 30
    public var thresholds: [Double] = [20, 10]
    public var notificationsEnabled: Bool = true
    public var showDockIcon: Bool = false
    public var launchAtLogin: Bool = true
    public var githubRepository: String = ""
    public init() {}
    public var staleInterval: TimeInterval { refreshMinutes > 120 ? refreshMinutes * 120 : 7200 }
}
public struct StoredState: Codable, Sendable {
    public var profiles: [Profile] = []
    public var settings = AppSettings()
    public var onboardingComplete = false
    public init() {}
}
public enum UsageFormatting {
    public static func credits(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        if value > 0 && value < 0.01 { return "<$0.01" }
        return formatter.string(from: NSNumber(value: value)) ?? "?"
    }
    public static func percent(_ value: Double) -> String { guard value.isFinite else { return "?" }; if value > 0 && value < 0.5 { return "<1%" }; return "\(Int(max(0, min(100, value)).rounded()))%" }
    public static func isStale(_ snapshot: UsageSnapshot, settings: AppSettings, now: Date = Date()) -> Bool { now.timeIntervalSince(snapshot.fetchedAt) >= settings.staleInterval }
    public static func lowestRemaining(_ snapshot: UsageSnapshot) -> Double? { snapshot.windows.map(\.remaining).min() }
}
public enum SharedStorage {
    public static var directory: URL {
        if let override = ProcessInfo.processInfo.environment["MEERKAT_DATA_DIR"], override.hasPrefix("/") { return URL(fileURLWithPath: override, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MeerkatMeter", isDirectory: true)
    }
    public static var stateURL: URL { directory.appendingPathComponent("state.json") }
    public static func load() throws -> StoredState { try JSONDecoder().decode(StoredState.self, from: Data(contentsOf: stateURL)) }
    public static func save(_ state: StoredState) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateURL.path)
    }
}
