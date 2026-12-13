import XCTest
@testable import QuotaPet
import QuotaPetCore

private actor PendingUpdateFetch {
    private var waiters: [CheckedContinuation<AppUpdate.Outcome, Never>] = []
    private(set) var calls = 0
    private(set) var cancelledCalls = 0

    func fetch(_ current: String, _ now: Date) async -> AppUpdate.Outcome {
        calls += 1
        return await withTaskCancellationHandler {
            await withCheckedContinuation { waiters.append($0) }
        } onCancel: {
            Task { await self.markCancelled() }
        }
    }

    private func markCancelled() {
        cancelledCalls += 1
        if !waiters.isEmpty { waiters.removeFirst().resume(returning: .failed) }
    }

    func finish(_ outcome: AppUpdate.Outcome) {
        if !waiters.isEmpty { waiters.removeFirst().resume(returning: outcome) }
    }

    func finishAll() {
        let pending = waiters; waiters = []
        for waiter in pending { waiter.resume(returning: .failed) }
    }
}

private actor CallCounter {
    private(set) var count = 0
    func increment() { count += 1 }
}

@MainActor
final class AppUpdaterTests: XCTestCase {
    private func waitFor(_ predicate: @escaping () async -> Bool, seconds: Double = 2) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            if await predicate() { return true }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        return await predicate()
    }

    func testTwoStageFetchSkipsAPIWhenRedirectShowsUpToDate() async {
        let apiCalls = CallCounter()
        let outcome = await AppUpdater.fetchLatest(
            current: "0.4.12",
            now: Date(timeIntervalSince1970: 1_800_000_000),
            probeRedirect: { _, _ in (302, "https://github.com/\(AppUpdate.repository)/releases/tag/v0.4.12") },
            fetchAPI: { _, _ in
                await apiCalls.increment()
                return (200, [:], Data())
            }
        )
        XCTAssertEqual(outcome, .checked(.upToDate))
        let count = await apiCalls.count
        XCTAssertEqual(count, 0, "最新版本未变时不应消耗 api.github.com 匿名额度")
    }

    func testTwoStageFetchReturnsAutoDownloadOfferWhenRedirectAndAPIBothSucceed() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let repo = AppUpdate.repository
        let digest = String(repeating: "cd", count: 32)
        let json: [String: Any] = [
            "tag_name": "v0.4.13",
            "html_url": "https://github.com/\(repo)/releases/tag/v0.4.13",
            "draft": false,
            "prerelease": false,
            "assets": [[
                "name": "QuotaPet-0.4.13.zip",
                "size": 2048,
                "digest": "sha256:" + digest,
                "browser_download_url": "https://github.com/\(repo)/releases/download/v0.4.13/QuotaPet-0.4.13.zip",
            ]],
        ]
        let body = try! JSONSerialization.data(withJSONObject: json)
        let outcome = await AppUpdater.fetchLatest(
            current: "0.4.12",
            now: now,
            probeRedirect: { _, _ in (302, "https://github.com/\(repo)/releases/tag/v0.4.13") },
            fetchAPI: { _, _ in (200, [:], body) }
        )
        let expected = UpdateOffer(
            version: "0.4.13",
            pageURL: URL(string: "https://github.com/\(repo)/releases/tag/v0.4.13")!,
            download: .init(url: URL(string: "https://github.com/\(repo)/releases/download/v0.4.13/QuotaPet-0.4.13.zip")!,
                            sha256: digest, size: 2048)
        )
        XCTAssertEqual(outcome, .checked(.available(expected)))
    }

    func testTwoStageFetchTrustsAPIUpToDateOverRedirectWhenPrerelease() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let repo = AppUpdate.repository
        let json: [String: Any] = [
            "tag_name": "v0.4.13",
            "html_url": "https://github.com/\(repo)/releases/tag/v0.4.13",
            "draft": false,
            "prerelease": true,
            "assets": [],
        ]
        let body = try! JSONSerialization.data(withJSONObject: json)
        let outcome = await AppUpdater.fetchLatest(
            current: "0.4.12",
            now: now,
            probeRedirect: { _, _ in (302, "https://github.com/\(repo)/releases/tag/v0.4.13") },
            fetchAPI: { _, _ in (200, [:], body) }
        )
        XCTAssertEqual(outcome, .checked(.upToDate))
    }

    func testTwoStageFetchDegradesToManualDownloadWhenAPIRateLimited() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let outcome = await AppUpdater.fetchLatest(
            current: "0.4.12",
            now: now,
            probeRedirect: { _, _ in (302, "https://github.com/\(AppUpdate.repository)/releases/tag/v0.4.13") },
            fetchAPI: { _, _ in
                (403, ["x-ratelimit-remaining": "0", "x-ratelimit-reset": String(Int(now.timeIntervalSince1970) + 1800)], Data())
            }
        )
        let expectedURL = URL(string: "https://github.com/\(AppUpdate.repository)/releases/tag/v0.4.13")!
        XCTAssertEqual(outcome, .checked(.available(UpdateOffer(version: "0.4.13", pageURL: expectedURL, download: nil))),
                       "跳转已确认有新版时，即使 API 被限流也应直接提示新版去发布页下载")
    }

    func testTwoStageFetchReturnsOfflineWithoutHittingAPIWhenNotConnected() async {
        let apiCalls = CallCounter()
        let outcome = await AppUpdater.fetchLatest(
            current: "0.4.12",
            now: Date(timeIntervalSince1970: 1_800_000_000),
            probeRedirect: { _, _ in throw URLError(.notConnectedToInternet) },
            fetchAPI: { _, _ in
                await apiCalls.increment()
                return (200, [:], Data())
            }
        )
        XCTAssertEqual(outcome, .offline)
        let count = await apiCalls.count
        XCTAssertEqual(count, 0)
    }

    /// 2026-12-06 14:36 的真实故障：DNS 卡住，跳转探测和 API 都超时
    func testTwoStageFetchReportsTransientWhenBothStagesTimeOut() async {
        let apiCalls = CallCounter()
        let outcome = await AppUpdater.fetchLatest(
            current: "0.4.12",
            now: Date(timeIntervalSince1970: 1_800_000_000),
            probeRedirect: { _, _ in throw URLError(.timedOut) },
            fetchAPI: { _, _ in
                await apiCalls.increment()
                throw URLError(.timedOut)
            }
        )
        XCTAssertEqual(outcome, .transient(nil))
        let count = await apiCalls.count
        XCTAssertEqual(count, 1, "探测超时后仍回退问一次 API")
    }

    func testTwoStageFetchUsesAPIWhenOnlyRedirectTimesOut() async {
        let repo = AppUpdate.repository
        let json: [String: Any] = [
            "tag_name": "v0.4.12", "html_url": "https://github.com/\(repo)/releases/tag/v0.4.12",
            "draft": false, "prerelease": false, "assets": [],
        ]
        let body = try! JSONSerialization.data(withJSONObject: json)
        let outcome = await AppUpdater.fetchLatest(
            current: "0.4.12",
            now: Date(timeIntervalSince1970: 1_800_000_000),
            probeRedirect: { _, _ in throw URLError(.cannotFindHost) },
            fetchAPI: { _, _ in (200, [:], body) }
        )
        XCTAssertEqual(outcome, .checked(.upToDate))
    }

    func testTwoStageFetchShowsManualOfferButStaysTransientWhenAPIUnreachable() async {
        let pageURL = URL(string: "https://github.com/\(AppUpdate.repository)/releases/tag/v0.4.13")!
        let manual = UpdateOffer(version: "0.4.13", pageURL: pageURL, download: nil)
        for failure in [URLError(.timedOut), URLError(.networkConnectionLost), URLError(.notConnectedToInternet)] {
            let outcome = await AppUpdater.fetchLatest(
                current: "0.4.12",
                now: Date(timeIntervalSince1970: 1_800_000_000),
                probeRedirect: { _, _ in (302, pageURL.absoluteString) },
                fetchAPI: { _, _ in throw failure }
            )
            XCTAssertEqual(outcome, .transient(manual), "跳转已确认新版、API 没答复（\(failure.code)）：先给发布页按钮，但不算查过")
        }
        let outcome503 = await AppUpdater.fetchLatest(
            current: "0.4.12",
            now: Date(timeIntervalSince1970: 1_800_000_000),
            probeRedirect: { _, _ in (302, pageURL.absoluteString) },
            fetchAPI: { _, _ in (503, [:], Data("<html>".utf8)) }
        )
        XCTAssertEqual(outcome503, .transient(manual))
    }

    func testTwoStageFetchTreatsServerErrorAsTransientAndOtherErrorsAsFailed() async {
        let outcome503 = await AppUpdater.fetchLatest(
            current: "0.4.12",
            now: Date(timeIntervalSince1970: 1_800_000_000),
            probeRedirect: { _, _ in (503, nil) },
            fetchAPI: { _, _ in (503, [:], Data()) }
        )
        XCTAssertEqual(outcome503, .transient(nil))
        let outcome404 = await AppUpdater.fetchLatest(
            current: "0.4.12",
            now: Date(timeIntervalSince1970: 1_800_000_000),
            probeRedirect: { _, _ in (404, nil) },
            fetchAPI: { _, _ in (404, [:], Data()) }
        )
        XCTAssertEqual(outcome404, .failed)
        let outcomeBadResponse = await AppUpdater.fetchLatest(
            current: "0.4.12",
            now: Date(timeIntervalSince1970: 1_800_000_000),
            probeRedirect: { _, _ in throw URLError(.badServerResponse) },
            fetchAPI: { _, _ in throw URLError(.badServerResponse) }
        )
        XCTAssertEqual(outcomeBadResponse, .failed)
    }

    func testTransientFailureBacksOffPersistsAcrossRestartAndRetries() async {
        let defaults = TransientDefaults()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var currentNow = start
        let pending = PendingUpdateFetch()

        let settings1 = AppSettings(defaults: defaults, allowsSystemActions: false)
        let updater1 = AppUpdater(settings: settings1, state: OfficialPanelState(), currentVersion: { "0.4.12" },
                                  now: { currentNow }, fetchLatest: { await pending.fetch($0, $1) }, openURL: { _ in })
        updater1.start()
        let began = await waitFor { await pending.calls == 1 }
        XCTAssertTrue(began)
        await pending.finish(.transient(nil))
        let recorded = await waitFor { settings1.updateRetryAt != nil }
        XCTAssertTrue(recorded)
        XCTAssertNil(settings1.updateLastAttempt, "没拿到 GitHub 答复不应占掉当天窗口")
        XCTAssertEqual(settings1.updateRetryAt, start.addingTimeInterval(AppUpdate.transientBackoff[0]))
        XCTAssertEqual(settings1.updateTransientFailures, 1)

        currentNow = start.addingTimeInterval(5 * 60)
        updater1.check()
        try? await Task.sleep(nanoseconds: 50_000_000)
        let callsInBackoff = await pending.calls
        XCTAssertEqual(callsInBackoff, 1, "退避期内定时器不发请求")
        updater1.stop()

        // 退避期内重启（桌面联动带起）：不发请求
        let settings2 = AppSettings(defaults: defaults, allowsSystemActions: false)
        let state2 = OfficialPanelState()
        let updater2 = AppUpdater(settings: settings2, state: state2, currentVersion: { "0.4.12" },
                                  now: { currentNow }, fetchLatest: { await pending.fetch($0, $1) }, openURL: { _ in })
        updater2.start()
        try? await Task.sleep(nanoseconds: 50_000_000)
        let callsAfterRestart = await pending.calls
        XCTAssertEqual(callsAfterRestart, 1, "重启后退避照样生效")

        // 退避到期：重试成功，按钮出来，退避记录清掉
        currentNow = start.addingTimeInterval(AppUpdate.transientBackoff[0])
        updater2.check()
        let retried = await waitFor { await pending.calls == 2 }
        XCTAssertTrue(retried)
        let offer = UpdateOffer(version: "0.4.13", pageURL: AppUpdate.releasesPage, download: nil)
        await pending.finish(.checked(.available(offer)))
        let shown = await waitFor { state2.update == .available(offer) }
        XCTAssertTrue(shown)
        XCTAssertNil(settings2.updateRetryAt)
        XCTAssertEqual(settings2.updateTransientFailures, 0)
        XCTAssertEqual(settings2.updateLastAttempt, currentNow)
        updater2.stop()
        await pending.finishAll()
    }

    func testWakeTriggersDelayedCheckOnlyWhenDueAndSleepCancelsIt() async {
        let defaults = TransientDefaults()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var currentNow = start
        let pending = PendingUpdateFetch()
        let center = NotificationCenter()
        let settings = AppSettings(defaults: defaults, allowsSystemActions: false)
        settings.updateLastAttempt = start.addingTimeInterval(-(AppUpdate.checkInterval - 600))  // 再过 10 分钟才满一天
        let updater = AppUpdater(settings: settings, state: OfficialPanelState(), currentVersion: { "0.4.12" },
                                 now: { currentNow }, fetchLatest: { await pending.fetch($0, $1) }, openURL: { _ in },
                                 wakeCenter: center, wakeDelay: 0.05, networkDelay: 0.05, observesNetwork: false)
        updater.start()

        // 没到一天时醒来：补看一眼，不发请求
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        try? await Task.sleep(nanoseconds: 150_000_000)
        var calls = await pending.calls
        XCTAssertEqual(calls, 0, "没到检查时间，唤醒补查不发请求")

        // 睡了一夜：醒来后马上又睡，这次补查取消
        currentNow = start.addingTimeInterval(8 * 3600)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        try? await Task.sleep(nanoseconds: 150_000_000)
        calls = await pending.calls
        XCTAssertEqual(calls, 0, "醒来后还没到补查时间又睡过去：取消补查")

        // 真正醒来：等一会儿后补查
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        let checked = await waitFor { await pending.calls == 1 }
        XCTAssertTrue(checked, "醒来时已过检查时间：延迟后补查一次")

        // 连续多次唤醒不会叠加请求（检查中、或者查完当天不再查）
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        try? await Task.sleep(nanoseconds: 150_000_000)
        calls = await pending.calls
        XCTAssertEqual(calls, 1)
        updater.stop()
        await pending.finishAll()
    }

    func testNetworkRecoveryTriggersCheckAndDisconnectCancelsIt() async {
        let defaults = TransientDefaults()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let pending = PendingUpdateFetch()
        let settings = AppSettings(defaults: defaults, allowsSystemActions: false)
        let updater = AppUpdater(settings: settings, state: OfficialPanelState(), currentVersion: { "0.4.12" },
                                 now: { start }, fetchLatest: { await pending.fetch($0, $1) }, openURL: { _ in },
                                 wakeCenter: NotificationCenter(), wakeDelay: 0.05, networkDelay: 0.05, observesNetwork: false)
        // 启动时没网：请求发不出去，算 offline，不占窗口也不计次数
        updater.start()
        let first = await waitFor { await pending.calls == 1 }
        XCTAssertTrue(first)
        await pending.finish(.offline)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(settings.updateLastAttempt)
        XCTAssertEqual(settings.updateTransientFailures, 0)

        // 第一次回报只当基准；刚连上又断开：取消补查
        updater.networkChanged(satisfied: false)
        updater.networkChanged(satisfied: true)
        updater.networkChanged(satisfied: false)
        try? await Task.sleep(nanoseconds: 150_000_000)
        var calls = await pending.calls
        XCTAssertEqual(calls, 1, "连上后还没到补查时间又断开：不发请求")

        // 真正连上：等一会儿后补查
        updater.networkChanged(satisfied: true)
        let rechecked = await waitFor { await pending.calls == 2 }
        XCTAssertTrue(rechecked, "网络从断开变成连上：补查一次")
        await pending.finish(.checked(.upToDate))
        let recorded = await waitFor { settings.updateLastAttempt != nil }
        XCTAssertTrue(recorded)

        // 已经查过：之后再断网重连不再发请求
        updater.networkChanged(satisfied: false)
        updater.networkChanged(satisfied: true)
        try? await Task.sleep(nanoseconds: 150_000_000)
        calls = await pending.calls
        XCTAssertEqual(calls, 2, "当天已有结果：网络恢复补查也不多发请求")
        updater.stop()
        await pending.finishAll()
    }

    func testTwoStageFetchFallsBackToAPIWhenRedirectInconclusive() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let reset = String(Int(now.timeIntervalSince1970) + 1800)
        let outcome = await AppUpdater.fetchLatest(
            current: "0.4.12",
            now: now,
            probeRedirect: { _, _ in (200, nil) },
            fetchAPI: { _, _ in (403, ["x-ratelimit-remaining": "0", "x-ratelimit-reset": reset], Data()) }
        )
        XCTAssertEqual(outcome, .rateLimited(until: now.addingTimeInterval(1800)))
    }

    func testRateLimitPersistsRecheckShowsCheckingAndHandlesOfflineHonestly() async {
        let defaults = TransientDefaults()
        let startTime = Date(timeIntervalSince1970: 1_800_000_000)
        var currentNow = startTime
        let pending = PendingUpdateFetch()

        let settings1 = AppSettings(defaults: defaults, allowsSystemActions: false)
        let state1 = OfficialPanelState()
        let updater1 = AppUpdater(settings: settings1, state: state1, currentVersion: { "0.4.12" },
                                  now: { currentNow }, fetchLatest: { await pending.fetch($0, $1) }, openURL: { _ in })
        updater1.start()
        let began = await waitFor { await pending.calls == 1 }
        XCTAssertTrue(began)
        let limitUntil = startTime.addingTimeInterval(40 * 60)
        await pending.finish(.rateLimited(until: limitUntil))
        let settled = await waitFor { state1.update == .rateLimited(until: limitUntil) }
        XCTAssertTrue(settled)
        XCTAssertEqual(settings1.updateRateLimitedUntil, limitUntil)
        updater1.stop()

        // 重启后恢复限流条且不自动发网络请求
        currentNow = startTime.addingTimeInterval(10 * 60)
        let settings2 = AppSettings(defaults: defaults, allowsSystemActions: false)
        let state2 = OfficialPanelState()
        let updater2 = AppUpdater(settings: settings2, state: state2, currentVersion: { "0.4.12" },
                                  now: { currentNow }, fetchLatest: { await pending.fetch($0, $1) }, openURL: { _ in })
        updater2.start()
        XCTAssertEqual(state2.update, .rateLimited(until: limitUntil))
        let callsAfterRestart = await pending.calls
        XCTAssertEqual(callsAfterRestart, 1)

        // 到期后点重新检查：立刻切 checking，连点不重复发请求，断网后切 recheckFailed 而不是假限流
        currentNow = limitUntil.addingTimeInterval(5)
        updater2.recheck()
        XCTAssertEqual(state2.update, .checking, "点击重新检查后应立刻显示检查中")
        XCTAssertEqual(settings2.updateRateLimitedUntil, limitUntil, "请求未完成前不应脏写持久化限流时间")
        updater2.recheck()
        let startedRecheck = await waitFor { await pending.calls == 2 }
        XCTAssertTrue(startedRecheck)
        let callsAfterDoubleClick = await pending.calls
        XCTAssertEqual(callsAfterDoubleClick, 2)

        currentNow = limitUntil.addingTimeInterval(7)
        await pending.finish(.offline)
        let expectedRetry = currentNow.addingTimeInterval(AppUpdate.rateLimitMinimum)
        let failedShown = await waitFor { state2.update == .recheckFailed(until: expectedRetry) }
        XCTAssertTrue(failedShown, "重查断网应切到 recheckFailed，而不是误报 GitHub 限流")
        XCTAssertEqual(settings2.updateRateLimitedUntil, limitUntil)

        // 冷却后再次重查成功：切到 available 并清掉持久化限流记录
        currentNow = expectedRetry.addingTimeInterval(1)
        let offer = UpdateOffer(version: "0.4.13", pageURL: AppUpdate.releasesPage, download: nil)
        updater2.recheck()
        let startedThird = await waitFor { await pending.calls == 3 }
        XCTAssertTrue(startedThird)
        await pending.finish(.checked(.available(offer)))
        let gotOffer = await waitFor { state2.update == .available(offer) }
        XCTAssertTrue(gotOffer)
        XCTAssertNil(settings2.updateRateLimitedUntil)
        updater2.stop()
        await pending.finishAll()
    }

    func testDisablingUpdatesCancelsInFlightFetchAndDropsLateResult() async {
        let defaults = TransientDefaults()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let pending = PendingUpdateFetch()
        let settings = AppSettings(defaults: defaults, allowsSystemActions: false)
        let state = OfficialPanelState()
        let updater = AppUpdater(settings: settings, state: state, currentVersion: { "0.4.12" },
                                 now: { now }, fetchLatest: { await pending.fetch($0, $1) }, openURL: { _ in })
        updater.start()
        let began = await waitFor { await pending.calls == 1 }
        XCTAssertTrue(began)

        settings.checkForUpdates = false
        updater.settingChanged()
        XCTAssertEqual(state.update, .none)
        let cancelled = await waitFor { await pending.cancelledCalls == 1 }
        XCTAssertTrue(cancelled, "关闭检查更新开关应取消正在进行的网络请求")

        // 重新打开开关，旧回调不得覆盖当前状态
        settings.checkForUpdates = true
        updater.settingChanged()
        XCTAssertEqual(state.update, .none)
        XCTAssertNil(settings.updateRateLimitedUntil)
        updater.stop()
        await pending.finishAll()
    }

    func testOfflineBootDoesNotConsumeDailyWindow() async {
        let defaults = TransientDefaults()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let pending = PendingUpdateFetch()
        let settings = AppSettings(defaults: defaults, allowsSystemActions: false)
        let state = OfficialPanelState()
        let updater = AppUpdater(settings: settings, state: state, currentVersion: { "0.4.12" },
                                 now: { now }, fetchLatest: { await pending.fetch($0, $1) }, openURL: { _ in })
        updater.start()
        let began = await waitFor { await pending.calls == 1 }
        XCTAssertTrue(began)
        await pending.finish(.offline)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(settings.updateLastAttempt, "开机无网不应写死 24 小时冷却")
        updater.check()
        let retried = await waitFor { await pending.calls == 2 }
        XCTAssertTrue(retried, "恢复联网后应允许再次检查")
        await pending.finish(.checked(.upToDate))
        let recorded = await waitFor { settings.updateLastAttempt != nil }
        XCTAssertTrue(recorded)
        updater.stop()
        await pending.finishAll()
    }

    func testRecheckWithoutCurrentVersionDoesNotDirtyState() {
        let defaults = TransientDefaults()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let settings = AppSettings(defaults: defaults, allowsSystemActions: false)
        let state = OfficialPanelState()
        let expired = now.addingTimeInterval(-60)
        state.update = .rateLimited(until: expired)
        settings.updateRateLimitedUntil = expired
        let updater = AppUpdater(settings: settings, state: state, currentVersion: { nil },
                                 now: { now }, fetchLatest: { _, _ in .failed }, openURL: { _ in })
        updater.recheck()
        XCTAssertEqual(state.update, .rateLimited(until: expired))
        XCTAssertEqual(settings.updateRateLimitedUntil, expired)
        updater.stop()
    }

    func testPrimaryActionOpensReleasePageForRateLimitedAndRecheckFailed() {
        let defaults = TransientDefaults()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let settings = AppSettings(defaults: defaults, allowsSystemActions: false)
        let state = OfficialPanelState()
        var opened: [URL] = []
        let updater = AppUpdater(settings: settings, state: state, currentVersion: { "0.4.12" },
                                 now: { now }, fetchLatest: { _, _ in .failed }, openURL: { opened.append($0) })
        state.update = .rateLimited(until: now.addingTimeInterval(600))
        updater.performPrimaryAction()
        state.update = .recheckFailed(until: now.addingTimeInterval(60))
        updater.performPrimaryAction()
        XCTAssertEqual(opened, [AppUpdate.releasesPage, AppUpdate.releasesPage])
        updater.stop()
    }

    func testManualDownloadAlwaysOpensLatestReleasePageAndBusyStatesIgnoreClicks() async {
        let defaults = TransientDefaults()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let settings = AppSettings(defaults: defaults, allowsSystemActions: false)
        let state = OfficialPanelState()
        var opened: [URL] = []
        let fetches = CallCounter()
        let updater = AppUpdater(settings: settings, state: state, currentVersion: { "0.4.12" },
                                 now: { now }, fetchLatest: { _, _ in await fetches.increment(); return .failed },
                                 openURL: { opened.append($0) })
        let oldPage = URL(string: "https://github.com/\(AppUpdate.repository)/releases/tag/v0.4.13")!
        let old = UpdateOffer(version: "0.4.13", pageURL: oldPage, download: nil)
        // 安装失败的旧版本：打开「最新版」发布页，不打开早先那版的页面
        state.update = .failed(old, "下载失败")
        updater.performPrimaryAction()
        XCTAssertEqual(opened, [AppUpdate.releasesPage])
        // 正在确认最新版 / 下载 / 安装时，再点不起作用
        opened.removeAll()
        for busy in [UpdateStatus.preparing(old), .downloading(old), .installing(old)] {
            state.update = busy
            updater.performPrimaryAction()
            updater.install()
        }
        XCTAssertEqual(opened, [])
        let fetchCount = await fetches.count
        XCTAssertEqual(fetchCount, 0)
        updater.stop()
    }

    // MARK: - 点「更新」：先重查，装 GitHub 现在的最新版

    nonisolated private func full(_ v: String) -> UpdateOffer {
        UpdateOffer(version: v, pageURL: URL(string: "https://github.com/\(AppUpdate.repository)/releases/tag/v\(v)")!,
                    download: .init(url: URL(string: "https://github.com/\(AppUpdate.repository)/releases/download/v\(v)/QuotaPet-\(v).zip")!,
                                    sha256: String(repeating: "ab", count: 32), size: 1000))
    }
    nonisolated private func pageOnly(_ v: String) -> UpdateOffer {
        UpdateOffer(version: v, pageURL: URL(string: "https://github.com/\(AppUpdate.repository)/releases/tag/v\(v)")!, download: nil)
    }
    private let fakeTarget = AppUpdater.InstallTarget(app: URL(fileURLWithPath: "/nonexistent/QuotaPet.app"),
                                                      bundleID: "dev.quotapet.app", pid: 1, desktopAutostart: false)

    private final class InstallSpy {
        var installed: [String] = []
        var opened: [URL] = []
        var statuses: [UpdateStatus] = []
    }

    /// 面板上是 shown；点「更新」时重查返回 fresh。返回装了哪版、打开了什么，以及过程中的状态
    private func clickUpdate(shown: UpdateOffer, fresh: @escaping @Sendable () async -> AppUpdate.Outcome,
                             settings: AppSettings, timeout: TimeInterval = AppUpdate.installCheckTimeout,
                             midFlight: ((AppUpdater) -> Void)? = nil,
                             done: @escaping (InstallSpy, UpdateStatus) -> Bool) async -> (InstallSpy, OfficialPanelState) {
        let state = OfficialPanelState()
        let spy = InstallSpy()
        let target = fakeTarget
        let updater = AppUpdater(settings: settings, state: state, currentVersion: { "0.4.12" },
                                 now: { Date(timeIntervalSince1970: 1_800_000_000) }, fetchLatest: { _, _ in await fresh() },
                                 openURL: { spy.opened.append($0) }, observesNetwork: false,
                                 installTarget: { target },
                                 performInstall: { offer, _, _ in spy.installed.append(offer.version) },
                                 installCheckTimeout: timeout)
        updater.onChange = { spy.statuses.append(state.update) }
        state.update = .available(shown)
        updater.performPrimaryAction()
        midFlight?(updater)
        let finished = await waitFor { done(spy, state.update) }
        XCTAssertTrue(finished, "点更新后的流程没走完")
        updater.stop()
        return (spy, state)
    }

    func testClickingUpdateInstallsNewerVersionPublishedSinceTheButtonAppeared() async {
        let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
        let (spy, state) = await clickUpdate(shown: full("0.4.13"), fresh: { .checked(.available(self.full("0.4.14"))) },
                                             settings: settings) { spy, _ in !spy.installed.isEmpty }
        XCTAssertEqual(spy.installed, ["0.4.14"])
        XCTAssertEqual(spy.statuses.first, .preparing(full("0.4.13")))
        XCTAssertEqual(state.update, .downloading(full("0.4.14")))
        XCTAssertEqual(spy.opened, [])
    }

    func testClickingUpdateFallsBackToShownVersionWhenRecheckGetsNoAnswer() async {
        for outcome in [AppUpdate.Outcome.transient(nil), .offline, .rateLimited(until: Date(timeIntervalSince1970: 1_800_003_600)), .failed] {
            let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
            settings.updateRetryAt = Date(timeIntervalSince1970: 1_800_000_600)
            settings.updateTransientFailures = 2
            let (spy, _) = await clickUpdate(shown: full("0.4.13"), fresh: { outcome }, settings: settings) { spy, _ in !spy.installed.isEmpty }
            XCTAssertEqual(spy.installed, ["0.4.13"], "\(outcome)")
            XCTAssertEqual(settings.updateRetryAt, Date(timeIntervalSince1970: 1_800_000_600), "点更新的重查不动自动重试记账：\(outcome)")
            XCTAssertEqual(settings.updateTransientFailures, 2, "\(outcome)")
        }
    }

    func testClickingUpdateOpensLatestReleasePageWhenNewestHasNoVerifiableDownload() async {
        let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
        let (spy, state) = await clickUpdate(shown: full("0.4.13"), fresh: { .transient(self.pageOnly("0.4.14")) },
                                             settings: settings) { spy, _ in !spy.opened.isEmpty }
        XCTAssertEqual(spy.installed, [])
        XCTAssertEqual(spy.opened, [AppUpdate.releasesPage])
        XCTAssertEqual(state.update, .available(pageOnly("0.4.14")))
    }

    func testClickingUpdateHidesButtonWhenGitHubSaysAlreadyLatest() async {
        let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
        let (spy, state) = await clickUpdate(shown: full("0.4.13"), fresh: { .checked(.upToDate) },
                                             settings: settings) { _, status in status == .none }
        XCTAssertEqual(spy.installed, [])
        XCTAssertEqual(spy.opened, [])
        XCTAssertEqual(state.update, .none)
    }

    /// 早先取安装包信息时被限流：限流过去后点「更新」要重新问 GitHub，拿到就在 App 内更新
    func testClickingUpdateRechecksWhenPackageInfoWasMissing() async {
        for newest in ["0.4.13", "0.4.14"] {
            let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
            let (spy, _) = await clickUpdate(shown: pageOnly("0.4.13"), fresh: { .checked(.available(self.full(newest))) },
                                             settings: settings) { spy, _ in !spy.installed.isEmpty || !spy.opened.isEmpty }
            XCTAssertEqual(spy.installed, [newest])
            XCTAssertEqual(spy.opened, [])
        }
    }

    func testClickingUpdateOpensReleasePageWhenPackageInfoIsStillMissing() async {
        let outcomes: [AppUpdate.Outcome] = [.checked(.available(pageOnly("0.4.13"))), .transient(nil), .offline, .failed,
                                             .rateLimited(until: Date(timeIntervalSince1970: 1_800_003_600))]
        for outcome in outcomes {
            let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
            let (spy, state) = await clickUpdate(shown: pageOnly("0.4.13"), fresh: { outcome },
                                                 settings: settings) { spy, _ in !spy.opened.isEmpty }
            XCTAssertEqual(spy.statuses.first, .preparing(pageOnly("0.4.13")), "先重查再打开网页：\(outcome)")
            XCTAssertEqual(spy.installed, [], "\(outcome)")
            XCTAssertEqual(spy.opened, [AppUpdate.releasesPage], "\(outcome)")
            XCTAssertEqual(state.update, .available(pageOnly("0.4.13")), "按钮还在，可以再点：\(outcome)")
        }
    }

    // MARK: - 已经查到的新版本：重启后按钮还在

    private func restart(_ defaults: TransientDefaults, current: String, at now: Date, pending: PendingUpdateFetch) -> (AppUpdater, AppSettings, OfficialPanelState) {
        let settings = AppSettings(defaults: defaults, allowsSystemActions: false)
        let state = OfficialPanelState()
        let updater = AppUpdater(settings: settings, state: state, currentVersion: { current }, now: { now },
                                 fetchLatest: { await pending.fetch($0, $1) }, openURL: { _ in }, observesNetwork: false)
        updater.start()
        return (updater, settings, state)
    }

    func testFoundVersionSurvivesRestartUntilInstalled() async {
        let defaults = TransientDefaults()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let pending = PendingUpdateFetch()
        let (first, _, firstState) = restart(defaults, current: "0.4.12", at: start, pending: pending)
        let began = await waitFor { await pending.calls == 1 }
        XCTAssertTrue(began)
        await pending.finish(.checked(.available(full("0.4.13"))))
        let found = await waitFor { firstState.update == .available(self.full("0.4.13")) }
        XCTAssertTrue(found)
        first.stop()

        // 当天重启：不重查，按钮照样在
        let (second, settings, state) = restart(defaults, current: "0.4.12", at: start.addingTimeInterval(3600), pending: pending)
        XCTAssertEqual(state.update.offer?.version, "0.4.13")
        XCTAssertFalse(state.update.busy)
        // 关掉检查开关就收起，重新打开又出来
        settings.checkForUpdates = false
        second.settingChanged()
        XCTAssertEqual(state.update, .none)
        settings.checkForUpdates = true
        second.settingChanged()
        XCTAssertEqual(state.update.offer?.version, "0.4.13")
        second.stop()
        try? await Task.sleep(nanoseconds: 50_000_000)
        let calls = await pending.calls
        XCTAssertEqual(calls, 1, "没满一天，重启和开关都不发请求")

        // 装好以后：不再提示，记录也清掉
        let (third, _, thirdState) = restart(defaults, current: "0.4.13", at: start.addingTimeInterval(7200), pending: pending)
        XCTAssertEqual(thirdState.update, .none)
        third.stop()
        let (fourth, _, fourthState) = restart(defaults, current: "0.4.12", at: start.addingTimeInterval(7300), pending: pending)
        XCTAssertEqual(fourthState.update, .none, "清掉的记录不会再出来")
        fourth.stop()
        await pending.finishAll()
    }

    func testRememberedVersionIsDroppedWhenGitHubSaysAlreadyLatest() async {
        let defaults = TransientDefaults()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let pending = PendingUpdateFetch()
        let (first, _, firstState) = restart(defaults, current: "0.4.12", at: start, pending: pending)
        _ = await waitFor { await pending.calls == 1 }
        await pending.finish(.checked(.available(pageOnly("0.4.13"))))
        _ = await waitFor { firstState.update.offer != nil }
        first.stop()

        // 第二天启动：先显示记住的，同时重查；GitHub 说已是最新（那版被撤下）就收起并忘掉
        let nextDay = start.addingTimeInterval(AppUpdate.checkInterval)
        let (second, _, state) = restart(defaults, current: "0.4.12", at: nextDay, pending: pending)
        XCTAssertEqual(state.update.offer?.version, "0.4.13")
        let rechecked = await waitFor { await pending.calls == 2 }
        XCTAssertTrue(rechecked)
        await pending.finish(.checked(.upToDate))
        let cleared = await waitFor { state.update == .none }
        XCTAssertTrue(cleared)
        second.stop()
        let (third, _, thirdState) = restart(defaults, current: "0.4.12", at: nextDay.addingTimeInterval(60), pending: pending)
        XCTAssertEqual(thirdState.update, .none)
        third.stop()
        await pending.finishAll()
    }

    func testTurningChecksOffWhileConfirmingStillFinishesTheUpdate() async {
        let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
        let pending = PendingUpdateFetch()
        let (spy, _) = await clickUpdate(shown: full("0.4.13"), fresh: { await pending.fetch("0.4.12", Date()) }, settings: settings,
                                         midFlight: { updater in
                                             settings.checkForUpdates = false
                                             updater.settingChanged()
                                             Task { _ = await self.waitFor { await pending.calls == 1 }
                                                    await pending.finish(.checked(.available(self.full("0.4.14")))) }
                                         }) { spy, _ in !spy.installed.isEmpty }
        XCTAssertEqual(spy.installed, ["0.4.14"])
    }

    func testClickingUpdateDoesNotWaitLongOnAHungNetwork() async {
        let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
        let pending = PendingUpdateFetch()
        let started = ProcessInfo.processInfo.systemUptime
        let (spy, _) = await clickUpdate(shown: full("0.4.13"), fresh: { await pending.fetch("0.4.12", Date()) }, settings: settings,
                                         timeout: 0.1) { spy, _ in !spy.installed.isEmpty }
        XCTAssertEqual(spy.installed, ["0.4.13"], "确认卡住超时后按面板上那版装")
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 1.5)
        let cancelled = await waitFor { await pending.cancelledCalls == 1 }
        XCTAssertTrue(cancelled, "超时后取消卡住的那次请求")
    }
}
