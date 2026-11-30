import Foundation

public enum Diagnostics {
    /// Only fixed event codes are accepted. Provider text, account identifiers and payloads never enter the log.
    public enum Event: String { case started, refreshSucceeded, refreshFailed, persistenceFailed, bridgeFailed }
    public static func record(_ event: Event, now: Date = Date()) {
        let fm = FileManager.default
        let dir = SharedStorage.directory.appendingPathComponent("Diagnostics", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for url in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) where url.pathExtension == "log" {
                if let date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, now.timeIntervalSince(date) > 7 * 86400 { try fm.removeItem(at: url) }
            }
            let day = ISO8601DateFormatter().string(from: now).prefix(10)
            let url = dir.appendingPathComponent("\(day).log")
            let line = Data("\(ISO8601DateFormatter().string(from: now)) \(event.rawValue)\n".utf8)
            if fm.fileExists(atPath: url.path) {
                let handle = try FileHandle(forWritingTo: url); defer { try? handle.close() }; try handle.seekToEnd(); try handle.write(contentsOf: line)
            } else { try line.write(to: url); try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        } catch { /* Diagnostics must never prevent monitoring. */ }
    }
}
