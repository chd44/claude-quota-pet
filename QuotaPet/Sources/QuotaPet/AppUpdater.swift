import AppKit
import Combine
import CryptoKit
import Foundation
import Network
import QuotaPetCore

/// 检查和安装新版本。
/// - 两段式检查（每天一次有结果的查询）：先对 github.com/<repo>/releases/latest 发不跟随跳转的 HEAD 探测最新版本号（不耗 api.github.com 匿名额度）；
///   只有发现更新版本（或跳转未决）时才请求 api.github.com 取 SHA-256 与大小；跳转已确认新版但 API 被限流时直接降级为发布页手动下载
/// - 没拿到 GitHub 答复（超时、DNS、连不上、TLS、连接中断、5xx）不算查过：按 15 分钟、30 分钟、1 小时、2 小时退避重试，
///   用完就等明天；退避状态存在本机设置里，重启后照样生效
/// - 电脑唤醒 1 分钟后、网络从断开变成连上 15 秒后各补看一次到没到时间（睡眠会把定时器往后推，电脑也不是时刻联网），
///   补查同样受当天窗口和退避限制
/// - 不带本机信息、不存 cookie；用户点了更新才下载：点的时候先重查一次，装 GitHub 现在的最新版（面板上那版可能是早先查到的）；
///   下载完核对大小和 GitHub 给的 SHA-256，解开后再核对 App 标识、版本号和签名
/// - 任何一步不对就不替换，改为打开最新版发布页；替换由一个小脚本在本程序退出后完成，失败就还原旧版
@MainActor
final class AppUpdater {
    private let settings: AppSettings
    private let state: OfficialPanelState
    private let currentVersionProvider: () -> String?
    private let clock: () -> Date
    private let fetcher: @Sendable (String, Date) async -> AppUpdate.Outcome
    private let openURL: (URL) -> Void
    private let installTarget: () -> InstallTarget?
    /// 测试替身；nil 时真的下载、核对并替换
    private let performInstall: ((UpdateOffer, UpdateOffer.Download, InstallTarget) async -> Void)?
    private let installCheckTimeout: TimeInterval
    private var machine: AppUpdateMachine
    private var timer: Timer?
    private var fetchTask: Task<Void, Never>?
    private let wakeCenter: NotificationCenter
    private let wakeDelay: TimeInterval
    private let networkDelay: TimeInterval
    private let observesNetwork: Bool
    private var wakeObservations: Set<AnyCancellable> = []
    private var pathMonitor: NWPathMonitor?
    private var lastNetworkSatisfied: Bool?
    /// 唤醒或网络恢复后等着补看的那一次（只保留最新一个）
    private var pendingCheckTask: Task<Void, Never>?
    /// 状态变了（出现 / 消失更新按钮）：外面重建菜单
    var onChange: () -> Void = {}
    /// 为了更新而退出前：停掉正在跑的官方 CLI 查询（不走「退出」那条路，那条会暂停桌面自动带起）
    var prepareExit: () -> Void = {}

    init(settings: AppSettings,
         state: OfficialPanelState,
         currentVersion: @escaping () -> String? = { AppUpdater.currentVersion },
         now: @escaping () -> Date = Date.init,
         fetchLatest: @escaping @Sendable (String, Date) async -> AppUpdate.Outcome = { current, now in
             await AppUpdater.fetchLatest(current: current, now: now)
         },
         openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
         wakeCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
         wakeDelay: TimeInterval = AppUpdate.wakeCheckDelay,
         networkDelay: TimeInterval = AppUpdate.networkRecoveryCheckDelay,
         observesNetwork: Bool = true,
         installTarget: (() -> InstallTarget?)? = nil,
         performInstall: ((UpdateOffer, UpdateOffer.Download, InstallTarget) async -> Void)? = nil,
         installCheckTimeout: TimeInterval = AppUpdate.installCheckTimeout) {
        self.settings = settings
        self.installTarget = installTarget ?? { InstallTarget.current() }
        self.performInstall = performInstall
        self.installCheckTimeout = installCheckTimeout
        self.wakeCenter = wakeCenter
        self.wakeDelay = wakeDelay
        self.networkDelay = networkDelay
        self.observesNetwork = observesNetwork
        self.state = state
        self.currentVersionProvider = currentVersion
        self.clock = now
        self.fetcher = fetchLatest
        self.openURL = openURL
        self.machine = AppUpdateMachine(lastAttempt: settings.updateLastAttempt,
                                        rateLimitedUntil: settings.updateRateLimitedUntil,
                                        retryAt: settings.updateRetryAt,
                                        transientFailures: settings.updateTransientFailures,
                                        known: AppUpdate.rememberedOffer(version: settings.updateKnownVersion, current: currentVersion()))
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        fetchTask?.cancel()
        fetchTask = nil
        wakeObservations.removeAll()
        pathMonitor?.cancel()
        pathMonitor = nil
        cancelPendingCheck()
    }

    /// 面板/菜单里的主动作：有新版时先重查再自动安装（仍拿不到安装包信息、或上次安装失败则打开发布页）；限流或重查失败时打开发布页
    func performPrimaryAction() {
        switch state.update {
        case .none, .checking, .preparing, .downloading, .installing:
            return
        case .rateLimited, .recheckFailed, .failed:
            openReleasePage()
        case .available:
            install()
        }
    }

    /// 正在运行的版本号；直接 swift run（没有 Info.plist）时没有，就不检查
    nonisolated static var currentVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    func start() {
        guard currentVersionProvider() != nil else { return }
        let gen = machine.start(enabled: settings.checkForUpdates, now: clock())
        syncFromMachine()
        if let gen { launchFetch(generation: gen) }
        // 每 15 分钟看一眼到没到时间（只比本机时间，不联网）：满一天才查；没拿到答复时按退避有限次重试
        //（限流到期后的重查只由用户点击触发）
        timer?.invalidate()
        let timer = Timer(timeInterval: AppUpdate.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        observeWakeAndNetwork()
    }

    /// 睡眠期间定时器不走，醒来后可能要等很久才到下一跳；电脑也不是时刻联网。所以两个时机补看一次：
    /// - 唤醒后等一会儿（让 Wi-Fi 连上）；这时还没网，请求发不出去算 offline，不计次数也不占窗口
    /// - 网络从断开变成连上后等一会儿（让 DNS、公共 Wi-Fi 登录页之类就绪）；不管醒来多久才联网，连上就补查
    /// 又睡过去或又断网就取消这次补查。check() 自己判断到没到时间、在不在退避期，所以触发多少次都不会多发请求
    private func observeWakeAndNetwork() {
        wakeObservations.removeAll()
        wakeCenter.publisher(for: NSWorkspace.willSleepNotification).sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.cancelPendingCheck() }
        }.store(in: &wakeObservations)
        wakeCenter.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.schedulePendingCheck(after: self?.wakeDelay ?? AppUpdate.wakeCheckDelay)
            }
        }.store(in: &wakeObservations)

        pathMonitor?.cancel()
        pathMonitor = nil
        lastNetworkSatisfied = nil
        guard observesNetwork else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in self?.networkChanged(satisfied: satisfied) }
        }
        monitor.start(queue: DispatchQueue(label: "QuotaPet.update-network-path", qos: .utility))
        pathMonitor = monitor
    }

    /// 网络状态变了：第一次回报只当基准；从断开变成连上才补查，断开时取消还没发的补查
    func networkChanged(satisfied: Bool) {
        let recovered = (lastNetworkSatisfied == false) && satisfied
        lastNetworkSatisfied = satisfied
        if !satisfied {
            cancelPendingCheck()
        } else if recovered {
            schedulePendingCheck(after: networkDelay)
        }
    }

    private func cancelPendingCheck() {
        pendingCheckTask?.cancel()
        pendingCheckTask = nil
    }

    private func schedulePendingCheck(after delay: TimeInterval) {
        pendingCheckTask?.cancel()
        pendingCheckTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.pendingCheckTask = nil
            self.check()
        }
    }

    func settingChanged() {
        if settings.checkForUpdates {
            guard currentVersionProvider() != nil else { return }
            let transition = machine.settingChanged(enabled: true, now: clock())
            syncFromMachine()
            if let gen = transition.fetch { launchFetch(generation: gen) }
        } else {
            cancelPendingCheck()
            let transition = machine.settingChanged(enabled: false, now: clock())
            if transition.cancel {
                fetchTask?.cancel()
                fetchTask = nil
            }
            syncFromMachine()
        }
    }

    func check() {
        guard currentVersionProvider() != nil else { return }
        let gen = machine.timerTick(enabled: settings.checkForUpdates, now: clock())
        syncFromMachine()
        if let gen { launchFetch(generation: gen) }
    }

    /// 限流或失败冷却到期后用户点了「重新检查」：只在点击时查这一次
    func recheck() {
        guard currentVersionProvider() != nil else { return }
        let gen = machine.recheck(enabled: settings.checkForUpdates, now: clock())
        syncFromMachine()
        if let gen { launchFetch(generation: gen) }
    }

    /// 手动下载一律打开「最新版」发布页（releases/latest），不打开早先查到的那版的页面：之后可能又发了更新的版本
    func openReleasePage() {
        openURL(AppUpdate.releasesPage)
    }

    private func launchFetch(generation: Int) {
        guard let current = currentVersionProvider() else { return }
        fetchTask?.cancel()
        let fetcher = self.fetcher
        let startedAt = clock()
        fetchTask = Task { [weak self] in
            let outcome = await fetcher(current, startedAt)
            guard !Task.isCancelled, let self else { return }
            self.fetchTask = nil
            self.machine.finishFetch(generation: generation, outcome: outcome,
                                     enabled: self.settings.checkForUpdates, now: self.clock())
            self.syncFromMachine()
        }
    }

    private func syncFromMachine() {
        if settings.updateLastAttempt != machine.lastAttempt {
            settings.updateLastAttempt = machine.lastAttempt
        }
        if settings.updateRateLimitedUntil != machine.rateLimitedUntil {
            settings.updateRateLimitedUntil = machine.rateLimitedUntil
        }
        if settings.updateRetryAt != machine.retryAt {
            settings.updateRetryAt = machine.retryAt
        }
        if settings.updateTransientFailures != machine.transientFailures {
            settings.updateTransientFailures = machine.transientFailures
        }
        if settings.updateKnownVersion != machine.known?.version {
            settings.updateKnownVersion = machine.known?.version
        }
        set(machine.status)
    }

    nonisolated static func fetchLatest(
        current: String,
        now: Date = Date(),
        probeRedirect: @Sendable (URL, String) async throws -> (status: Int, location: String?) = { try await AppUpdater.requestRedirect(url: $0, current: $1) },
        fetchAPI: @Sendable (URL, String) async throws -> (status: Int, headers: [String: String], body: Data) = { try await AppUpdater.requestLatestAPI(url: $0, current: $1) }
    ) async -> AppUpdate.Outcome {
        var redirectOffer: (version: String, pageURL: URL)?
        do {
            let probe = try await probeRedirect(AppUpdate.releasesPage, current)
            switch AppUpdate.classifyRedirect(status: probe.status, location: probe.location, current: current) {
            case .upToDate:
                return .checked(.upToDate)
            case .newer(let version, let pageURL):
                redirectOffer = (version, pageURL)
            case .inconclusive:
                break
            }
        } catch {
            if transportFailure(error) == .offline { return .offline }
            // 跳转探测超时等其他失败时，回退到官方 API
        }

        let manualOffer = redirectOffer.map { UpdateOffer(version: $0.version, pageURL: $0.pageURL, download: nil) }
        do {
            let response = try await fetchAPI(AppUpdate.latestReleaseURL, current)
            let outcome = AppUpdate.classify(status: response.status, header: { response.headers[$0] },
                                             body: response.body, current: current, now: now)
            if let manualOffer {
                switch outcome {
                case .checked: return outcome
                case .rateLimited, .failed:
                    // 跳转已确认存在新版本，API 给了答复但用不上（限流、读不懂）：直接降级为发布页手动下载，不再卡在限流条
                    return .checked(.available(manualOffer))
                case .offline, .transient:
                    // API 没答复：先显示新版（发布页），这次不算查过，重试时补安装包信息
                    return .transient(manualOffer)
                }
            }
            return outcome
        } catch {
            switch transportFailure(error) {
            case .offline: return manualOffer.map { .transient($0) } ?? .offline
            case .transient: return .transient(manualOffer)
            case .other: return manualOffer.map { .checked(.available($0)) } ?? .failed
            }
        }
    }

    private nonisolated static func requestRedirect(url: URL, current: String) async throws -> (status: Int, location: String?) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "HEAD"
        request.setValue("QuotaPet/\(current)", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: Self.sessionConfiguration(resourceTimeout: 25))
        defer { session.finishTasksAndInvalidate() }
        let (_, response) = try await session.data(for: request, delegate: NoRedirectGuard())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (http.statusCode, http.value(forHTTPHeaderField: "Location"))
    }

    private nonisolated static func requestLatestAPI(url: URL, current: String) async throws -> (status: Int, headers: [String: String], body: Data) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("QuotaPet/\(current)", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: Self.sessionConfiguration(resourceTimeout: 45))
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: RedirectGuard())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let k = key as? String, let v = value as? String {
                headers[k.lowercased()] = v
            }
        }
        return (http.statusCode, headers, data)
    }

    /// 没网、暂时连不上（超时、DNS、连不上、TLS、连接中断）还是别的错误；非 URLError 一律算别的
    private nonisolated static func transportFailure(_ error: Error) -> AppUpdate.TransportFailure {
        guard let urlError = error as? URLError else { return .other }
        return AppUpdate.classifyTransport(urlErrorCode: urlError.code.rawValue)
    }

    /// 不存 cookie、不用缓存、不带凭据，同时限制总资源超时（防止慢速连接永久卡住）
    nonisolated static func sessionConfiguration(resourceTimeout: TimeInterval = 60) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = resourceTimeout
        return configuration
    }

    // MARK: - 安装

    /// 点了「更新」：先向 GitHub 重查一次最新版（面板上的那版可能是早先查到的，之后又发了新的），
    /// 装重查到的最新版；重查没拿到结果时按面板上那版装。重查后仍没有安装包信息，或不能原地替换时，打开最新版发布页
    func install() {
        guard let shown = state.update.offer, !state.update.busy else { return }
        if case .failed = state.update {
            openReleasePage()
            return
        }
        // 没有安装包信息（早先取它时被限流、没答复，或重启后只记得版本号）也先重查：现在可能拿得到了
        guard let target = installTarget() else {
            openReleasePage()
            return
        }
        fetchTask?.cancel()
        fetchTask = nil
        guard machine.beginPreparing(shown) else { return }
        syncFromMachine()
        let fetcher = self.fetcher
        let current = currentVersionProvider()
        let startedAt = clock()
        let timeout = installCheckTimeout
        Task {
            let fresh: AppUpdate.Outcome = if let current {
                await Self.withDeadline(timeout) { await fetcher(current, startedAt) }
            } else { .failed }
            guard let plan = machine.finishPreparing(shown, fresh: fresh, now: clock()) else { return }
            syncFromMachine()
            switch plan {
            case .upToDate:
                return
            case .openPage:
                openReleasePage()
            case .install(let offer):
                guard let download = offer.download else { return }
                if let performInstall {
                    await performInstall(offer, download, target)
                } else {
                    await downloadAndInstall(offer, download, target: target)
                }
            }
        }
    }

    /// 限时等一个查询结果：到时间还没回来就当没拿到答复（.transient(nil)），并取消那次请求
    nonisolated static func withDeadline(_ seconds: TimeInterval,
                                         _ operation: @escaping @Sendable () async -> AppUpdate.Outcome) async -> AppUpdate.Outcome {
        await withTaskGroup(of: AppUpdate.Outcome?.self) { group in
            group.addTask { await operation() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? .transient(nil)
        }
    }

    private func downloadAndInstall(_ offer: UpdateOffer, _ download: UpdateOffer.Download, target: InstallTarget) async {
        do {
            let staged = try await Task.detached(priority: .userInitiated) {
                try await Self.prepare(download, version: offer.version, target: target)
            }.value
            machine.beginInstalling(offer)
            syncFromMachine()
            try Self.launchSwap(staged, target: target)
            prepareExit()
            // 给脚本一点时间开始等待，再退出
            try? await Task.sleep(nanoseconds: 300_000_000)
            NSApp.terminate(nil)
        } catch {
            machine.failInstall(offer, reason: (error as? UpdateError)?.message ?? error.localizedDescription)
            syncFromMachine()
        }
    }

    private func set(_ status: UpdateStatus) {
        guard state.update != status else { return }
        state.update = status
        onChange()
    }

    /// 要被替换的就是正在运行的这个 App：必须是 .app、不在系统的临时隔离位置（从「下载」里直接打开时会这样）、写得进去
    struct InstallTarget: Sendable {
        let app: URL
        let bundleID: String
        let pid: Int32
        let desktopAutostart: Bool

        @MainActor static func current() -> InstallTarget? {
            let app = Bundle.main.bundleURL.resolvingSymlinksInPath()
            let fm = FileManager.default
            guard app.pathExtension == "app", !app.path.contains("/AppTranslocation/"),
                  let bundleID = Bundle.main.bundleIdentifier, bundleID == "dev.quotapet.app",
                  fm.isWritableFile(atPath: app.path), fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else { return nil }
            return InstallTarget(app: app, bundleID: bundleID, pid: ProcessInfo.processInfo.processIdentifier,
                                 desktopAutostart: CommandLine.arguments.contains("--desktop-autostart"))
        }
    }

    struct Staged: Sendable {
        let newApp: URL
        let folder: URL
        let script: URL
    }

    struct UpdateError: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    /// 下载、核对、解开，准备好替换用的脚本。临时目录和 App 在同一个磁盘上，替换时是移动不是复制
    nonisolated static func prepare(_ download: UpdateOffer.Download, version: String, target: InstallTarget) async throws -> Staged {
        let fm = FileManager.default
        let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target.app, create: true)
        do {
            let session = URLSession(configuration: sessionConfiguration(resourceTimeout: 300))
            defer { session.finishTasksAndInvalidate() }
            var request = URLRequest(url: download.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
            request.setValue("QuotaPet/\(version)", forHTTPHeaderField: "User-Agent")
            let (file, response) = try await session.download(for: request, delegate: RedirectGuard())
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError(tr("下载失败", "Download failed")) }
            let zip = folder.appendingPathComponent("update.zip")
            try fm.moveItem(at: file, to: zip)
            let size = (try? fm.attributesOfItem(atPath: zip.path)[.size] as? Int) ?? -1
            guard size == download.size, try sha256(of: zip) == download.sha256 else {
                throw UpdateError(tr("下载的文件和 GitHub 上登记的不一致", "The download doesn't match what GitHub lists"))
            }
            let unpacked = folder.appendingPathComponent("new", isDirectory: true)
            try await run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
            try? fm.removeItem(at: zip)
            let apps = (try fm.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)).filter { $0.pathExtension == "app" }
            guard apps.count == 1, let app = apps.first,
                  let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
                  info["CFBundleIdentifier"] as? String == target.bundleID,
                  info["CFBundleShortVersionString"] as? String == version else {
                throw UpdateError(tr("安装包内容不对", "The update package isn't what was expected"))
            }
            try await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
            let script = folder.appendingPathComponent("swap.sh")
            try swapScript.write(to: script, atomically: true, encoding: .utf8)
            return Staged(newApp: app, folder: folder, script: script)
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    /// 等本程序退出后再换：把旧版挪开、新版移进去，失败就把旧版放回去；最后清掉临时目录，重新打开
    nonisolated static let swapScript = """
    #!/bin/sh
    # QuotaPet 更新：$1 本程序的 pid，$2 新版，$3 要替换的位置，$4 临时目录，$5 启动参数
    pid="$1"; new="$2"; dest="$3"; stage="$4"; flag="$5"
    n=0
    while kill -0 "$pid" 2>/dev/null; do
        n=$((n + 1))
        if [ "$n" -gt 600 ]; then rm -rf "$stage"; exit 1; fi
        sleep 0.1
    done
    old="$stage/previous.app"
    if mv "$dest" "$old"; then
        if ! mv "$new" "$dest"; then mv "$old" "$dest"; fi
    fi
    rm -rf "$stage"
    if [ "$flag" = "--desktop-autostart" ]; then open "$dest" --args --desktop-autostart; else open "$dest"; fi
    """

    static func launchSwap(_ staged: Staged, target: InstallTarget) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // 路径只当参数传，不拼进脚本（路径里可能有空格和中文）
        process.arguments = [staged.script.path, String(target.pid), staged.newApp.path, target.app.path, staged.folder.path,
                             target.desktopAutostart ? "--desktop-autostart" : ""]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            try? FileManager.default.removeItem(at: staged.folder)
            throw UpdateError(tr("没能启动安装", "Couldn't start the installer"))
        }
    }

    nonisolated static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func run(_ tool: String, _ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished = ProcessExit(process)  // 不用 waitUntilExit：它偶尔漏掉结束通知、永远不返回
        try process.run()
        if !(await finished.waitAsync(timeout: 300)) {
            if process.isRunning { process.terminate() }
            if !(await finished.waitAsync(timeout: 5)) {
                if process.isRunning, process.processIdentifier > 0 { kill(process.processIdentifier, SIGKILL) }
                _ = await finished.waitAsync(timeout: 5)
            }
        }
        // 没确认结束就不读退出码（还在运行时读会崩），按失败处理
        guard finished.hasExited, process.terminationStatus == 0 else {
            throw UpdateError(tool.hasSuffix("codesign") ? tr("新版签名校验没通过", "The new version failed its signature check")
                                                         : tr("解压失败", "Couldn't unpack the update"))
        }
    }
}

/// 只跟着跳到 GitHub 自己的主机（AppUpdate.allowsRedirect）
private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(AppUpdate.allowsRedirect) == true ? request : nil)
    }
}

/// 不跟随跳转：直接拿到 302 Location（用于两段式更新探测第一步，避免拉网页和消耗 api.github.com 额度）
private final class NoRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
