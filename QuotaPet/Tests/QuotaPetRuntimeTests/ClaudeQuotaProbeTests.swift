import XCTest
@testable import QuotaPet
import QuotaPetCore

/// 用临时的假 CLI 脚本跑真实的探测循环；画面都是编造的，不运行真正的 Claude CLI，不碰 ~/.claude
final class ClaudeQuotaProbeTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("ClaudeQuotaProbe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    /// 假 CLI：先画输入框，收到 /usage 后画出两种额度，再按 rest 继续。spin N：转圈 N 次，每次约 0.1 秒
    private func read(rest: String) async throws -> ClaudeUsageReading {
        let script = """
        #!/bin/sh
        spin() { i=0; while [ $i -lt $1 ]; do printf '\\r* Scanning %s' $i; sleep 0.1; i=$((i+1)); done; printf '\\r\\n'; }
        printf '────────────\\n❯ \\n────────────\\n'
        IFS= read -r line
        printf '\\033[2J\\033[H'
        printf 'Current session\\n###  20%% used\\nResets 4:20am (Australia/Sydney)\\n\\n'
        printf 'Current week (all models)\\n#  5%% used\\n\\n'
        \(rest)
        """
        let binary = directory.appendingPathComponent("claude")
        try Data(script.utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        let process = try PTYProcess(executableURL: binary, arguments: [], workingDirectory: directory,
                                     environment: ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"],
                                     rows: ClaudeQuotaProbe.rows, columns: ClaudeQuotaProbe.columns)
        defer { process.closeMaster() }
        let reading = await ClaudeQuotaProbe.runLoop(process: process)
        if process.isRunning { process.forceKill() }
        _ = await process.waitAsync(timeout: 2)
        return reading
    }

    /// 等稳期间下方补上几张长列表（每张最多 8 行）：额度行不能被挤出屏幕
    func testLongPanelKeepsQuotaRowsOnScreen() async throws {
        let reading = try await read(rest: """
        spin 8
        n=0; while [ $n -lt 75 ]; do printf '/example-%s   3%%\\n' $n; n=$((n+1)); done
        spin 100
        """)
        XCTAssertEqual(reading.status, .available)
        XCTAssertEqual(reading.windows.map(\.kind), [.session, .week])
        XCTAssertEqual(reading.windows.map(\.usedPercent), [20, 5])
    }

    /// 已经读到额度、还在等稳时 CLI 自己退出：屏幕上的额度照样采用
    func testExitWhileSettlingKeepsReading() async throws {
        let reading = try await read(rest: "spin 8\nexit 0")
        XCTAssertEqual(reading.status, .available)
        XCTAssertEqual(reading.windows.map(\.kind), [.session, .week])
    }
}
