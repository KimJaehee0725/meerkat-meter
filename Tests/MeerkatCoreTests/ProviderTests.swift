import XCTest
import Darwin
@testable import MeerkatCore
final class ProviderTests: XCTestCase {
    func testCodexProcessRequestsAndIsolatedHome() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("mock")
        let body = """
        #!/bin/sh
        case ":$PATH:" in *:/opt/homebrew/bin:*) ;; *) exit 42 ;; esac
        IFS= read -r line
        printf '%s\n' '{"id":1,"result":{}}'
        IFS= read -r line
        IFS= read -r line
        printf '%s\n' '{"id":2,"result":{"authUrl":"https://example.com/login"}}'
        IFS= read -r line
        printf '%s\n' '{"id":3,"error":{"code":-32600,"message":"Sign-in pending"}}'
        IFS= read -r line
        printf '%s\n' '{"id":4,"result":{"rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":300}}}}'
        IFS= read -r line
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let id = UUID()
        let provider = CodexProvider(profileID: id, executableURL: script, storageDirectory: dir, requestTimeout: 5)
        let login = try await provider.login()
        XCTAssertEqual(login?.host, "example.com")
        do {
            _ = try await provider.fetch()
            XCTFail("Expected an error while sign-in is pending")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Sign-in pending")
        }
        let snapshot = try await provider.fetch()
        XCTAssertEqual(snapshot.windows.first?.usedPercent, 25)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Codex/\(id.uuidString)").path))
        await provider.stop()
    }
    func testCodexTimeoutTerminatesProcess() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("mock")
        try "#!/bin/sh\nIFS= read -r line\nexec /bin/sleep 30\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let provider = CodexProvider(profileID: UUID(), executableURL: script, storageDirectory: dir, requestTimeout: 0.2)
        do { _ = try await provider.fetch(); XCTFail("Expected timeout") } catch ProviderError.timeout { } catch { XCTFail("Unexpected error: \(error)") }
        await provider.stop()
    }
    func testStopWaitsForUncooperativeChildExit() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("mock")
        let body = """
        #!/bin/sh
        trap '' TERM
        printf '%s' "$$" > "$CODEX_HOME/pid"
        IFS= read -r line
        printf '%s\n' '{"id":1,"result":{}}'
        IFS= read -r line
        IFS= read -r line
        printf '%s\n' '{"id":2,"result":{"authUrl":"https://example.com/login"}}'
        exec /bin/sleep 30
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let id = UUID()
        let provider = CodexProvider(profileID: id, executableURL: script, storageDirectory: dir, requestTimeout: 5)
        _ = try await provider.login()
        let pidFile = dir.appendingPathComponent("Codex/\(id.uuidString)/pid")
        let pid = pid_t(try String(contentsOf: pidFile, encoding: .utf8))!
        await provider.stop()
        XCTAssertEqual(Darwin.kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
    }
    func testCodexMultipleBuckets() throws {
        let json = #"{"rateLimits":{"primary":{"usedPercent":10}},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":23,"windowDurationMins":300,"resetsAt":1700000000},"secondary":{"usedPercent":75,"windowDurationMins":10080}},"other":{"primary":{"usedPercent":42,"windowDurationMins":60}}}}"#
        let snapshot = try CodexResponseParser.parse(Data(json.utf8))
        XCTAssertEqual(snapshot.windows.count, 3)
        XCTAssertEqual(snapshot.windows[0].resetsAt, Date(timeIntervalSince1970: 1700000000))
        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [23, 75, 42])
    }
    func testRepeatedClaudeObservationKeepsTimestampAfterInboxConsumed() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = Data(#"{"session_id":"s","rate_limits":{"five_hour":{"used_percentage":20}}}"#.utf8)
        let changed = Data(#"{"session_id":"s","rate_limits":{"five_hour":{"used_percentage":21}}}"#.utf8)
        try ClaudeBridge.persist(first, directory: dir, observedAt: Date(timeIntervalSince1970: 100))
        try FileManager.default.removeItem(at: dir.appendingPathComponent("s.json"))
        try ClaudeBridge.persist(first, directory: dir, observedAt: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(try ClaudeBridge.readPending(directory: dir).first?.receivedAt, Date(timeIntervalSince1970: 100))
        try ClaudeBridge.persist(changed, directory: dir, observedAt: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(try ClaudeBridge.readPending(directory: dir).first?.receivedAt, Date(timeIntervalSince1970: 300))
    }
    func testBridgeRelocationPreservesOriginalAndRemovesSession() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = dir.appendingPathComponent("settings.json")
        let first = dir.appendingPathComponent("first/MeerkatBridge")
        let second = dir.appendingPathComponent("second/MeerkatBridge")
        for executable in [first, second] {
            try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh".utf8).write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        }
        try Data(#"{"statusLine":{"type":"command","command":"echo old","padding":3},"other":true}"#.utf8).write(to: settings)
        try ClaudeBridge.install(settingsURL: settings, bridgeURL: first, storageDirectory: dir)
        try ClaudeBridge.install(settingsURL: settings, bridgeURL: second, storageDirectory: dir)
        let installed = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as! [String: Any]
        XCTAssertEqual((installed["statusLine"] as? [String: Any])?["padding"] as? Int, 3)
        let backup = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("claude-statusline-backup.json"))) as! [String: Any]
        let original = backup["statusLine"] as! [String: Any]
        XCTAssertEqual(original["command"] as? String, "echo old")
        XCTAssertEqual(original["padding"] as? Int, 3)
        let inbox = dir.appendingPathComponent("ClaudeInbox")
        try ClaudeBridge.persist(Data(#"{"session_id":"s","rate_limits":{"five_hour":{"used_percentage":20}}}"#.utf8), directory: inbox)
        try ClaudeBridge.removeSession(id: "s", directory: inbox)
        XCTAssertFalse(FileManager.default.fileExists(atPath: inbox.appendingPathComponent("s.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: inbox.appendingPathComponent(".observations/s.json").path))
    }
    func testClaudeLaunchersUseDistinctConfigAndBridgePaths() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Meerkat's \(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bridge = root.appendingPathComponent("MeerkatBridge")
        try "#!/bin/sh\n".write(to: bridge, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bridge.path)
        let fakeHome = root.appendingPathComponent("Home")
        let fakeBin = fakeHome.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: fakeBin, withIntermediateDirectories: true)
        let claude = fakeBin.appendingPathComponent("claude")
        let stub = """
        #!/bin/sh
        test -z "${ANTHROPIC_API_KEY-}" || exit 1
        printf '%s\\n' "$CLAUDE_CONFIG_DIR" "$*"
        """
        try stub.write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: claude.path)

        let first = UUID()
        let second = UUID()
        for (profile, login) in [(first, true), (second, false)] {
            let launcher = try ClaudeBridge.prepareLauncher(profileID: profile, login: login, storageDirectory: root, bridgeURL: bridge)
            let profileDirectory = ClaudeBridge.profileDirectory(profile, storageDirectory: root)
            let settings = profileDirectory.appendingPathComponent("Config/settings.json")
            let config = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any]
            let statusLine = config?["statusLine"] as? [String: String]
            XCTAssertTrue(statusLine?["command"]?.hasSuffix(" " + profile.uuidString) == true)
            let process = Process()
            let output = Pipe()
            process.executableURL = launcher
            process.environment = ["HOME": fakeHome.path, "PATH": "/usr/bin:/bin", "ANTHROPIC_API_KEY": "test-only"]
            process.standardOutput = output
            try process.run()
            let result = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            XCTAssertEqual(result, profileDirectory.appendingPathComponent("Config").path + "\n" + (login ? "auth login --claudeai" : "") + "\n")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("claude-statusline-backup.json").path))
    }
    func testInvalidUsageIsRejected() throws {
        XCTAssertThrowsError(try CodexResponseParser.parse(Data(#"{"rateLimits":{"primary":{"usedPercent":101}}}"#.utf8)))
        XCTAssertThrowsError(try ClaudeBridge.parse(Data(#"{"session_id":"s","rate_limits":{"five_hour":{"used_percentage":-1}}}"#.utf8)))
    }
    func testClaudeWhitelistedAndMissingFields() throws {
        let json = #"{"session_id":"abc-1","transcript_path":"secret","observed_at":1700000000,"rate_limits":{"seven_day":{"used_percentage":22.5},"five_hour":{"used_percentage":5,"resets_at":1700001000}}}"#
        let event = try ClaudeBridge.parse(Data(json.utf8))
        XCTAssertEqual(event.id, "abc-1")
        XCTAssertEqual(event.snapshot.windows.map(\.usedPercent), [5, 22.5])
        XCTAssertEqual(event.receivedAt, Date(timeIntervalSince1970: 1700000000))
        XCTAssertThrowsError(try ClaudeBridge.parse(Data(#"{"session_id":"../bad","rate_limits":{}}"#.utf8)))
    }
}
