import Foundation
import Darwin

public enum ProviderError: Error, LocalizedError {
    case unavailable(String), invalidResponse, timeout
    public var errorDescription: String? { switch self { case .unavailable(let s): return s; case .invalidResponse: return "Invalid provider response"; case .timeout: return "Provider request timed out" } }
}

public enum CodexResponseParser {
    public static func parse(_ data: Data, now: Date = Date()) throws -> UsageSnapshot {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ProviderError.invalidResponse }
        let result = root["result"] as? [String: Any] ?? root
        var buckets = result["rateLimitsByLimitId"] as? [String: [String: Any]] ?? [:]
        if buckets.isEmpty, let single = result["rateLimits"] as? [String: Any] { buckets[single["limitId"] as? String ?? "codex"] = single }
        var windows: [UsageWindow] = []
        for key in buckets.keys.sorted() {
            guard let bucket = buckets[key] else { continue }
            for slot in ["primary", "secondary"] {
                guard let item = bucket[slot] as? [String: Any], let used = item["usedPercent"] as? NSNumber, used.doubleValue.isFinite, (0...100).contains(used.doubleValue) else { continue }
                let duration = (item["windowDurationMins"] as? NSNumber)?.intValue
                let name = duration == 300 ? "5h" : duration == 10080 ? "7d" : duration.map { "\($0) min" } ?? slot
                let label = buckets.count > 1 ? "\(bucket["limitName"] as? String ?? key) \(name)" : name
                let reset = (item["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                windows.append(UsageWindow(id: "\(key).\(slot)", name: label, usedPercent: used.doubleValue, resetsAt: reset, durationMinutes: duration))
            }
            if let item = bucket["individualLimit"] as? [String: Any], let remaining = item["remainingPercent"] as? NSNumber {
                windows.append(UsageWindow(id: "\(key).individualLimit", name: "\(key) spend", usedPercent: 100 - remaining.doubleValue, resetsAt: (item["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }))
            }
        }
        guard !windows.isEmpty else { throw ProviderError.unavailable("No usage windows returned") }
        return UsageSnapshot(windows: windows, fetchedAt: now, source: .codex)
    }
}

public actor CodexProvider {
    private struct RPCError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
    private let profileID: UUID
    private let executableOverride: URL?
    private let storageOverride: URL?
    private let requestTimeout: TimeInterval
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
    private var nextID = 0
    public init(profileID: UUID) { self.profileID = profileID; executableOverride = nil; storageOverride = nil; requestTimeout = 20 }
    init(profileID: UUID, executableURL: URL, storageDirectory: URL, requestTimeout: TimeInterval = 1) {
        self.profileID = profileID; executableOverride = executableURL; storageOverride = storageDirectory; self.requestTimeout = requestTimeout
    }
    public func login() async throws -> URL? {
        try startIfNeeded()
        let result = try request("account/login/start", params: ["type": "chatgpt"])
        guard let value = result["authUrl"] as? String, let url = URL(string: value), url.scheme == "https" else { throw ProviderError.invalidResponse }
        return url
    }
    public func fetch() async throws -> UsageSnapshot {
        try startIfNeeded()
        let result = try request("account/rateLimits/read", params: [:])
        return try CodexResponseParser.parse(JSONSerialization.data(withJSONObject: result))
    }
    deinit { if let process { Self.terminateAndWait(process) } }
    private static func terminateAndWait(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(2)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
    }
    private func invalidate() {
        if let process { Self.terminateAndWait(process) }
        process = nil; input = nil; output = nil; buffer = Data()
    }
    public func stop() async { invalidate() }
    private func protectCredentials() {
        let root = (storageOverride ?? SharedStorage.directory).appendingPathComponent("Codex/\(profileID.uuidString)", isDirectory: true)
        let file = root.appendingPathComponent("auth.json")
        if FileManager.default.fileExists(atPath: file.path) { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
    }
    private func startIfNeeded() throws {
        if process?.isRunning == true { return }
        let fm = FileManager.default
        let home = (storageOverride ?? SharedStorage.directory).appendingPathComponent("Codex/\(profileID.uuidString)", isDirectory: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home.path)
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("bin/codex").path
        var env = ProcessInfo.processInfo.environment
        let installDirectories = [fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
                                  "/opt/homebrew/bin", "/usr/local/bin"]
        let inheritedDirectories = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        let directories = (installDirectories + inheritedDirectories + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
            .filter { $0.hasPrefix("/") }
        env["PATH"] = directories.joined(separator: ":")
        let candidates = [executableOverride?.path, bundled].compactMap { $0 }
            + directories.map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("codex").path }
        guard let executable = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) else { throw ProviderError.unavailable("Codex CLI is not installed") }
        let p = Process(), stdin = Pipe(), stdout = Pipe()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = ["app-server", "-c", "cli_auth_credentials_store=\"file\""]
        env["CODEX_HOME"] = home.path
        env.removeValue(forKey: "OPENAI_API_KEY")
        p.environment = env; p.standardInput = stdin; p.standardOutput = stdout; p.standardError = FileHandle.nullDevice
        try p.run(); process = p; input = stdin.fileHandleForWriting; output = stdout.fileHandleForReading; buffer = Data()
        do { _ = try request("initialize", params: ["clientInfo": ["name": "meerkat_meter", "version": "1.0"]]); try send(["method": "initialized", "params": [:]]) }
        catch { invalidate(); throw error }
    }
    private func send(_ object: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: object); data.append(10)
        guard let input else { throw ProviderError.unavailable("Codex process stopped") }; try input.write(contentsOf: data)
    }
    private func request(_ method: String, params: [String: Any]) throws -> [String: Any] {
        defer { protectCredentials() }
        do { return try performRequest(method, params: params) }
        catch let error as RPCError { throw error }
        catch { invalidate(); throw error }
    }
    private func performRequest(_ method: String, params: [String: Any]) throws -> [String: Any] {
        nextID += 1; let id = nextID
        try send(["method": method, "id": id, "params": params])
        let deadline = Date().addingTimeInterval(requestTimeout)
        while Date() < deadline {
            if let newline = buffer.firstIndex(of: 10) {
                let line = buffer.prefix(upTo: newline); buffer.removeSubrange(...newline)
                guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any], (obj["id"] as? Int) == id else { continue }
                if let error = obj["error"] as? [String: Any] { throw RPCError(message: error["message"] as? String ?? "Codex request failed") }
                guard let result = obj["result"] as? [String: Any] else { throw ProviderError.invalidResponse }; return result
            }
            guard let output, process?.isRunning == true else { throw ProviderError.unavailable("Codex process stopped") }
            var pollFD = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let remaining = max(1, Int32(deadline.timeIntervalSinceNow * 1000))
            let ready = poll(&pollFD, 1, remaining)
            if ready == 0 { throw ProviderError.timeout }
            if ready < 0 { throw ProviderError.unavailable("Codex read failed") }
            let data = output.availableData
            if data.isEmpty { throw ProviderError.unavailable("Codex process stopped") }; buffer.append(data)
            if buffer.count > 4_000_000 { throw ProviderError.invalidResponse }
        }
        throw ProviderError.timeout
    }
}
