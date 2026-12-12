import AppKit
import Combine
import Network
import QuotaPetCore

/// Codex 重置卡的后台查询：打开时查一次，之后每小时一次（CodexResetPolicy）。
/// 和三家额度的读取（CLIQuotaMonitor）分开：间隔和有效期都不一样，也不影响额度、宠物和自动跟随。
@MainActor
final class CodexResetMonitor {
    static let cacheKey = "lastCodexResetCredits"

    private(set) var state = CodexResetState()
    var querying: Bool { policy.inFlight }
    /// 定时器定在什么时候（测试用）
    var nextQueryAt: Date? { timer?.fireDate }
    var onChange: (() -> Void)?

    private let defaults: UserDefaults
    private let probe: @Sendable () async -> CodexResetResult
    private var policy = CodexResetPolicy()
    /// 正在跑的查询。作废后也留着，等它真正结束才能开始新的
    private var task: Task<Void, Never>?
    /// 睡眠、关开关、退出时加一：编号对不上的结果直接丢掉
    private var generation = 0
    private var timer: Timer?
    private var wakeTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var observations: Set<AnyCancellable> = []

    init(defaults: UserDefaults = .standard, watchesNetwork: Bool = true,
         probe: @escaping @Sendable () async -> CodexResetResult) {
        self.defaults = defaults
        self.probe = probe
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.willSleepNotification).sink { [weak self] _ in
            Task { @MainActor in self?.sleep() }
        }.store(in: &observations)
        workspace.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in
            Task { @MainActor in self?.wake() }
        }.store(in: &observations)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }.store(in: &observations)
        if watchesNetwork {
            policy.online = false  // 等第一次网络状态：开机自启时 Wi-Fi 常常还没连上，先查只会白白失败
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                let satisfied = path.status == .satisfied
                Task { @MainActor [weak self] in self?.networkChanged(satisfied) }
            }
            monitor.start(queue: DispatchQueue(label: "QuotaPet.codex-reset-network", qos: .utility))
            pathMonitor = monitor
        }
    }

    /// 打开：先显示有效缓存，马上查一次。关掉：取消查询，删掉缓存，清空那一行
    func setEnabled(_ enabled: Bool) {
        guard enabled else {
            policy.enabled = false
            discardQuery()
            defaults.removeObject(forKey: Self.cacheKey)
            state = CodexResetState()
            onChange?()
            return
        }
        guard !policy.enabled else { return }
        policy.enabled = true
        let cached = defaults.data(forKey: Self.cacheKey).flatMap { try? JSONDecoder().decode(CodexResetCredits.self, from: $0) }
        state = CodexResetState(cached: cached)
        onChange?()
        queryIfDue()
    }

    /// 用户点了刷新。返回是否真的开始查了
    @discardableResult
    func refreshNow() -> Bool {
        guard task == nil, policy.beginManual(now: Date()) else { return false }
        startQuery()
        return true
    }

    func networkChanged(_ satisfied: Bool) {
        guard policy.online != satisfied else { return }
        policy.online = satisfied
        // 作废的查询还没结束时不开始新的，等它结束会自己补；正在查时让 policy 记下来
        if satisfied, task == nil || policy.inFlight, policy.beginOnReconnect(now: Date()) { startQuery() } else { armTimer() }
    }

    /// 退出用：缓存留着，下次启动先显示
    func stop() {
        policy.enabled = false
        discardQuery()
        wakeTask?.cancel()
        wakeTask = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        observations.removeAll()
    }

    private func sleep() {
        wakeTask?.cancel()
        wakeTask = nil
        policy.sleeping = true
        discardQuery()
    }

    private func wake() {
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(CodexResetPolicy.wakeDelay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.wakeTask = nil
            self.policy.sleeping = false
            self.queryIfDue()
        }
    }

    private func discardQuery() {
        generation += 1
        timer?.invalidate()
        timer = nil
        if policy.inFlight { policy.cancel() }
        task?.cancel()
    }

    private func queryIfDue() {
        if task == nil, policy.begin(now: Date()) { startQuery() } else { armTimer() }
    }

    private func startQuery() {
        timer?.invalidate()
        timer = nil
        let id = generation, probe = self.probe
        task = Task { [weak self] in
            let result = await probe()
            self?.finished(result, id: id)
        }
    }

    private func finished(_ result: CodexResetResult, id: Int) {
        task = nil
        if id == generation {
            policy.finish(failed: result == .failed, now: Date())
            state.apply(result)
            switch result {
            case .credits(let credits): defaults.set(try? JSONEncoder().encode(credits), forKey: Self.cacheKey)
            case .notApplicable: defaults.removeObject(forKey: Self.cacheKey)
            case .failed: break
            }
            onChange?()
        }
        queryIfDue()  // 作废的查询结束后，重新打开的这次才开始
    }

    private func armTimer() {
        timer?.invalidate()
        timer = nil
        let now = Date()
        guard task == nil, let due = policy.nextDue(now: now) else { return }
        let timer = Timer(timeInterval: max(0.5, due.timeIntervalSince(now)), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.queryIfDue() }
        }
        timer.tolerance = min(60, max(0, due.timeIntervalSince(now)) / 20)
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
