import Foundation
import CryptoKit

public struct ClaudeSessionEvent: Sendable {
    public let id: String
    public let receivedAt: Date
    public let snapshot: UsageSnapshot
    public init(id: String, receivedAt: Date, snapshot: UsageSnapshot) { self.id = id; self.receivedAt = receivedAt; self.snapshot = snapshot }
}
public enum ClaudeBridge {
    private static var inbox: URL { SharedStorage.directory.appendingPathComponent("ClaudeInbox", isDirectory: true) }
    private static var settings: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json") }
    private static var bridge: URL {
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("bin/MeerkatBridge")
        if let bundled, FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled }
        return URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("MeerkatBridge")
    }
    public static func profileDirectory(_ id: UUID, storageDirectory: URL = SharedStorage.directory) -> URL {
        storageDirectory.appendingPathComponent("Claude/\(id.uuidString)", isDirectory: true)
    }
    public static func profileBridgeDirectory(_ id: UUID, storageDirectory: URL = SharedStorage.directory) -> URL {
        profileDirectory(id, storageDirectory: storageDirectory).appendingPathComponent("Integration", isDirectory: true)
    }

    public static func prepareLauncher(
        profileID: UUID,
        login: Bool,
        storageDirectory: URL = SharedStorage.directory,
        bridgeURL: URL? = nil
    ) throws -> URL {
        let profile = profileDirectory(profileID, storageDirectory: storageDirectory)
        let integration = profileBridgeDirectory(profileID, storageDirectory: storageDirectory)
        let config = profile.appendingPathComponent("Config", isDirectory: true)
        try install(settingsURL: config.appendingPathComponent("settings.json"),
                    bridgeURL: bridgeURL ?? bridge, storageDirectory: integration, profileID: profileID)
        let launcher = integration.appendingPathComponent(login ? "Claude Login.command" : "Claude Code.command")
        let script = """
        #!/bin/zsh
        export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
        unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL ANTHROPIC_PROFILE CLAUDE_CODE_OAUTH_TOKEN
        unset ANTHROPIC_FEDERATION_RULE_ID ANTHROPIC_ORGANIZATION_ID ANTHROPIC_IDENTITY_TOKEN_FILE
        unset CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY CLAUDE_SECURESTORAGE_CONFIG_DIR
        export CLAUDE_CONFIG_DIR=\(config.path.shellQuoted)
        export MEERKAT_DATA_DIR=\(storageDirectory.path.shellQuoted)
        if ! command -v claude >/dev/null 2>&1; then
            printf '%s\\n' 'Claude Code를 설치한 뒤 다시 시도하세요. Install Claude Code and try again.' 'https://code.claude.com/docs/en/quickstart'
            exit 127
        fi
        exec claude\(login ? " auth login --claudeai" : "")

        """
        try script.write(to: launcher, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
        return launcher
    }

    public static func isManaged(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: profileBridgeDirectory(id)
            .appendingPathComponent("claude-statusline-install.json").path)
    }

    public static func disconnectProfile(_ id: UUID) throws {
        let integration = profileBridgeDirectory(id)
        let fm = FileManager.default
        let marker = integration.appendingPathComponent("claude-statusline-install.json")
        guard fm.fileExists(atPath: marker.path) else { return }
        let settingsURL = profileDirectory(id).appendingPathComponent("Config/settings.json")
        try uninstall(settingsURL: settingsURL, storageDirectory: integration, requireOwnership: false)
        try fm.removeItem(at: integration)
    }
    public static func parse(_ data: Data, now: Date = Date()) throws -> ClaudeSessionEvent {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let id = root["session_id"] as? String, !id.isEmpty, id.count <= 128, id.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil, let rates = root["rate_limits"] as? [String: Any] else { throw ProviderError.invalidResponse }
        let received = (root["observed_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? now
        let windows: [UsageWindow] = [("five_hour", "5h"), ("seven_day", "7d"), ("spend_limit", "Spend")].compactMap { key, name in
            guard let item = rates[key] as? [String: Any], let value = item["used_percentage"] as? NSNumber, value.doubleValue.isFinite, (0...100).contains(value.doubleValue) else { return nil }
            let duration: Int?
            switch key {
            case "five_hour": duration = 300
            case "seven_day": duration = 10_080
            default:
                switch item["period"] as? String {
                case "daily": duration = 1_440
                case "weekly": duration = 10_080
                case "monthly": duration = 43_200
                default: duration = nil
                }
            }
            return UsageWindow(id: key, name: name, usedPercent: value.doubleValue,
                               resetsAt: (item["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
                               durationMinutes: duration)
        }
        guard !windows.isEmpty else { throw ProviderError.unavailable("No Claude usage windows returned") }
        return ClaudeSessionEvent(id: id, receivedAt: received, snapshot: UsageSnapshot(windows: windows, fetchedAt: received, source: .claudeCode))
    }
    // A status-line invocation is not evidence of a new server observation.
    public static func persist(_ data: Data, directory: URL, observedAt: Date = Date(), retainLatest: Bool = false) throws {
        let event = try parse(data, now: observedAt)
        let fm = FileManager.default
        let cache = directory.appendingPathComponent(".observations", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: cache, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let cachedURL = cache.appendingPathComponent(event.id + ".json")
        var rates: [String: [String: Any]] = [:]
        for window in event.snapshot.windows {
            var value: [String: Any] = ["used_percentage": window.usedPercent]
            if let reset = window.resetsAt { value["resets_at"] = reset.timeIntervalSince1970 }
            if window.id == "spend_limit" {
                switch window.durationMinutes {
                case 1_440: value["period"] = "daily"
                case 10_080: value["period"] = "weekly"
                case 43_200: value["period"] = "monthly"
                default: break
                }
            }
            rates[window.id] = value
        }
        let rateData = try JSONSerialization.data(withJSONObject: rates, options: [.sortedKeys])
        let digest = SHA256.hash(data: rateData).map { String(format: "%02x", $0) }.joined()
        let previous = (try? Data(contentsOf: cachedURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let timestamp = previous?["digest"] as? String == digest ? (previous?["observed_at"] as? NSNumber)?.doubleValue ?? observedAt.timeIntervalSince1970 : observedAt.timeIntervalSince1970
        let payload: [String: Any] = ["session_id": event.id, "observed_at": timestamp, "rate_limits": rates]
        let output = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let cacheData = try JSONSerialization.data(withJSONObject: ["digest": digest, "observed_at": timestamp], options: [.sortedKeys])
        for (url, data) in [(cachedURL, cacheData), (directory.appendingPathComponent(event.id + ".json"), output)] {
            try data.write(to: url, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        // Prune inactive sessions after seven days; never discard this session's timestamp.
        if let files = try? fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for file in files where file != cachedURL {
                if let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, observedAt.timeIntervalSince(modified) > 7 * 86400 {
                    try? fm.removeItem(at: file)
                    if retainLatest { try? fm.removeItem(at: directory.appendingPathComponent(file.lastPathComponent)) }
                }
            }
        }
    }
    public static func readPending() throws -> [ClaudeSessionEvent] { try readPending(directory: inbox) }
    public static func readPending(directory: URL, newestFirst: Bool = false) throws -> [ClaudeSessionEvent] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        var files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey], options: [.skipsHiddenFiles]).filter { $0.pathExtension == "json" }
        if newestFirst {
            files = files.map { url in
                (url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            }.sorted { $0.1 > $1.1 }.map { $0.0 }
        }
        return files.prefix(1000).compactMap { url in
            guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map({ $0 <= 65536 }) == true, let data = try? Data(contentsOf: url), let event = try? parse(data), url.deletingPathExtension().lastPathComponent == event.id else { return nil }; return event
        }
    }
    public static func removeEvent(id: String) throws {
        guard id.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else { throw ProviderError.invalidResponse }
        let url = inbox.appendingPathComponent(id + ".json"); if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
    public static func removeSession(id: String) throws { try removeSession(id: id, directory: inbox) }
    public static func removeSession(id: String, directory: URL) throws {
        guard id.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else { throw ProviderError.invalidResponse }
        for url in [directory.appendingPathComponent(id + ".json"), directory.appendingPathComponent(".observations/" + id + ".json")] {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }
    public static func install() throws { try install(settingsURL: settings, bridgeURL: bridge, storageDirectory: SharedStorage.directory) }
    static func install(settingsURL: URL, bridgeURL: URL, storageDirectory: URL, profileID: UUID? = nil) throws {
        let fm = FileManager.default
        let backup = storageDirectory.appendingPathComponent("claude-statusline-backup.json")
        let marker = storageDirectory.appendingPathComponent("claude-statusline-install.json")
        try fm.createDirectory(at: storageDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: storageDirectory.appendingPathComponent("ClaudeInbox"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var config: [String: Any] = [:]
        if fm.fileExists(atPath: settingsURL.path) { guard let object = try JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL)) as? [String: Any] else { throw ProviderError.invalidResponse }; config = object }
        let newCommand = bridgeURL.path.shellQuoted + (profileID.map { " " + $0.uuidString } ?? "")
        guard fm.isExecutableFile(atPath: bridgeURL.path) else { throw ProviderError.unavailable("MeerkatBridge executable is missing") }
        if config["statusLine"] != nil && !(config["statusLine"] is [String: Any]) { throw ProviderError.unavailable("Unsupported existing Claude status line") }
        let old = config["statusLine"] as? [String: Any]
        if let old, (old["type"] as? String != "command" || !(old["command"] is String)) { throw ProviderError.unavailable("Unsupported existing Claude status line") }
        let currentCommand = old?["command"] as? String
        let previousCommand = (try? Data(contentsOf: marker)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["command"] as? String
        let owned = previousCommand != nil && previousCommand == currentCommand && fm.fileExists(atPath: backup.path)
        if !owned && currentCommand?.contains("MeerkatBridge") == true { throw ProviderError.unavailable("Existing Meerkat bridge cannot be safely identified") }
        if !owned {
            let data = try JSONSerialization.data(withJSONObject: ["statusLine": (old as Any?) ?? NSNull()])
            try data.write(to: backup, options: .atomic); try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        }
        var wrapper = old ?? [:]
        wrapper["type"] = "command"
        wrapper["command"] = newCommand
        config["statusLine"] = wrapper
        try fm.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Write the marker first, so interruptions cannot turn our helper into the user's original command.
        try JSONSerialization.data(withJSONObject: ["command": newCommand]).write(to: marker, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: marker.path)
        try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys]).write(to: settingsURL, options: .atomic)
    }
    public static func uninstall() throws {
        try uninstall(settingsURL: settings, storageDirectory: SharedStorage.directory)
    }
    private static func uninstall(settingsURL: URL, storageDirectory: URL, requireOwnership: Bool = true) throws {
        let marker = storageDirectory.appendingPathComponent("claude-statusline-install.json")
        let backup = storageDirectory.appendingPathComponent("claude-statusline-backup.json")
        guard let settingsData = try? Data(contentsOf: settingsURL),
              var config = (try? JSONSerialization.jsonObject(with: settingsData)) as? [String: Any],
              let current = config["statusLine"] as? [String: Any],
              let command = current["command"] as? String,
              let metadata = try JSONSerialization.jsonObject(with: Data(contentsOf: marker)) as? [String: Any],
              command == metadata["command"] as? String else {
            if requireOwnership { throw ProviderError.unavailable("Claude status line changed; restore it manually") }
            return
        }
        guard let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: backup)) as? [String: Any] else {
            throw ProviderError.invalidResponse
        }
        if saved["statusLine"] is NSNull { config.removeValue(forKey: "statusLine") } else { config["statusLine"] = saved["statusLine"] }
        try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys]).write(to: settingsURL, options: .atomic)
        try FileManager.default.removeItem(at: backup)
        try FileManager.default.removeItem(at: marker)
    }

}
private extension String { var shellQuoted: String { "'" + replacingOccurrences(of: "'", with: "'\\''") + "'" } }
