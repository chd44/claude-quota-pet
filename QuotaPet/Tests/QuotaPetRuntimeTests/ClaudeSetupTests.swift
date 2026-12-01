import XCTest
import QuotaPetCore

final class ClaudeSetupTests: XCTestCase {
    func testGuidanceSeparatesMissingCLIFromLoginAndOtherReadFailures() {
        let now = Date()
        XCTAssertEqual(ClaudeSetupStage.resolve(reading: .init(status: .unavailable), querying: false, now: now), .install)
        XCTAssertEqual(ClaudeSetupStage.resolve(reading: .init(status: .signInRequired), querying: false, now: now), .initialize)
        XCTAssertEqual(ClaudeSetupStage.resolve(reading: .init(status: .confirmationRequired), querying: false, now: now), .initialize)
        XCTAssertEqual(ClaudeSetupStage.resolve(reading: .init(status: .unknown), querying: false, now: now), .retry)
        XCTAssertEqual(ClaudeSetupStage.resolve(reading: .init(status: .unavailable), querying: true, now: now), .checking)
    }

    func testSetupOnlyFinishesWithFreshUsableQuota() {
        let now = Date()
        let reading = ClaudeUsageReading(status: .available,
            windows: [.init(kind: .session, usedPercent: 23, resetsAt: nil)], checkedAt: now)
        XCTAssertEqual(ClaudeSetupStage.resolve(reading: reading, querying: false, now: now), .ready)
        XCTAssertEqual(ClaudeSetupStage.resolve(reading: reading, querying: true, now: now), .ready)
        XCTAssertEqual(ClaudeSetupStage.resolve(reading: reading, querying: false, now: now.addingTimeInterval(3600)), .retry)
        XCTAssertEqual(ClaudeSetupStage.resolve(reading: .init(status: .available), querying: false, now: now), .retry)
    }

    func testCopiedCommandRunsDetectedDesktopBinaryEvenOutsidePATH() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qpet-claude-setup-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let binary = root.appendingPathComponent("desktop's $(false) folder/claude")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nprintf 'fixture-cli-started'\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", ClaudeSetupCommand.start(binary: binary, home: root)]
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        let result = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(result, "fixture-cli-started")
    }

    func testMissingCLICopyTargetsDefaultInstallLocation() {
        XCTAssertEqual(ClaudeSetupCommand.start(binary: nil, home: URL(fileURLWithPath: "/fixture/new user")),
                       "'/fixture/new user/.local/bin/claude'")
    }
}
