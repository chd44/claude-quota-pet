import XCTest
import Darwin
@testable import QuotaPet
import QuotaPetCore

/// 用临时的假 codex 脚本跑真实的进程收发；不运行真正的 codex，不碰 ~/.codex
final class CodexResetProbeTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodexResetProbe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("codex/sessions"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    private static let hello = #"printf '%s\n' '{"id":1,"result":{}}'"#
    private static let twoCards = #"printf '%s\n' '{"id":2,"result":{"rateLimitResetCredits":{"availableCount":2,"credits":null}}}'"#

    /// 收到哪条就做什么；每个脚本都先记下自己的 PID 和参数
    private func probe(onHello: String = hello, onRead: String = twoCards, body: String? = nil) throws -> CodexResetProbe {
        let dir = directory.path
        let loop = """
        while IFS= read -r line; do
          printf '%s\\n' "$line" >> '\(dir)/in'
          case "$line" in
            *'"id":1,'*) \(onHello) ;;
            *'"id":2,'*) \(onRead) ;;
          esac
        done
        """
        let script = "#!/bin/sh\necho $$ >> '\(dir)/pid'\nprintf '%s\\n' \"$@\" > '\(dir)/args'\n\(body ?? loop)\n"
        let binary = directory.appendingPathComponent("codex-cli")
        try Data(script.utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        return CodexResetProbe(binary: binary, codexHome: directory.appendingPathComponent("codex"),
                               workingDirectory: directory.appendingPathComponent("check"), version: "0.5.0")
    }

    private func file(_ name: String) -> String {
        (try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)) ?? ""
    }

    private func pids() -> [pid_t] { file("pid").split(separator: "\n").compactMap { pid_t($0) } }

    private func assertProcessesEnded(line: UInt = #line) async {
        let all = pids()
        XCTAssertFalse(all.isEmpty, "假 CLI 应该启动过", line: line)
        for pid in all {
            var ended = false
            for _ in 0..<100 where !ended {
                ended = kill(pid, 0) == -1 && errno == ESRCH
                if !ended { try? await Task.sleep(nanoseconds: 20_000_000) }
            }
            XCTAssertTrue(ended, "进程应该已经结束", line: line)
        }
    }

    private func count(_ result: CodexResetResult) -> Int? {
        if case .credits(let credits) = result { return credits.availableCount }
        return nil
    }

    func testReadsCreditsAndSendsOnlyThreeFixedMessages() async throws {
        let result = await (try probe()).read()
        XCTAssertEqual(count(result), 2)
        let expected = CodexResetProtocol.initialize(version: "0.5.0") + CodexResetProtocol.initialized + CodexResetProtocol.readLimits
        XCTAssertEqual(Data(file("in").utf8), expected, "只能发这三条")
        XCTAssertEqual(file("args").split(separator: "\n").map(String.init), CodexResetProtocol.arguments)
        await assertProcessesEnded()
    }

    func testHandlesSplitAndMergedLines() async throws {
        let split = #"printf '%s\n%s' '{"method":"x/changed","params":{}}' '{"id":2,"result":{"rateLimitResetCredits":{"avail'; sleep 0.2; printf '%s\n' 'ableCount":2,"credits":null}}}'"#
        let result = await (try probe(onRead: split)).read()
        XCTAssertEqual(count(result), 2)
    }

    func testAnswerWithoutTrailingNewlineBeforeExitIsStillRead() async throws {
        let last = #"printf '%s' '{"id":2,"result":{"rateLimitResetCredits":{"availableCount":2,"credits":null}}}'; exit 0"#
        let result = await (try probe(onRead: last)).read()
        XCTAssertEqual(count(result), 2)
    }

    func testSilentCLITimesOutAndIsKilled() async throws {
        var silent = try probe(body: "trap '' TERM\nwhile :; do sleep 0.1; done")
        silent.timeout = 1
        let started = ProcessInfo.processInfo.systemUptime
        let result = await silent.read()
        XCTAssertEqual(result, .failed)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 4.5)
        await assertProcessesEnded()
    }

    func testEarlyExitDoesNotCrash() async throws {
        let quitting = try probe(body: "exit 3")
        for _ in 0..<20 {
            let result = await quitting.read()
            XCTAssertEqual(result, .failed)
        }
        // 握手后就退出：后两条写进已经断开的管道
        let afterHello = try probe(onHello: Self.hello + "; exit 3")
        for _ in 0..<20 {
            let result = await afterHello.read()
            XCTAssertEqual(result, .failed)
        }
    }

    func testOutputLimit() async throws {
        var noisy = try probe(body: "while :; do printf '%s\\n' '{\"method\":\"noise\",\"params\":{}}'; done")
        noisy.outputLimit = 10_000
        let result = await noisy.read()
        XCTAssertEqual(result, .failed)
        await assertProcessesEnded()
    }

    func testCancellationEndsProcess() async throws {
        let silent = try probe(body: "while IFS= read -r line; do :; done")
        let task = Task { await silent.read() }
        for _ in 0..<100 where pids().isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
        let started = ProcessInfo.processInfo.systemUptime
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result, .failed)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 3)
        await assertProcessesEnded()
    }

    func testMissingBinaryOrUnusedCodexIsNotApplicable() async throws {
        var missing = try probe()
        missing.binary = nil
        let noBinary = await missing.read()
        XCTAssertEqual(noBinary, .notApplicable)
        let unused = try probe()
        try FileManager.default.removeItem(at: directory.appendingPathComponent("codex/sessions"))
        let noSessions = await unused.read()
        XCTAssertEqual(noSessions, .notApplicable)
        XCTAssertTrue(pids().isEmpty, "没用过 Codex 就不启动 CLI")
    }

    func testNonEmptyWorkingDirectoryIsRefused() async throws {
        let refused = try probe()
        let kept = refused.workingDirectory.appendingPathComponent("keep.txt")
        try FileManager.default.createDirectory(at: refused.workingDirectory, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: kept)
        let result = await refused.read()
        XCTAssertEqual(result, .failed)
        XCTAssertTrue(pids().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
    }
}
