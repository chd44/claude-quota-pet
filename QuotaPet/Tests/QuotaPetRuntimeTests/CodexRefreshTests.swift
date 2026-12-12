import XCTest
@testable import QuotaPet
@testable import QuotaPetCore

/// 控制合成数据源每轮的返回时机，保证手动刷新落在后台任务的下一轮。
private final class ControlledCodex: UsageProvider, @unchecked Sendable {
    enum Failure: Error { case readFailed }
    let id = ProviderID.codex
    let watchPaths = [String]()
    let pollInterval: TimeInterval = 3600
    func isRelevantChange(path: String) -> Bool { false }
    let started = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    let values: [Double?]
    private var index = 0  // 只在 UsageStore 的串行队列访问

    init(_ values: [Double?]) { self.values = values }
    func snapshot(now: Date) throws -> UsageSnapshot {
        started.signal()
        guard proceed.wait(timeout: .now() + 10) == .success, index < values.count else { throw Failure.readFailed }
        defer { index += 1 }
        guard let value = values[index] else { throw Failure.readFailed }
        return UsageSnapshot(provider: .codex, windows: [UsageWindow(id: "five_hour", title: "test", duration: 18000, percent: value)],
                             generatedAt: now, officialAt: now)
    }
}

@MainActor
final class CodexRefreshTests: XCTestCase {
    private func waitFor(_ predicate: () -> Bool, seconds: Double = 3) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while !predicate() {
            if ProcessInfo.processInfo.systemUptime > deadline { return false }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return true
    }

    func testSlowManualReadWaitsForItsOwnBatch() async {
        let source = ControlledCodex([11, 33])
        let store = UsageStore(providers: [source], settings: AppSettings(defaults: TransientDefaults(), allowsSystemActions: false))
        store.refreshNow()
        let started = await waitFor { source.started.wait(timeout: .now()) == .success }
        XCTAssertTrue(started)
        var results: [Double] = []
        for _ in 0..<2 {
            store.reloadCodex { notice in
                XCTAssertEqual(notice.kind, .done)
                results.append(store.snapshot(for: .codex)?.windows.first?.percent ?? -1)
            }
        }
        source.proceed.signal()
        let queued = await waitFor { source.started.wait(timeout: .now()) == .success }
        XCTAssertTrue(queued)
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertTrue(results.isEmpty, "读取还在进行，不能根据旧快照提前报告")
        source.proceed.signal()
        let done = await waitFor { results.count == 2 }
        XCTAssertTrue(done)
        XCTAssertEqual(results, [33, 33])
    }

    func testFailureWithOldSnapshotReportsFailure() async {
        let source = ControlledCodex([44, nil])
        let store = UsageStore(providers: [source], settings: AppSettings(defaults: TransientDefaults(), allowsSystemActions: false))
        source.proceed.signal()
        store.refreshNow()
        let ready = await waitFor { store.snapshot(for: .codex) != nil }
        XCTAssertTrue(ready)
        var notice: RefreshNotice?
        source.proceed.signal()
        store.reloadCodex { notice = $0 }
        let done = await waitFor { notice != nil }
        XCTAssertTrue(done)
        XCTAssertEqual(notice?.kind, .failed)
        XCTAssertEqual(store.snapshot(for: .codex)?.windows.first?.percent, 44)
    }

    func testUnknownResetNeverImpliesAnUnusedWindow() throws {
        let now = Date()
        let reading = ClaudeUsageParser.parse(lines: ["Current session", "0.1% used", "Resets 3am (Unknown/Region)"], now: now)
        let w = try XCTUnwrap(reading.snapshot(now: now).windows.first)
        XCTAssertEqual(QuotaCard(window: w, now: now).resetText, tr("重置时间以官方页面为准", "See the official page for the reset time"))
    }
}

extension CodexRefreshTests {
    func testActualScannerReportsUnreadableFileAndDirectoryThenRecovers() async throws {
        let manager = FileManager.default
        let home = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = home.appendingPathComponent("sessions", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: home) }
        let file = folder.appendingPathComponent("test.jsonl")
        func line(_ percent: Int, secondsAgo: Double) -> String {
            let when = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-secondsAgo))
            let reset = Int(Date().timeIntervalSince1970) + 600
            return """
            {"timestamp":"\(when)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":\(percent),"window_minutes":300,"resets_at":\(reset)}}}}

            """
        }
        try Data(line(21, secondsAgo: 60).utf8).write(to: file)
        let store = UsageStore(providers: [CodexProvider(home: home)], settings: AppSettings(defaults: TransientDefaults(), allowsSystemActions: false))
        func refresh() async -> RefreshNotice {
            await withCheckedContinuation { c in store.reloadCodex { c.resume(returning: $0) } }
        }
        let ready = await refresh()
        XCTAssertEqual(ready.kind, .done)
        for item in [file, folder] {
            let permissions = try manager.attributesOfItem(atPath: item.path)[.posixPermissions]!
            try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: item.path)
            defer { try? manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: item.path) }
            let notice = await refresh()
            XCTAssertEqual(notice.kind, .failed)
            XCTAssertEqual(store.snapshot(for: .codex)?.windows.first?.percent, 21)
        }
        try Data(line(42, secondsAgo: 10).utf8).write(to: file, options: .atomic)
        let recovered = await refresh()
        XCTAssertEqual(recovered.kind, .done)
        XCTAssertEqual(store.snapshot(for: .codex)?.windows.first?.percent, 42)
        let moved = home.appendingPathComponent("moved")
        try manager.moveItem(at: folder, to: moved)
        let missing = await refresh()
        XCTAssertEqual(missing.kind, .failed, "所有来源都丢失时，不能把历史读数报成刷新成功")
        XCTAssertEqual(store.snapshot(for: .codex)?.windows.first?.percent, 42)
        try manager.moveItem(at: moved, to: folder)
        let available = await refresh()
        XCTAssertEqual(available.kind, .done)
    }
}
