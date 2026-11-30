import XCTest
@testable import MeerkatCore

final class MenuBarUsageTests: XCTestCase {
    func testOnlyMostUsedFiveHourWindowAppears() {
        let windows = [
            UsageWindow(id: "weekly", name: "Weekly", usedPercent: 99.8),
            UsageWindow(id: "a.primary", name: "Monthly Plan 5h", usedPercent: 25),
            UsageWindow(id: "b.primary", name: "B 5h", usedPercent: 60, durationMinutes: 300)
        ]
        XCTAssertEqual(MenuBarUsage.presentation(for: profile(windows)), .percentage(40))
        XCTAssertEqual(MenuBarUsage.presentation(for: profile(windows, showRemaining: false)), .percentage(60))
        let legacyModel = UsageWindow(id: "a.primary", name: "Monthly Plan 5h", usedPercent: 100)
        XCTAssertEqual(MenuBarUsage.presentation(for: profile([legacyModel])), .percentage(0))
    }

    func testExhaustedWeeklyOrMonthlySuppressesFiveHours() {
        let fiveHours = UsageWindow(id: "five_hour", name: "5h", usedPercent: 0)
        let weekly = UsageWindow(id: "codex.secondary", name: "Model 7d", usedPercent: 100)
        let monthly = UsageWindow(id: "plan.other", name: "Monthly", usedPercent: 103, durationMinutes: 44_640)
        XCTAssertEqual(MenuBarUsage.presentation(for: profile([weekly, fiveHours])), .exhausted([weekly]))
        XCTAssertEqual(MenuBarUsage.presentation(for: profile([fiveHours, monthly])), .exhausted([monthly]))
        XCTAssertEqual(MenuBarUsage.presentation(for: profile([fiveHours, weekly, monthly])), .exhausted([weekly, monthly]))
    }

    func testLegacySnapshotWithoutDurationStillDecodes() throws {
        let saved = Data(#"{"id":"plan.secondary","name":"Plan 43200 min","usedPercent":100}"#.utf8)
        let legacy = try JSONDecoder().decode(UsageWindow.self, from: saved)
        XCTAssertNil(legacy.durationMinutes)
        XCTAssertEqual(MenuBarUsage.presentation(for: profile([legacy])), .exhausted([legacy]))
    }

    func testSharedPoolFallbackOnlyAppliesToLiteLLM() {
        let pool = UsageWindow(id: "shared_pool", name: "Shared pool", usedPercent: 65)
        let other = UsageWindow(id: "spend", name: "Spend", usedPercent: 100)
        XCTAssertEqual(MenuBarUsage.presentation(for: profile([other, pool])), .mark)
        XCTAssertEqual(MenuBarUsage.presentation(for: profile([other, pool], service: .liteLLM)), .percentage(35))
        let weekly = UsageWindow(id: "shared_pool.7d", name: "7d", usedPercent: 80, durationMinutes: 10_080)
        XCTAssertEqual(MenuBarUsage.presentation(for: profile([pool, weekly], service: .liteLLM)), .percentage(20))
        XCTAssertEqual(MenuBarUsage.presentation(for: profile([other], service: .liteLLM)), .mark)
    }

    func testClaudeGatewaySpendPeriodSurvivesStatusLineBridge() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sample = Data(#"{"session_id":"sample","rate_limits":{"five_hour":{"used_percentage":5},"spend_limit":{"used_percentage":100,"period":"monthly","used_usd":10}}}"#.utf8)
        try ClaudeBridge.persist(sample, directory: directory)
        let windows = try XCTUnwrap(ClaudeBridge.readPending(directory: directory).first?.snapshot.windows)
        let spend = try XCTUnwrap(windows.first { $0.id == "spend_limit" })
        XCTAssertEqual(spend.durationMinutes, 43_200)
        XCTAssertEqual(MenuBarUsage.presentation(for: profile(windows, service: .claude)), .exhausted([spend]))
    }

    private func profile(_ windows: [UsageWindow], service: Service = .codex, showRemaining: Bool = true) -> Profile {
        var profile = Profile(name: service.title, service: service)
        profile.showRemaining = showRemaining
        profile.snapshot = UsageSnapshot(windows: windows, source: service == .liteLLM ? .liteLLM : .codex)
        return profile
    }
}
