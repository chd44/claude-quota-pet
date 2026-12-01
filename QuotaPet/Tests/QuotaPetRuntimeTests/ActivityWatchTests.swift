import XCTest
@testable import QuotaPet
import QuotaPetCore

@MainActor
final class ActivityWatchTests: XCTestCase {
    private func fixture() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("qpet-activity-\(UUID())")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude/projects"), withIntermediateDirectories: true)
        try Data("synthetic history entry\n".utf8).write(to: home.appendingPathComponent(".claude/history.jsonl"))
        return home
    }

    func testOwnQuotaHistoryCannotLightActivity() async throws {
        let home = try fixture()
        defer { try? FileManager.default.removeItem(at: home) }
        let scanned = expectation(description: "Initial metadata scan completed")
        scanned.assertForOverFulfill = false
        let watch = ActivityWatch(source: .claude(home: home, ownFolder: "QuotaCheck"),
                                  beforeTranscriptRead: { scanned.fulfill() })
        watch.startVerdict = { _ in .own }
        var active: [Date] = []
        var starts: [Date] = []
        watch.onActivity = { active.append($0) }
        watch.onStart = { starts.append($0) }
        watch.start()
        await fulfillment(of: [scanned], timeout: 2)
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(active.isEmpty, "QPet's /usage history must not make Claude appear active")
        XCTAssertTrue(starts.isEmpty)
        withExtendedLifetime(watch) {}
    }

    func testPendingHistoryWaitsForVerdictAndRealUserActivityIsReleased() async throws {
        let home = try fixture()
        defer { try? FileManager.default.removeItem(at: home) }
        let scanned = expectation(description: "Initial scan")
        scanned.assertForOverFulfill = false
        let watch = ActivityWatch(source: .claude(home: home, ownFolder: "QuotaCheck"),
                                  beforeTranscriptRead: { scanned.fulfill() })
        var verdict = StartVerdict.undecided
        watch.startVerdict = { _ in verdict }
        var active: [Date] = []
        var starts: [Date] = []
        watch.onActivity = { active.append($0) }
        watch.onStart = { starts.append($0) }
        watch.start()
        await fulfillment(of: [scanned], timeout: 2)
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(active.isEmpty, "Do not flash the activity effect before query ownership is known")
        verdict = .user
        watch.recheckPendingStarts()
        XCTAssertEqual(active.count, 1)
        XCTAssertEqual(starts.count, 1)
    }

    func testRealSessionWriteStillCountsWhileQuotaQueryIsRunning() async throws {
        let home = try fixture()
        defer { try? FileManager.default.removeItem(at: home) }
        let session = home.appendingPathComponent(".claude/projects/real-project/session.jsonl")
        try FileManager.default.createDirectory(at: session.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("synthetic reply\n".utf8).write(to: session)
        let active = expectation(description: "Real conversation is active")
        active.assertForOverFulfill = false
        let watch = ActivityWatch(source: .claude(home: home, ownFolder: "QuotaCheck"))
        watch.startVerdict = { _ in .own }
        watch.onActivity = { _ in active.fulfill() }
        watch.start()
        await fulfillment(of: [active], timeout: 2)
        withExtendedLifetime(watch) {}
    }

    func testMixedScanCannotRenewRealActivityWithNewerOwnQuotaHistory() async throws {
        try await checkMixedHistory(initial: .own, resolved: .own)
    }

    func testMixedPendingOwnHistoryDoesNotRenewActivityAfterQueryEnds() async throws {
        try await checkMixedHistory(initial: .undecided, resolved: .own)
    }

    func testMixedPendingUserHistoryIsReleasedAfterQueryEnds() async throws {
        try await checkMixedHistory(initial: .undecided, resolved: .user)
    }

    private func checkMixedHistory(initial: StartVerdict, resolved: StartVerdict) async throws {
        let home = try fixture()
        defer { try? FileManager.default.removeItem(at: home) }
        let session = home.appendingPathComponent(".claude/projects/real-project/session.jsonl")
        try FileManager.default.createDirectory(at: session.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("synthetic old reply\n".utf8).write(to: session)
        let realWrite = Date().addingTimeInterval(-9 * 60)
        try FileManager.default.setAttributes([.modificationDate: realWrite, .creationDate: realWrite.addingTimeInterval(-60)],
                                              ofItemAtPath: session.path)
        let scanned = expectation(description: "Mixed metadata scan")
        scanned.assertForOverFulfill = false
        let watch = ActivityWatch(source: .claude(home: home, ownFolder: "QuotaCheck"),
                                  beforeTranscriptRead: { scanned.fulfill() })
        var verdict = initial
        watch.startVerdict = { _ in verdict }
        var activity: [Date] = []
        watch.onActivity = { activity.append($0) }
        watch.start()
        await fulfillment(of: [scanned], timeout: 2)
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertFalse(activity.isEmpty, "Keep the real session's activity")
        XCTAssertLessThanOrEqual(try XCTUnwrap(activity.max()), realWrite.addingTimeInterval(0.01),
                                 "Our newer /usage history must not extend the real session's activity window")
        verdict = resolved
        watch.recheckPendingStarts()
        if resolved == .user {
            XCTAssertGreaterThan(try XCTUnwrap(activity.max()), realWrite.addingTimeInterval(60),
                                 "A genuine newer user prompt must be released once ownership is known")
        } else {
            XCTAssertLessThanOrEqual(try XCTUnwrap(activity.max()), realWrite.addingTimeInterval(0.01),
                                     "Resolving our quota history cannot renew activity")
        }
        withExtendedLifetime(watch) {}
    }
}
