import XCTest
@testable import MeerkatCore

final class OpenRouterProviderTests: XCTestCase {
    func testRegularKeyUsesItsBudgetAndUTCBillingPeriod() async throws {
        let session = fixtureSession { request in
            XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/key")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-or-fixture")
            return (200, #"{"data":{"limit":100,"limit_remaining":74.5,"limit_reset":"monthly","usage":850,"is_management_key":false}}"#)
        }
        defer { session.invalidateAndCancel() }
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-30T09:00:00Z"))
        let snapshot = try await OpenRouterProvider.fetch(apiKey: "sk-or-fixture", session: session, now: now)
        XCTAssertEqual(snapshot.creditUsage, .init(scope: .key, used: 25.5, remaining: 74.5, total: 100))
        XCTAssertEqual(snapshot.windows.first?.usedPercent, 25.5)
        XCTAssertEqual(snapshot.windows.first?.resetsAt, ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z"))
        var profile = Profile(name: "OpenRouter", service: .openRouter)
        profile.snapshot = snapshot
        XCTAssertEqual(MenuBarUsage.presentation(for: profile), .credits(74.5))
    }

    func testUncappedKeyShowsSpendWithoutInventingAnAccountBalance() async throws {
        let session = fixtureSession { request in
            XCTAssertEqual(request.url?.path, "/api/v1/key")
            return (200, #"{"data":{"limit":null,"limit_remaining":null,"usage":2.5}}"#)
        }
        defer { session.invalidateAndCancel() }
        let snapshot = try await OpenRouterProvider.fetch(apiKey: "sk-or-fixture", session: session)
        let spend = try XCTUnwrap(snapshot.creditUsage)
        XCTAssertNil(spend.remaining)
        XCTAssertEqual(spend.displayAmount(showRemaining: true), 2.5)
        XCTAssertTrue(snapshot.windows.isEmpty)
    }

    func testManagementKeyCanUseCreditsWhenKeyEndpointIsForbidden() async throws {
        let session = fixtureSession { request in
            XCTAssertEqual(request.url?.host, "openrouter.ai")
            if request.url?.path == "/api/v1/key" { return (403, "{}") }
            XCTAssertEqual(request.url?.path, "/api/v1/credits")
            XCTAssertEqual(request.httpMethod, "GET")
            return (200, #"{"data":{"total_credits":100.5,"total_usage":25.75}}"#)
        }
        defer { session.invalidateAndCancel() }
        let snapshot = try await OpenRouterProvider.fetch(apiKey: "sk-or-fixture", session: session)
        XCTAssertEqual(snapshot.creditUsage, .init(scope: .account, used: 25.75, remaining: 74.75, total: 100.5))
        XCTAssertTrue(snapshot.windows.isEmpty)
    }
}
