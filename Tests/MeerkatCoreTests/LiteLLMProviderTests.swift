import Foundation
import XCTest
@testable import MeerkatCore

final class LiteLLMProviderTests: XCTestCase {
    private let gateway = URL(string: "https://gateway.example:8022/llm/v1")!

    func testEndpointRejectsCredentialsAndNonHTTPS() {
        XCTAssertNil(LiteLLMProvider.endpoint("https://token@gateway.example/v1"))
        XCTAssertNil(LiteLLMProvider.endpoint("http://gateway.example/v1"))
        XCTAssertEqual(LiteLLMProvider.endpoint("https://gateway.example:8022/llm/v1/"), gateway)
    }
    func testRoutesVirtualKeyToFixedGatewayAndReadsSharedPool() async throws {
        let session = fixtureSession { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual(url.host, "gateway.example")
            XCTAssertEqual(url.port, 8022)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-fixture_key")
            switch url.path {
            case "/llm/key/info":
                XCTAssertNil(url.query)
                return (200, #"{"info":{"user_id":"user+tag@example.net","spend":99,"max_budget":100}}"#)
            case "/llm/user/info":
                let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
                XCTAssertEqual(components.queryItems, [.init(name: "user_id", value: "user+tag@example.net")])
                XCTAssertTrue(components.percentEncodedQuery?.contains("%2B") == true)
                return (200, #"{"user_id":"user+tag@example.net","user_info":{"spend":32,"max_budget":200,"budget_reset_at":"2026-12-01T08:30:00.123Z"},"teams":[{"team_id":"other","spend":100,"max_budget":100}]}"#)
            default: throw URLError(.badURL)
            }
        }
        defer { session.invalidateAndCancel() }
        let now = Date(timeIntervalSince1970: 500)
        let snapshot = try await LiteLLMProvider.fetch(apiKey: " sk-fixture_key ", baseURL: gateway, session: session, now: now)
        XCTAssertEqual(snapshot.source, .liteLLM)
        XCTAssertEqual(snapshot.fetchedAt, now)
        XCTAssertEqual(snapshot.windows.map(\.id), ["shared_pool"])
        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [16])
        XCTAssertNil(snapshot.windows.first?.durationMinutes)
        XCTAssertNotNil(snapshot.windows.first?.resetsAt)
    }

    func testReturnsOnlyBoundTeamWindowsWithRealDurationsAndOverage() async throws {
        let session = fixtureSession { request in
            if request.url?.path == "/llm/key/info" {
                return (200, #"{"info":{"user_id":"user","team_id":"shared"}}"#)
            }
            XCTAssertEqual(request.url?.path, "/llm/user/info")
            return (200, """
            {"user_info":{"user_id":"user","spend":1,"max_budget":1},
            "teams":[{"team_id":"different","spend":1,"max_budget":1},
            {"team_id":"shared","spend":5,"max_budget":100,"budget_duration":"5h"},
            {"team_id":"shared","spend":125,"max_budget":100,"budget_duration":"7d"},
            {"team_id":"shared","spend":36,"max_budget":100,"budget_duration":"30d"}]}
            """)
        }
        defer { session.invalidateAndCancel() }
        let snapshot = try await LiteLLMProvider.fetch(apiKey: "sk-fixture_key", baseURL: gateway, session: session)
        XCTAssertEqual(snapshot.windows.map(\.id), ["shared_pool.5h", "shared_pool.7d", "shared_pool.monthly"])
        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [5, 125, 36])
        XCTAssertEqual(snapshot.windows.compactMap(\.durationMinutes), [300, 10080, 43200])
    }

    func testUsesTeamInfoForTeamOnlyIdentityAndRejectsMismatch() async throws {
        let session = fixtureSession { request in
            if request.url?.path == "/llm/key/info" { return (200, #"{"info":{"team_id":"shared"}}"#) }
            XCTAssertEqual(request.url?.path, "/llm/team/info")
            XCTAssertEqual(request.url?.query, "team_id=shared")
            return (200, #"{"team_id":"different","team_info":{"team_id":"shared","spend":0,"max_budget":100}}"#)
        }
        defer { session.invalidateAndCancel() }
        do {
            _ = try await LiteLLMProvider.fetch(apiKey: "sk-fixture_key", baseURL: gateway, session: session)
            XCTFail("Expected the provider to reject contradictory team identities")
        } catch {
            XCTAssertEqual(error as? APIProviderError, .invalidResponse)
        }
    }

    func testMissingQuotaIsUnavailableAndDoesNotInferZero() async throws {
        let session = fixtureSession { request in
            if request.url?.path == "/llm/key/info" { return (200, #"{"info":{"user_id":"user"}}"#) }
            return (200, #"{"user_info":{"user_id":"user","max_budget":100}}"#)
        }
        defer { session.invalidateAndCancel() }
        do {
            _ = try await LiteLLMProvider.fetch(apiKey: "sk-fixture_key", baseURL: gateway, session: session)
            XCTFail("Expected an unavailable quota")
        } catch {
            XCTAssertEqual(error as? APIProviderError, .quotaUnavailable)
        }
    }

    func testRejectsMalformedKeyAndDoesNotForwardServerErrors() async throws {
        let session = fixtureSession { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-fixture_key")
            return (401, #"{"error":{"message":"fixture response with secret body"}}"#)
        }
        defer { session.invalidateAndCancel() }
        for (key, expected) in [("sk-fixture_key\n", APIProviderError.invalidKey), ("sk-fixture_key", .unauthorized)] {
            do {
                _ = try await LiteLLMProvider.fetch(apiKey: key, baseURL: gateway, session: session)
                XCTFail("Expected credential error")
            } catch {
                XCTAssertEqual(error as? APIProviderError, expected)
                XCTAssertFalse(error.localizedDescription.contains("secret body"))
            }
        }
    }

}
