import XCTest
import AppKit
@testable import QuotaPet
import QuotaPetCore

private actor PendingProbe {
    private var waiters: [CheckedContinuation<AgyQuotaReading, Never>] = []
    private(set) var count = 0
    func read() async -> AgyQuotaReading {
        count += 1
        return await withCheckedContinuation { waiters.append($0) }
    }
    func finish(_ value: AgyQuotaReading) {
        if !waiters.isEmpty { waiters.removeFirst().resume(returning: value) }
    }
    func finishAll() {
        let pending = waiters; waiters = []
        for waiter in pending { waiter.resume(returning: .init(status: .unknown)) }
    }
}

@MainActor
final class QuotaMonitorTests: XCTestCase {
    private func waitFor(_ predicate: @escaping () async -> Bool, seconds: Double = 2) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            if await predicate() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return await predicate()
    }

    func testSleepCancelledReadRetriesAfterWakeInsteadOfWaitingTwelveMinutes() async {
        let probe = PendingProbe()
        let monitor = CLIQuotaMonitor<AgyQuotaReading>(enabled: true, defaults: TransientDefaults(),
            probe: { await probe.read() }, nextChange: { _, _ in nil })
        monitor.select(true)
        let began = await waitFor { await probe.count == 1 }
        XCTAssertTrue(began)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        let slept = await waitFor { monitor.isSleeping }
        XCTAssertTrue(slept)
        XCTAssertFalse(monitor.querying)
        await probe.finish(.init(status: .available, remainingPercent: 1, groupName: "Gemini"))
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(monitor.reading, "A result from the cancelled generation must not become current")
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        let retried = await waitFor({ await probe.count == 2 }, seconds: 7)
        XCTAssertTrue(retried, "A cancelled attempt is not a successful refresh: retry after wake, not twelve minutes later")
        if retried {
            await probe.finish(.init(status: .available, remainingPercent: 82, groupName: "Gemini"))
            let ended = await waitFor { !monitor.querying }
            XCTAssertTrue(ended)
            XCTAssertEqual(monitor.reading?.remainingPercent, 82)
        }
        monitor.stop()
        await probe.finishAll()
    }

    func testManualRefreshJoinsInFlightQueryAndFreshResultIsPublishedOnce() async {
        let probe = PendingProbe()
        let monitor = CLIQuotaMonitor<AgyQuotaReading>(enabled: true, defaults: TransientDefaults(),
            probe: { await probe.read() }, nextChange: { _, _ in nil })
        monitor.select(true)
        let began = await waitFor { await probe.count == 1 }
        XCTAssertTrue(began)
        XCTAssertFalse(monitor.refreshNow(), "A manual click must not start a second CLI")
        XCTAssertTrue(monitor.querying)
        await probe.finish(.init(status: .available, remainingPercent: 73, groupName: "Gemini"))
        let ended = await waitFor { !monitor.querying }
        XCTAssertTrue(ended)
        XCTAssertEqual(monitor.reading?.remainingPercent, 73)
        XCTAssertEqual(monitor.lastResult?.remainingPercent, 73)
        XCTAssertEqual(monitor.history.count, 1)
        monitor.stop()
        await probe.finishAll()
    }
    func testCancelledResultArrivingAfterWakeCannotSkipNetworkRecoveryDelay() async {
        let probe = PendingProbe()
        let monitor = CLIQuotaMonitor<AgyQuotaReading>(enabled: true, defaults: TransientDefaults(),
            probe: { await probe.read() }, nextChange: { _, _ in nil })
        monitor.select(true)
        _ = await waitFor { await probe.count == 1 }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        _ = await waitFor { monitor.isSleeping }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        _ = await waitFor { !monitor.isSleeping }
        await probe.finish(.init(status: .available, remainingPercent: 1, groupName: "Gemini"))
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(monitor.reading)
        XCTAssertFalse(monitor.refreshForSetup(), "Setup retries must also wait for wake recovery")
        let earlyCount = await probe.count
        XCTAssertEqual(earlyCount, 1, "Discarding an old result must still respect Wi-Fi recovery delay")
        let retried = await waitFor({ await probe.count == 2 }, seconds: 7)
        XCTAssertTrue(retried)
        monitor.stop()
        await probe.finishAll()
    }

    func testFailedRefreshRetainsOnlyUnexpiredCacheAndReportsFailureSeparately() async throws {
        let defaults = TransientDefaults()
        let cached = AgyQuotaReading(status: .available, remainingPercent: 64, groupName: "Gemini",
                                     checkedAt: Date().addingTimeInterval(-300))
        defaults.set(try JSONEncoder().encode(cached), forKey: "fixtureReading")
        let probe = PendingProbe()
        let monitor = CLIQuotaMonitor<AgyQuotaReading>(enabled: true, cacheKey: "fixtureReading", defaults: defaults,
            probe: { await probe.read() }, nextChange: { _, _ in nil })
        monitor.select(true)
        _ = await waitFor { await probe.count == 1 }
        await probe.finish(.init(status: .unknown, message: "fixture timeout"))
        let ended = await waitFor { !monitor.querying }
        XCTAssertTrue(ended)
        XCTAssertEqual(monitor.reading?.remainingPercent, 64)
        XCTAssertEqual(monitor.reading?.checkedAt, cached.checkedAt, "Failure cannot renew old quota")
        XCTAssertEqual(monitor.lastResult?.status, .unknown)
        monitor.stop()
    }

}
