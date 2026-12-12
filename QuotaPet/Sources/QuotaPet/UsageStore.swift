import AppKit
import Combine
import QuotaPetCore

/// 调度刷新：文件一变（FSEvents）就重算那一家，另外每分钟兜底把几家都重算一次（重置倒计时要走）。
/// 真正的计算在同一个后台串行队列上跑；每家算完就单独更新，不用等别家。
@MainActor
final class UsageStore: ObservableObject {
    /// 各家的最新快照，顺序和 providers 一样（Claude 在前）；算出错的那家保留上一次的结果
    @Published private(set) var snapshots: [UsageSnapshot] = []
    /// 算出错的原因，按数据源
    @Published private(set) var errors: [ProviderID: String] = [:]
    /// 宠物对每一家记得的事（刚恢复、刚才的警报），心情和台词要用。只记在内存里，重启 App 就忘了
    private(set) var memory: [ProviderID: PetMemory] = [:]
    /// 每次兜底刷新时走一下。宠物的心情和时间有关（刚恢复十分钟、闲了半小时），
    /// 读取一直出错时快照和错误信息都不变，靠它让菜单栏和面板照样重算
    @Published private(set) var tick = Date()

    private let providers: [UsageProvider]
    private let settings: AppSettings
    private let queue = DispatchQueue(label: "QuotaPet.usage", qos: .utility)
    private var watcher: FileWatcher?
    /// 正在监听的目录（启动时还不存在的目录，兜底刷新时会补上）
    private var watchedPaths: [String] = []
    private var pollTimer: Timer?
    /// 每家的刷新排期：文件事件的防抖和限频（从真正开始算起 5 秒）、算的时候又有新变化要不要再算（规则在 Core 里，能进自检）
    private let gate = RefreshGate()
    /// 单调时钟：改系统时间、休眠不影响限频
    private var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var cancellables: Set<AnyCancellable> = []

    init(providers: [UsageProvider], settings: AppSettings) {
        self.providers = providers
        self.settings = settings
    }

    /// 用户点了刷新：本机文件马上重读
    func refreshNow() {
        refresh()
    }

    /// 手动请求按实际排到的批次取结果，不采样缓存。多次排入同一轮的请求各完成一次。
    private var codexRequests: [(RefreshNotice) -> Void] = []

    func reloadCodex(_ completion: @escaping (RefreshNotice) -> Void) {
        guard providers.contains(where: { $0.id == .codex }) else {
            completion(.codexReloaded(officialAt: nil, now: Date()))
            return
        }
        codexRequests.append(completion)
        refresh([.codex])
    }

    /// 面板和菜单栏要显示的几家
    var shown: [UsageSnapshot] { UsageSnapshot.visible(snapshots, hidden: settings.hiddenProviders) }

    /// 宠物和菜单栏跟着的那家：最紧张的
    var focus: UsageSnapshot? { UsageSnapshot.focus(of: shown) }

    func snapshot(for provider: ProviderID) -> UsageSnapshot? {
        snapshots.first { $0.provider == provider }
    }

    func start() {
        updateWatcher()

        let timer = Timer(timeInterval: providers.map(\.pollInterval).min() ?? 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateWatcher()
                self?.refresh()
                self?.tick = Date()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        // 换了界面语言：快照里的窗口名、说明文字要用新语言重算
        settings.$language
            .dropFirst()
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        refresh()
    }

    /// 要监听的目录可能是后来才有的（比如 App 开着的时候才第一次用 Codex）：目录有变化就重建监听。
    /// 监听真的启动了才记下来；启动失败（FSEvents 没起来）就不记，下次兜底刷新再试，期间靠每分钟的兜底刷新撑着
    private func updateWatcher() {
        let existing = providers.flatMap(\.watchPaths).filter { FileManager.default.fileExists(atPath: $0) }
        guard existing != watchedPaths else { return }
        guard !existing.isEmpty else {
            watcher = nil
            watchedPaths = []
            return
        }
        let new = FileWatcher(paths: existing) { [weak self] events in
            MainActor.assumeIsolated {
                guard let self else { return }
                let changed = WatchRouting.providersAffected(by: events, providers: self.providers)
                if !changed.isEmpty { self.scheduleRefresh(changed) }
            }
        }
        guard let new else { return }
        watcher = new
        watchedPaths = existing
    }

    /// 文件事件会连着来一串，合并成一次刷新；同一家离上一次真正开始算不到 5 秒时等到点再算（RefreshGate）。
    /// 已经排着队的那家不用再排：开始算时读的是那时候的文件，这期间的变化都算得到；开始算以后又变了的，算完会按限频再排一次
    func scheduleRefresh(_ ids: Set<ProviderID>) {
        for id in ids { arm(gate.fileChanged(id, now: uptime), for: id) }
    }

    private func arm(_ schedule: RefreshGate.Schedule, for id: ProviderID) {
        guard case .after(let delay, let token) = schedule else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, gate.timerFired(id, token: token) else { return }
            launch(id)
        }
    }

    /// 重算这几家（nil = 全部），不受限频管。某一家正在算时，等它算完再算一次
    func refresh(_ ids: Set<ProviderID>? = nil) {
        for provider in providers where ids?.contains(provider.id) ?? true {
            if gate.request(provider.id) { launch(provider.id) }
        }
    }

    /// 交给后台队列：轮到它、真正开始算的时候才记开始时间（限频从这里起算，排队的时间不算）
    private func launch(_ id: ProviderID) {
        guard let provider = providers.first(where: { $0.id == id }) else { return }
        let gate = gate
        let requests = id == .codex ? codexRequests : []
        if id == .codex { codexRequests.removeAll() }
        queue.async { [weak self] in
            gate.began(id, now: ProcessInfo.processInfo.systemUptime)
            let result = Result { try provider.snapshot(now: Date()) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.finish(id, result)
                    guard !requests.isEmpty else { return }
                    let notice: RefreshNotice
                    switch result {
                    case .success(let reading) where !reading.readIncomplete:
                        notice = .codexReloaded(officialAt: reading.hasData ? reading.officialAt : nil, now: Date())
                    default:
                        notice = RefreshNotice(entry: .codex, kind: .failed,
                                               text: tr("未能完整读取 Codex 额度，请稍后重试", "Couldn’t read all Codex usage data. Try again later."), at: Date())
                    }
                    requests.forEach { $0(notice) }
                }
            }
        }
    }

    private func finish(_ id: ProviderID, _ result: Result<UsageSnapshot, Error>) {
        switch result {
        case .success(let new):
            let old = snapshot(for: id)
            // 要在 snapshots 赋值之前记好：订阅者收到新快照时会来读
            memory[id] = (memory[id] ?? PetMemory()).updated(from: old, to: new, now: new.generatedAt)
            let next = providers.compactMap { $0.id == id ? new : snapshot(for: $0.id) }
            if next != snapshots { snapshots = next }
            if errors[id] != nil { errors[id] = nil }
        case .failure(let error):
            if errors[id] != error.localizedDescription { errors[id] = error.localizedDescription }
        }
        switch gate.finished(id, now: uptime) {
        case .none: break
        case .runNow: launch(id)
        case .after(let delay, let token): arm(.after(delay, token: token), for: id)
        }
    }
}
