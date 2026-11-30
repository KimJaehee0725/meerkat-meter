import XCTest
@testable import MeerkatCore

final class ClaudeUsageProviderTests: XCTestCase {
    func testSubscriptionQuotaUsesOnlyConfirmedWindows() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-30T00:00:00Z"))
        let snapshot = try ClaudeUsageProvider.parse("""
        You are currently using your subscription to power your Claude Code usage
        Current session: 12% used · resets Nov 30 at 12:20pm (Asia/Seoul)
        Current week (all models): 100% used · resets Dec 1 at 2:30am (Asia/Seoul)
        Current week (Sonnet only): 99% used
        """, now: now)
        XCTAssertEqual(snapshot.source, .claudeCode)
        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [12, 100])
        XCTAssertEqual(snapshot.windows.map(\.durationMinutes), [300, 10_080])
        XCTAssertEqual(snapshot.windows.first?.resetsAt, ISO8601DateFormatter().date(from: "2026-11-30T03:20:00Z"))
        XCTAssertEqual(snapshot.windows.last?.resetsAt, ISO8601DateFormatter().date(from: "2026-11-30T17:30:00Z"))
    }

    func testUsageInsightsAloneDoNotCreateAQuota() {
        XCTAssertThrowsError(try ClaudeUsageProvider.parse("""
        What’s contributing to your limits usage?
        Bash    50%
        """))
    }
}
