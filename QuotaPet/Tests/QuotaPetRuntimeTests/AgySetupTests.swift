import XCTest
import QuotaPetCore

final class AgySetupTests: XCTestCase {
    func testFindsCustomAbsoluteInstallButNeverSearchesCurrentDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qpet-setup-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home")
        let custom = root.appendingPathComponent("custom bin")
        try FileManager.default.createDirectory(at: custom, withIntermediateDirectories: true)
        let binary = custom.appendingPathComponent("agy")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        XCTAssertEqual(AgyCLILocator.locate(home: home, searchPath: custom.path)?.path, binary.path)
        XCTAssertNil(AgyCLILocator.locate(home: home, searchPath: ".:custom bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: binary.path)
        XCTAssertNil(AgyCLILocator.locate(home: home, searchPath: custom.path))
    }

    func testNewInstallRetriesThenStopsOnlyAfterSuccessfulQuotaRead() {
        let t = Date(timeIntervalSince1970: 10000)
        var policy = CLISetupRetryPolicy()
        policy.start(now: t)
        XCTAssertEqual(policy.step(now: t, hasCLI: false, querying: false, sleeping: false, usable: false), .wait)
        XCTAssertEqual(policy.step(now: t.addingTimeInterval(5), hasCLI: true, querying: false, sleeping: false, usable: false), .retry)
        XCTAssertEqual(policy.step(now: t.addingTimeInterval(10), hasCLI: true, querying: false, sleeping: false, usable: false), .wait)
        XCTAssertEqual(policy.step(now: t.addingTimeInterval(35), hasCLI: true, querying: false, sleeping: false, usable: false), .retry)
        XCTAssertEqual(policy.step(now: t.addingTimeInterval(40), hasCLI: true, querying: false, sleeping: false, usable: true), .finished)
        XCTAssertFalse(policy.watching)
    }

    func testSetupWaitsForInFlightAndSleepAndDoesNotPollForever() {
        let t = Date(timeIntervalSince1970: 10000)
        var policy = CLISetupRetryPolicy()
        policy.start(now: t)
        XCTAssertEqual(policy.step(now: t, hasCLI: true, querying: true, sleeping: false, usable: false), .wait)
        XCTAssertEqual(policy.step(now: t, hasCLI: true, querying: false, sleeping: true, usable: false), .wait)
        XCTAssertEqual(policy.step(now: t.addingTimeInterval(901), hasCLI: false, querying: false, sleeping: false, usable: false), .finished)
        XCTAssertFalse(policy.watching)
        policy.start(now: t.addingTimeInterval(1000))
        XCTAssertEqual(policy.step(now: t.addingTimeInterval(1000), hasCLI: true, querying: false, sleeping: false, usable: false), .retry)
    }

    func testGuidanceDistinguishesMissingInitializationAndVerifiedReading() {
        let now = Date()
        XCTAssertEqual(AgySetupStage.resolve(reading: .init(status: .unavailable), querying: false, now: now), .install)
        XCTAssertEqual(AgySetupStage.resolve(reading: .init(status: .signInRequired), querying: false, now: now), .initialize)
        XCTAssertEqual(AgySetupStage.resolve(reading: .init(status: .confirmationRequired), querying: false, now: now), .initialize)
        XCTAssertEqual(AgySetupStage.resolve(reading: nil, querying: true, now: now), .checking)
        XCTAssertEqual(AgySetupStage.resolve(reading: .init(status: .unknown), querying: false, now: now), .retry)
        let reading = AgyQuotaReading(status: .available, remainingPercent: 70, groupName: "Gemini · 五小时", checkedAt: now, windows: [
            .init(group: "Gemini", window: "每周", remainingPercent: 80),
            .init(group: "Gemini", window: "五小时", remainingPercent: 70)])
        XCTAssertEqual(AgySetupStage.resolve(reading: reading, querying: false, now: now), .ready)
        XCTAssertEqual(AgySetupStage.resolve(reading: reading, querying: false, now: now.addingTimeInterval(1000)), .retry)
    }
}
