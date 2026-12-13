import Foundation
import Darwin
import QuotaPetCore

/// 通过官方 Codex CLI 的 `app-server` 查一次重置卡：只发 CodexResetProtocol 里那三条固定消息，只查看，不会使用。
/// CLI 用它自己的登录状态联网；QuotaPet 不读凭据，也不保存 CLI 的原始输出。
struct CodexResetProbe: Sendable {
    var binary: URL?
    var codexHome: URL
    /// 专用空目录，不碰任何项目文件
    var workingDirectory: URL
    var version: String
    var timeout: TimeInterval = 20
    var outputLimit = 1_048_576
    /// 启动 CLI 最多等这么久（系统检查程序、磁盘没反应时，启动本身会卡住）
    var launchTimeout: TimeInterval = 10
    /// 测试替身：换成会卡住的启动
    var start: @Sendable (Process) throws -> Void = { try $0.run() }
    var gate = CodexLaunchGate.shared

    static func live() -> CodexResetProbe {
        let fm = FileManager.default, home = fm.homeDirectoryForCurrentUser
        return CodexResetProbe(
            binary: CodexCLILocator.candidates(home: home).first { fm.isExecutableFile(atPath: $0.path) },
            codexHome: CodexLogScanner.defaultHome,
            workingDirectory: home.appendingPathComponent("Library/Application Support/QuotaPet/CodexResetCheck", isDirectory: true),
            version: AppUpdater.currentVersion ?? "0")
    }

    func read() async -> CodexResetResult {
        let session = Session()
        let worker = Task.detached(priority: .utility) { await perform(session) }
        // 取消时当场关输入、结束进程：退出 App 时也来得及
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { session.cancel() })
    }

    private func perform(_ session: Session) async -> CodexResetResult {
        // 启动可能一直不返回：放到单独的线程限时等。到时间就放弃这次，之后按失败重试；迟到的 CLI 一启动完就结束它
        let launched = await gate.run(within: launchTimeout) { launch(session) } late: {
            Task.detached(priority: .utility) { await session.shutdown() }
        }
        switch launched {
        case .ready: break
        case .notApplicable: return .notApplicable
        case .failed: return .failed
        case nil:
            session.cancel()
            return .failed
        }
        let result = await converse(session)
        await session.shutdown()
        return result
    }

    enum Launch: Sendable { case ready, failed, notApplicable }

    private func launch(_ session: Session) -> Launch {
        // 没用过 Codex 就不启动：CLI 一启动就会建出它自己的目录
        var isDirectory: ObjCBool = false
        guard let binary, FileManager.default.fileExists(atPath: codexHome.appendingPathComponent("sessions").path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return .notApplicable }
        guard prepareWorkingDirectory(),
              session.launch(binary: binary, workingDirectory: workingDirectory,
                             environment: CodexCLILocator.environment(inherited: ProcessInfo.processInfo.environment, binary: binary), start: start)
        else { return .failed }
        return .ready
    }

    private func converse(_ session: Session) async -> CodexResetResult {
        guard session.write(CodexResetProtocol.initialize(version: version)) else { return .failed }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var buffer = Data(), received = 0, ready = false
        while ProcessInfo.processInfo.systemUptime < deadline, !session.isCancelled {
            let exited = !session.isRunning  // 先看是否已退出、再读：退出前写出的内容这一次一定读得到
            let chunk = session.read()
            if case .data(let data) = chunk {
                received += data.count
                guard received <= outputLimit else { return .failed }
                buffer.append(data)
            }
            let ended = chunk == .end || (exited && chunk == .nothing)
            if ended, !buffer.isEmpty { buffer.append(UInt8(ascii: "\n")) }  // 最后一行可能没有换行
            while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer.removeSubrange(buffer.startIndex...newline)
                switch CodexResetProtocol.parse(line, now: Date()) {
                case .ready where !ready:
                    ready = true
                    guard session.write(CodexResetProtocol.initialized), session.write(CodexResetProtocol.readLimits) else { return .failed }
                case .finished(let result): return result
                default: break
                }
            }
            if ended { return .failed }
            if chunk == .nothing { await Session.pause(0.03) }
        }
        return .failed
    }

    /// 只用属于自己的空目录（和 ClaudeQuotaProbe 一样的检查）
    private func prepareWorkingDirectory() -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: workingDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let attributes = try fm.attributesOfItem(atPath: workingDirectory.path)
            return try attributes[.type] as? FileAttributeType == .typeDirectory
                && (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
                && workingDirectory.resolvingSymlinksInPath().path == workingDirectory.path
                && fm.contentsOfDirectory(atPath: workingDirectory.path).isEmpty
        } catch {
            return false
        }
    }
}

/// 限时启动：启动进程是同步调用，卡住时打断不了，只能不再等它。
/// 卡住的线程收不回来，所以最多同时留几个；满了就直接算失败，等它们返回再试
final class CodexLaunchGate: @unchecked Sendable {
    static let shared = CodexLaunchGate()

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "QuotaPet.codex-reset-launch", qos: .utility, attributes: .concurrent)
    private let limit: Int
    private var running = 0

    init(limit: Int = 4) { self.limit = limit }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// 到时间还没返回（或卡住的已经太多）给 nil；之后才返回 .ready 的，交给 late 收尾
    func run(within seconds: TimeInterval, _ body: @escaping @Sendable () -> CodexResetProbe.Launch,
             late: @escaping @Sendable () -> Void) async -> CodexResetProbe.Launch? {
        guard locked({ running < limit ? { running += 1; return true }() : false }) else { return nil }
        let once = Once()
        return await withCheckedContinuation { continuation in
            queue.async {
                let result = body()
                self.locked { self.running -= 1 }
                if once.claim() { continuation.resume(returning: result) } else if result == .ready { late() }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) {
                if once.claim() { continuation.resume(returning: nil) }
            }
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var claimed = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if claimed { return false }
            claimed = true
            return true
        }
    }
}

/// 一次查询的 CLI 进程。取消可能来自别的线程，写入、关输入和结束进程都在锁里；
/// 启动不在锁里：它可能卡住，不能让取消（在主线程）跟着等
private final class Session: @unchecked Sendable {
    enum Chunk: Equatable { case data(Data), nothing, end }

    private let lock = NSLock()
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private var launched = false
    private var inputOpen = true
    private var cancelled = false

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var isCancelled: Bool { locked { cancelled } }
    var isRunning: Bool { locked { launched && process.isRunning } }

    func launch(binary: URL, workingDirectory: URL, environment: [String: String],
                start: (Process) throws -> Void) -> Bool {
        let prepared = locked {
            guard !cancelled else { return false }
            let writeEnd = input.fileHandleForWriting.fileDescriptor, readEnd = output.fileHandleForReading.fileDescriptor
            // 别让同时启动的其他 CLI 继承这两端，否则关了输入这边的 CLI 也收不到结束
            _ = fcntl(writeEnd, F_SETFD, FD_CLOEXEC)
            _ = fcntl(readEnd, F_SETFD, FD_CLOEXEC)
            _ = fcntl(writeEnd, F_SETNOSIGPIPE, 1)  // CLI 先退出时写入返回错误，不发信号把 App 带走
            _ = fcntl(readEnd, F_SETFL, fcntl(readEnd, F_GETFL) | O_NONBLOCK)
            process.executableURL = binary
            process.arguments = CodexResetProtocol.arguments
            process.currentDirectoryURL = workingDirectory
            process.environment = environment
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            return true
        }
        guard prepared, (try? start(process)) != nil else { return false }
        // 启动期间被取消也算启动了：输入已关、收发会立刻结束，再由 shutdown 结束进程
        locked { launched = true }
        return true
    }

    /// 消息都很短，管道放得下，不会卡住。不用 FileHandle.write：管道断开时它抛的异常接不住
    func write(_ data: Data) -> Bool {
        locked {
            guard inputOpen else { return false }
            return data.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let count = Darwin.write(input.fileHandleForWriting.fileDescriptor, bytes.baseAddress! + sent, bytes.count - sent)
                    if count < 0, errno == EINTR { continue }
                    guard count > 0 else { return false }
                    sent += count
                }
                return true
            }
        }
    }

    func read() -> Chunk {
        var bytes = [UInt8](repeating: 0, count: 32_768)
        let count = Darwin.read(output.fileHandleForReading.fileDescriptor, &bytes, bytes.count)
        if count > 0 { return .data(Data(bytes.prefix(count))) }
        return count == 0 ? .end : .nothing
    }

    private func closeInput() {
        guard inputOpen else { return }
        inputOpen = false
        try? input.fileHandleForWriting.close()
    }

    func cancel() {
        locked {
            cancelled = true
            closeInput()
            if launched, process.isRunning { process.terminate() }
        }
    }

    /// 先关输入，让 CLI 自己退出：npm 版外面包了一层 node，直接强杀会留下里面真正的 CLI。不退再结束、最后强制结束。
    /// 每一步都限时，不用 waitUntilExit（它偶尔漏掉结束通知、永远不返回）
    func shutdown() async {
        locked { closeInput() }
        if await ended(within: 0.5) { return }
        locked { if process.isRunning { process.terminate() } }
        if await ended(within: 2) { return }
        locked { if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) } }
        _ = await ended(within: 1)
    }

    private func ended(within seconds: TimeInterval) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while isRunning {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
            await Self.pause(0.02)
        }
        return true
    }

    /// 任务已取消时 Task.sleep 会立刻返回，等进程收尾就成了空转，所以不用它
    static func pause(_ seconds: TimeInterval) async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { continuation.resume() }
        }
    }
}
