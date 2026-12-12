import XCTest
import AppKit
@testable import QuotaPet
import QuotaPetCore

private actor PendingResets {
    private var waiters: [CheckedContinuation<CodexResetResult, Never>] = []
    private(set) var count = 0
    func read() async -> CodexResetResult {
        count += 1
        return await withCheckedContinuation { waiters.append($0) }
    }
    func finish(_ value: CodexResetResult) {
        if !waiters.isEmpty { waiters.removeFirst().resume(returning: value) }
    }
    func finishAll() {
        let pending = waiters; waiters = []
        for waiter in pending { waiter.resume(returning: .failed) }
    }
}

@MainActor
final class CodexResetMonitorTests: XCTestCase {
    private let probe = PendingResets()
    private let defaults = TransientDefaults()
    private var monitor: CodexResetMonitor!

    override func setUp() async throws {
        let probe = self.probe
        monitor = CodexResetMonitor(defaults: defaults, watchesNetwork: false, probe: { await probe.read() })
    }

    override func tearDown() async throws {
        monitor.stop()
        await probe.finishAll()
    }

    private func waitFor(_ predicate: @escaping () async -> Bool, seconds: Double = 2) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            if await predicate() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return await predicate()
    }

    private func assertQueries(_ expected: Int, line: UInt = #line) async {
        let reached = await waitFor { await self.probe.count >= expected }
        XCTAssertTrue(reached, "应该查到第 \(expected) 次", line: line)
        try? await Task.sleep(nanoseconds: 60_000_000)
        let count = await probe.count
        XCTAssertEqual(count, expected, line: line)
    }

    private func finish(_ result: CodexResetResult) async {
        await probe.finish(result)
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    private func cards(_ count: Int, checkedAt: Date = Date()) -> CodexResetCredits {
        CodexResetCredits(availableCount: count, expirations: [Date().addingTimeInterval(5 * 86400)], checkedAt: checkedAt)
    }

    private var display: CodexResetState.Display { monitor.state.display(now: Date()) }
    private var cache: Data? { defaults.data(forKey: CodexResetMonitor.cacheKey) }

    func testEnableShowsCacheAndQueriesOnce() async throws {
        defaults.set(try JSONEncoder().encode(cards(3, checkedAt: Date().addingTimeInterval(-600))), forKey: CodexResetMonitor.cacheKey)
        monitor.setEnabled(true)
        guard case .cards(let shown) = display else { return XCTFail("有效缓存应该马上显示") }
        XCTAssertEqual(shown.availableCount, 3)
        await assertQueries(1)
        monitor.setEnabled(true)
        await assertQueries(1)
    }

    func testOnlyCreditsAreCached() async throws {
        monitor.setEnabled(true)
        await assertQueries(1)
        await finish(.credits(cards(2)))
        let saved = try XCTUnwrap(cache)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["availableCount", "expirations", "checkedAt"])

        // 没读到不动缓存，不适用就删掉。关开关会清缓存，所以这里用新的监视器接着同一份设置
        for (result, kept) in [(CodexResetResult.failed, true), (.notApplicable, false)] {
            monitor.stop()
            let probe = self.probe
            monitor = CodexResetMonitor(defaults: defaults, watchesNetwork: false, probe: { await probe.read() })
            let before = await probe.count
            monitor.setEnabled(true)
            await assertQueries(before + 1)
            await finish(result)
            XCTAssertEqual(cache != nil, kept, "\(result)")
        }
    }

    func testTurningOffMidQueryDiscardsLateResult() async throws {
        monitor.setEnabled(true)
        await assertQueries(1)
        monitor.setEnabled(false)
        XCTAssertFalse(monitor.querying)
        await finish(.credits(cards(2)))
        XCTAssertEqual(display, .hidden)
        XCTAssertNil(cache)
        await assertQueries(1)
    }

    func testTurningOffClearsCacheAndRow() async {
        monitor.setEnabled(true)
        await assertQueries(1)
        await finish(.credits(cards(2)))
        XCTAssertNotNil(cache)
        monitor.setEnabled(false)
        XCTAssertNil(cache)
        XCTAssertEqual(display, .hidden)
    }

    func testTurningBackOnWaitsForCancelledQuery() async {
        monitor.setEnabled(true)
        await assertQueries(1)
        monitor.setEnabled(false)
        monitor.setEnabled(true)
        await assertQueries(1)
        await finish(.credits(cards(9)))
        XCTAssertEqual(display, .hidden, "旧查询的结果不采用")
        await assertQueries(2)
    }

    func testSleepCancelsAndWakeRetries() async {
        monitor.setEnabled(true)
        await assertQueries(1)
        let center = NSWorkspace.shared.notificationCenter
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        let stopped = await waitFor { !self.monitor.querying }
        XCTAssertTrue(stopped)
        await finish(.credits(cards(9)))
        XCTAssertEqual(display, .hidden)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        try? await Task.sleep(nanoseconds: 4_500_000_000)
        let early = await probe.count
        XCTAssertEqual(early, 1, "唤醒后先等网络恢复")
        let retried = await waitFor({ await self.probe.count == 2 }, seconds: 4)
        XCTAssertTrue(retried)
    }

    func testOfflineDoesNotQueryAndReconnectDoes() async {
        monitor.networkChanged(false)
        monitor.setEnabled(true)
        await assertQueries(0)
        XCTAssertFalse(monitor.refreshNow())
        monitor.networkChanged(true)
        await assertQueries(1)
    }

    /// 开机自启时 Wi-Fi 常常还没连上：知道有没有网之前不启动 CLI
    func testWaitsForFirstNetworkStatus() async {
        let probe = self.probe
        let waiting = CodexResetMonitor(defaults: TransientDefaults(), watchesNetwork: true, probe: { await probe.read() })
        waiting.setEnabled(true)
        XCTAssertFalse(waiting.querying)
        waiting.networkChanged(true)
        XCTAssertTrue(waiting.querying)
        waiting.stop()
    }

    func testReconnectDuringQueryRetriesSoon() async throws {
        monitor.setEnabled(true)
        await assertQueries(1)
        monitor.networkChanged(false)
        monitor.networkChanged(true)
        await finish(.failed)
        let due = try XCTUnwrap(monitor.nextQueryAt)
        XCTAssertLessThanOrEqual(due.timeIntervalSinceNow, 30)
    }

    func testManualRefreshRespectsGapAndInFlight() async {
        monitor.setEnabled(true)
        await assertQueries(1)
        XCTAssertFalse(monitor.refreshNow(), "正在查")
        await finish(.credits(cards(2)))
        XCTAssertFalse(monitor.refreshNow(), "30 秒内刚查过")
        await assertQueries(1)
    }

    func testStopKeepsCache() async {
        monitor.setEnabled(true)
        await assertQueries(1)
        await finish(.credits(cards(2)))
        monitor.stop()
        XCTAssertNotNil(cache)
        XCTAssertFalse(monitor.refreshNow())
        monitor.networkChanged(false)
        monitor.networkChanged(true)
        await assertQueries(1)
    }

    func testSettingDefaultsOn() {
        let defaults = TransientDefaults()
        let settings = AppSettings(defaults: defaults, allowsSystemActions: false)
        XCTAssertTrue(settings.showCodexResets)
        settings.showCodexResets = false
        XCTAssertFalse(AppSettings(defaults: defaults, allowsSystemActions: false).showCodexResets)
    }
}
