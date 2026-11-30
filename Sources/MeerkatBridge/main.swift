import Foundation
import MeerkatCore

// Bound input before parsing or passing it to the original status line.
let input = FileHandle.standardInput.readData(ofLength: 1_048_577)
let arguments = CommandLine.arguments.dropFirst()
let base: URL
switch arguments.count {
case 0:
    base = SharedStorage.directory
case 1:
    guard let profileID = arguments.first.flatMap(UUID.init(uuidString:)) else { exit(2) }
    base = ClaudeBridge.profileBridgeDirectory(profileID)
    guard FileManager.default.fileExists(atPath: base.appendingPathComponent("claude-statusline-install.json").path) else { exit(0) }
default:
    exit(2)
}
if input.count <= 1_048_576 {
    try? ClaudeBridge.persist(input, directory: base.appendingPathComponent("ClaudeInbox", isDirectory: true), retainLatest: !arguments.isEmpty)
}

let backup = base.appendingPathComponent("claude-statusline-backup.json")
if input.count <= 1_048_576, let data = try? Data(contentsOf: backup), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let old = object["statusLine"] as? [String: Any], old["type"] as? String == "command", let command = old["command"] as? String {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", command]
    process.standardInput = pipe
    process.standardOutput = FileHandle.standardOutput
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
        try? pipe.fileHandleForWriting.write(contentsOf: input)
        try? pipe.fileHandleForWriting.close()
        process.waitUntilExit()
    } catch { }
}
