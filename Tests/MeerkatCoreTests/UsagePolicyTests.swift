import XCTest
@testable import MeerkatCore

final class UsagePolicyTests: XCTestCase {
    func testPercentPreservesSmallNonzeroAndClamps() {
        XCTAssertEqual(UsageFormatting.percent(0), "0%")
        XCTAssertEqual(UsageFormatting.percent(0.01), "<1%")
        XCTAssertEqual(UsageFormatting.percent(0.5), "1%")
        XCTAssertEqual(UsageFormatting.percent(100), "100%")
        XCTAssertEqual(UsageFormatting.percent(-1), "0%")
        XCTAssertEqual(UsageFormatting.percent(101), "100%")
    }

    func testStalenessAtThresholdForShortAndLongIntervals() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var settings = AppSettings()
        let fresh = UsageSnapshot(windows: [], fetchedAt: now.addingTimeInterval(-7199), source: .manual)
        let old = UsageSnapshot(windows: [], fetchedAt: now.addingTimeInterval(-7200), source: .manual)
        XCTAssertFalse(UsageFormatting.isStale(fresh, settings: settings, now: now))
        XCTAssertTrue(UsageFormatting.isStale(old, settings: settings, now: now))
        settings.refreshMinutes = 180
        XCTAssertEqual(settings.staleInterval, 21600)
        XCTAssertFalse(UsageFormatting.isStale(old, settings: settings, now: now))
        let boundary = UsageSnapshot(windows: [], fetchedAt: now.addingTimeInterval(-21600), source: .manual)
        XCTAssertTrue(UsageFormatting.isStale(boundary, settings: settings, now: now))
    }

    func testLowestRemainingUsesMostConsumedWindow() {
        let snapshot = UsageSnapshot(windows: [
            UsageWindow(id: "a", name: "5h", usedPercent: 30),
            UsageWindow(id: "b", name: "Weekly", usedPercent: 92)
        ], source: .manual)
        XCTAssertEqual(UsageFormatting.lowestRemaining(snapshot), 8)
        XCTAssertNil(UsageFormatting.lowestRemaining(UsageSnapshot(windows: [], source: .manual)))
    }

    func testCorruptStoredStateIsRejected() {
        let decoder = JSONDecoder()
        XCTAssertThrowsError(try decoder.decode(StoredState.self, from: Data("{not json".utf8)))
        XCTAssertThrowsError(try decoder.decode(StoredState.self, from: Data("{\"profiles\":\"invalid\"}".utf8)))
    }
}
