import Darwin
import Foundation

public enum ClaudeUsageProvider {
    public static func fetch(profileID: UUID) async throws -> UsageSnapshot {
        let config = ClaudeBridge.profileDirectory(profileID).appendingPathComponent("Config", isDirectory: true)
        return try await Task.detached(priority: .utility) {
            try parse(run(config: config))
        }.value
    }

    private static func run(config: URL) throws -> String {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        let systemPaths = [home.appendingPathComponent(".local/bin").path, "/opt/homebrew/bin", "/usr/local/bin"]
        let userPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        guard let executable = (systemPaths + userPaths).map({ URL(fileURLWithPath: $0).appendingPathComponent("claude") })
            .first(where: { manager.isExecutableFile(atPath: $0.path) }) else {
            throw ProviderError.unavailable("Claude Code is not installed")
        }
        let directory = manager.temporaryDirectory.appendingPathComponent("meerkat-usage-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: directory) }

        var environment = ProcessInfo.processInfo.environment.filter { name, _ in
            !["ANTHROPIC_", "CLAUDE_CODE_", "CLAUDE_SECURESTORAGE_"].contains { name.hasPrefix($0) }
        }
        environment["CLAUDE_CONFIG_DIR"] = config.path
        environment["PATH"] = (systemPaths + userPaths).joined(separator: ":")
        environment["NO_COLOR"] = "1"

        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["--safe-mode", "--strict-mcp-config", "--tools", "", "--no-session-persistence", "-p", "/usage"]
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            if process.isRunning {
                process.terminate()
                let end = ProcessInfo.processInfo.systemUptime + 0.5
                while process.isRunning && ProcessInfo.processInfo.systemUptime < end {
                    Thread.sleep(forTimeInterval: 0.01)
                }
                if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }
            }
            process.waitUntilExit()
        }

        let reader = output.fileHandleForReading
        var bytes = Data()
        let end = ProcessInfo.processInfo.systemUptime + 15
        while ProcessInfo.processInfo.systemUptime < end {
            let remaining = end - ProcessInfo.processInfo.systemUptime
            var pending = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pending, 1, Int32(max(1, remaining * 1000)))
            if ready == 0 { break }
            if ready < 0 {
                if errno == EINTR { continue }
                throw ProviderError.unavailable("Could not read Claude Code output")
            }
            let batch = reader.availableData
            if batch.isEmpty {
                guard let report = String(data: bytes, encoding: .utf8) else { throw ProviderError.invalidResponse }
                return report
            }
            bytes.append(batch)
            guard bytes.count <= 256_000 else { throw ProviderError.invalidResponse }
        }
        throw ProviderError.timeout
    }

    static func parse(_ report: String, now: Date = Date()) throws -> UsageSnapshot {
        let pattern = #"(?im)^\s*(Current session|Current week \(all models\)):\s*(\d{1,3}(?:\.\d+)?)% used(?:[^\S\r\n]*[·•][^\S\r\n]*resets ([A-Za-z]{3} \d{1,2} at \d{1,2}:\d{2}[ap]m) \(([^)\r\n]+)\))?"#
        let expression = try NSRegularExpression(pattern: pattern)
        var windows: [String: UsageWindow] = [:]
        for row in expression.matches(in: report, range: NSRange(report.startIndex..., in: report)) {
            func field(_ index: Int) -> String? {
                Range(row.range(at: index), in: report).map { String(report[$0]) }
            }
            guard let label = field(1), let raw = field(2), let used = Double(raw), (0...100).contains(used) else { continue }
            let weekly = label.lowercased().hasPrefix("current week")
            let id = weekly ? "seven_day" : "five_hour"
            let reset = resetDate(text: field(3), zone: field(4), now: now)
            windows[id] = UsageWindow(id: id, name: weekly ? "7d" : "5h", usedPercent: used,
                                      resetsAt: reset, durationMinutes: weekly ? 10_080 : 300)
        }
        let ordered = ["five_hour", "seven_day"].compactMap { windows[$0] }
        guard !ordered.isEmpty else { throw ProviderError.invalidResponse }
        return UsageSnapshot(windows: ordered, fetchedAt: now, source: .claudeCode)
    }

    private static func resetDate(text: String?, zone: String?, now: Date) -> Date? {
        guard let text, let zone, let timeZone = TimeZone(identifier: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy MMM d 'at' h:mma"
        let year = calendar.component(.year, from: now)
        return (year...(year + 1)).compactMap { formatter.date(from: "\($0) \(text)") }
            .first { $0.timeIntervalSince(now) >= -60 && $0.timeIntervalSince(now) < 8 * 86_400 }
    }
}
